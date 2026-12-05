`timescale 1ns/1ps

// Testbench: tb_class_output
// Verifies class_output.sv (including non-power-of-two MAX_CLASSES=9 check):
//   T1: Reset state
//   T2: Writing 9 signed scores, capturing argmax_class, done pulse, holding
//       out_valid stable while out_ready=0, and consuming on out_ready=1
//   T3: Back-to-back second transaction clears old scores cleanly
//   T4: Upstream err_in and out-of-range score_wr_idx (>= MAX_CLASSES=9) latch error
//   T5: Synchronous reset clears latched outputs and error

module tb_class_output;

    localparam int SCORE_W     = 32;
    localparam int MAX_CLASSES = 9;
    localparam int CLASS_W     = $clog2(MAX_CLASSES); // 4 bits

    logic                           clk;
    logic                           rst_n;
    logic                           start;
    logic                           score_wr_valid;
    logic [CLASS_W-1:0]             score_wr_idx;
    logic signed [SCORE_W-1:0]      score_wr_data;
    logic                           argmax_valid;
    logic [CLASS_W-1:0]             argmax_class;
    logic                           err_in;
    logic                           out_valid;
    logic                           out_ready;
    logic [CLASS_W-1:0]             predicted_class;
    logic [MAX_CLASSES*SCORE_W-1:0] class_scores;
    logic                           done;
    logic                           error;

    class_output #(
        .SCORE_W     (SCORE_W),
        .MAX_CLASSES (MAX_CLASSES)
    ) dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (start),
        .score_wr_valid  (score_wr_valid),
        .score_wr_idx    (score_wr_idx),
        .score_wr_data   (score_wr_data),
        .argmax_valid    (argmax_valid),
        .argmax_class    (argmax_class),
        .err_in          (err_in),
        .out_valid       (out_valid),
        .out_ready       (out_ready),
        .predicted_class (predicted_class),
        .class_scores    (class_scores),
        .done            (done),
        .error           (error)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    int checks = 0;
    int errors = 0;

    task automatic check(input logic cond, input string msg);
        checks++;
        if (!cond) begin
            errors++;
            $display("  FAIL [%0t]: %s", $time, msg);
        end
    endtask

    task automatic do_reset();
        rst_n          = 1'b0;
        start          = 1'b0;
        score_wr_valid = 1'b0;
        score_wr_idx   = '0;
        score_wr_data  = '0;
        argmax_valid   = 1'b0;
        argmax_class   = '0;
        err_in         = 1'b0;
        out_ready      = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [SCORE_W-1:0] expected_scores [0:MAX_CLASSES-1];

    initial begin
        $dumpfile("simulation/waveforms/tb_class_output.vcd");
        $dumpvars(0, tb_class_output);
        $display("=== tb_class_output ===");

        // T1: Reset state
        do_reset();
        check(out_valid === 1'b0 && done === 1'b0 && error === 1'b0,
              "T1 reset status flags");
        check(predicted_class === 4'd0 && class_scores === '0,
              "T1 reset data cleared");

        // T2: Write 9 signed scores, hold under out_ready=0, then accept
        @(negedge clk);
        start = 1'b1;
        @(posedge clk);
        @(negedge clk);
        start = 1'b0;

        expected_scores[0] = -32'sd2147483648;
        expected_scores[1] = -32'sd50;
        expected_scores[2] =  32'sd0;
        expected_scores[3] =  32'sd123;
        expected_scores[4] =  32'sd2147483647;
        expected_scores[5] = -32'sd999;
        expected_scores[6] =  32'sd77;
        expected_scores[7] = -32'sd1;
        expected_scores[8] =  32'sd4096;

        for (int c = 0; c < MAX_CLASSES; c++) begin
            @(negedge clk);
            score_wr_valid = 1'b1;
            score_wr_idx   = c[CLASS_W-1:0];
            score_wr_data  = expected_scores[c];
            @(posedge clk);
        end
        @(negedge clk);
        score_wr_valid = 1'b0;

        // Argmax completes
        argmax_valid = 1'b1;
        argmax_class = 4'd4;
        @(posedge clk);
        #1;
        check(out_valid === 1'b1,           "T2 out_valid asserted");
        check(done === 1'b1,                "T2 done pulsed");
        check(predicted_class === 4'd4,     "T2 predicted_class = 4");
        check(error === 1'b0,               "T2 error = 0");
        for (int c = 0; c < MAX_CLASSES; c++) begin
            check($signed(class_scores[c*SCORE_W +: SCORE_W]) === expected_scores[c],
                  $sformatf("T2 score[%0d] match", c));
        end

        // Hold stable for 3 cycles while out_ready = 0
        @(negedge clk);
        argmax_valid = 1'b0;
        repeat (3) begin
            @(posedge clk);
            #1;
            check(out_valid === 1'b1 && done === 1'b0 && predicted_class === 4'd4,
                  "T2 held stable while out_ready=0 and done=0");
        end

        // Consume via out_ready = 1
        @(negedge clk);
        out_ready = 1'b1;
        @(posedge clk);
        #1;
        check(out_valid === 1'b0, "T2 out_valid cleared after out_ready");
        check(predicted_class === 4'd4, "T2 predicted_class remains readable until next start");

        // T3: Start second transaction clears previous scores
        @(negedge clk);
        out_ready = 1'b0;
        start     = 1'b1;
        @(posedge clk);
        #1;
        check(class_scores === '0 && predicted_class === 4'd0 && out_valid === 1'b0,
              "T3 start cleared old scores and class");

        // T4: Out-of-bounds write index (idx 9 when MAX_CLASSES=9) and err_in latch error
        @(negedge clk);
        start          = 1'b0;
        score_wr_valid = 1'b1;
        score_wr_idx   = 4'd9;
        score_wr_data  = 32'sd1234;
        @(posedge clk);
        #1;
        check(error === 1'b1, "T4 OOB score_wr_idx=9 sets error");

        // Clear via new start, then verify err_in propagates
        @(negedge clk);
        score_wr_valid = 1'b0;
        start          = 1'b1;
        @(posedge clk);
        #1;
        check(error === 1'b0, "T4 start cleared error");

        @(negedge clk);
        start  = 1'b0;
        err_in = 1'b1;
        @(posedge clk);
        #1;
        check(error === 1'b1, "T4 err_in latched into error");

        // T5: Sync reset clears latched error
        @(negedge clk);
        err_in = 1'b0;
        rst_n  = 1'b0;
        @(posedge clk);
        #1;
        check(error === 1'b0 && out_valid === 1'b0 && done === 1'b0,
              "T5 sync reset clears error and status");

        if (errors == 0)
            $display("PASS: tb_class_output (%0d checks passed)", checks);
        else
            $display("FAIL: tb_class_output (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #50000;
        $display("FAIL: tb_class_output watchdog timeout");
        $finish;
    end

endmodule
