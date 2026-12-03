`timescale 1ns/1ps

// Testbench: tb_argmax_unit
// Verifies argmax_unit.sv across 9-class runs, all-negative scores, INT32
// extremes, deterministic lowest-index tie-breaking, gaps in score_valid,
// result_ready backpressure, configurable class counts (1 and 16), invalid
// num_classes error handling, and reset.

module tb_argmax_unit;

    localparam int SCORE_W     = 32;
    localparam int MAX_CLASSES = 16;
    localparam int CLASS_W     = $clog2(MAX_CLASSES);

    logic                      clk;
    logic                      rst_n;
    logic                      start;
    logic [CLASS_W:0]          num_classes;
    logic                      score_valid;
    logic                      score_ready;
    logic signed [SCORE_W-1:0] score_in;
    logic                      result_valid;
    logic                      result_ready;
    logic [CLASS_W-1:0]        predicted_class;
    logic signed [SCORE_W-1:0] max_score;
    logic                      busy;
    logic                      done;
    logic                      error;

    argmax_unit #(
        .SCORE_W     (SCORE_W),
        .MAX_CLASSES (MAX_CLASSES)
    ) dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (start),
        .num_classes     (num_classes),
        .score_valid     (score_valid),
        .score_ready     (score_ready),
        .score_in        (score_in),
        .result_valid    (result_valid),
        .result_ready    (result_ready),
        .predicted_class (predicted_class),
        .max_score       (max_score),
        .busy            (busy),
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
        rst_n        = 1'b0;
        start        = 1'b0;
        num_classes  = 5'd9;
        score_valid  = 1'b0;
        score_in     = '0;
        result_ready = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [SCORE_W-1:0] vec [0:MAX_CLASSES-1];

    task automatic clear_vec();
        for (int i = 0; i < MAX_CLASSES; i++)
            vec[i] = '0;
    endtask

    task automatic run_scores(
        input int                       n_cls,
        input int                       exp_cls,
        input logic signed [SCORE_W-1:0]  exp_max,
        input bit                       insert_gaps,
        input string                    tag
    );
        @(negedge clk);
        num_classes = n_cls[CLASS_W:0];
        start       = 1'b1;
        @(posedge clk);
        #1;
        check(busy === 1'b1 && score_ready === 1'b1 && error === 1'b0,
              {tag, ": entered COLLECT"});

        @(negedge clk);
        start = 1'b0;

        for (int c = 0; c < n_cls; c++) begin
            if (insert_gaps && (c % 2 == 1)) begin
                score_valid = 1'b0;
                score_in    = 32'sd999999; // ignored while valid=0
                @(posedge clk);
                #1;
                check(busy === 1'b1 && result_valid === 1'b0,
                      {tag, ": gap ignored"});
                @(negedge clk);
            end
            score_valid = 1'b1;
            score_in    = vec[c];
            @(posedge clk);
            #1;
        end

        @(negedge clk);
        score_valid = 1'b0;

        check(result_valid === 1'b1 && busy === 1'b0,
              {tag, ": result_valid asserted"});
        check(predicted_class === exp_cls[CLASS_W-1:0],
              $sformatf("%s: class got=%0d exp=%0d", tag, predicted_class, exp_cls));
        check(max_score === exp_max,
              $sformatf("%s: max got=%0d exp=%0d", tag, max_score, exp_max));

        if (result_ready) begin
            @(posedge clk);
            #1;
            check(done === 1'b1 && result_valid === 1'b0,
                  {tag, ": done pulse on accept"});
        end
    endtask

    initial begin
        $dumpfile("simulation/waveforms/tb_argmax_unit.vcd");
        $dumpvars(0, tb_argmax_unit);
        $display("=== tb_argmax_unit ===");

        // T1: Reset checks
        clear_vec();
        do_reset();
        check(busy === 1'b0 && result_valid === 1'b0 && done === 1'b0 && error === 1'b0,
              "T1 reset state");

        // T2: Typical 9-class mixed positive/negative scores (winner at index 5)
        clear_vec();
        vec[0] = -32'sd120; vec[1] = 32'sd45;  vec[2] = 32'sd0;
        vec[3] = -32'sd5;   vec[4] = 32'sd88;  vec[5] = 32'sd199;
        vec[6] = 32'sd12;   vec[7] = -32'sd400; vec[8] = 32'sd198;
        run_scores(9, 5, 32'sd199, 1'b0, "T2 9-class winner idx 5");

        // T3: All-negative scores including INT32_MIN (winner at index 7: -1)
        clear_vec();
        vec[0] = -32'sd2147483648; vec[1] = -32'sd500; vec[2] = -32'sd1000;
        vec[3] = -32'sd42;         vec[4] = -32'sd99999; vec[5] = -32'sd2;
        vec[6] = -32'sd3;          vec[7] = -32'sd1;   vec[8] = -32'sd10;
        run_scores(9, 7, -32'sd1, 1'b1, "T3 all-negative with gaps");

        // T4: Deterministic tie-breaking (tie between index 2 and index 6 -> lowest index 2 wins)
        clear_vec();
        vec[0] = 32'sd10;  vec[1] = 32'sd20;  vec[2] = 32'sd500;
        vec[3] = 32'sd100; vec[4] = 32'sd50;  vec[5] = 32'sd499;
        vec[6] = 32'sd500; vec[7] = 32'sd0;   vec[8] = -32'sd500;
        run_scores(9, 2, 32'sd500, 1'b0, "T4 tie-break idx 2 vs 6");

        // T5: Single-class edge case (num_classes = 1, INT32_MIN)
        clear_vec();
        vec[0] = -32'sd2147483648;
        run_scores(1, 0, -32'sd2147483648, 1'b0, "T5 single class INT32_MIN");

        // T6: Full MAX_CLASSES=16 with INT32_MAX at last index 15 and result_ready stall
        for (int i = 0; i < 15; i++) vec[i] = i * 100 - 500;
        vec[15] = 32'sd2147483647;
        result_ready = 1'b0;
        run_scores(16, 15, 32'sd2147483647, 1'b0, "T6 16-class stalled");
        repeat (3) begin
            @(posedge clk);
            #1;
            check(result_valid === 1'b1 && predicted_class === 4'd15 && done === 1'b0,
                  "T6 result held stable while result_ready=0");
        end
        @(negedge clk);
        result_ready = 1'b1;
        @(posedge clk);
        #1;
        check(done === 1'b1 && result_valid === 1'b0, "T6 done after result_ready=1");

        // T7: Invalid num_classes (0 and > MAX_CLASSES) asserts error
        @(negedge clk);
        num_classes = 5'd0;
        start       = 1'b1;
        @(posedge clk);
        #1;
        check(error === 1'b1 && busy === 1'b0, "T7 num_classes=0 sets error");
        @(negedge clk);
        num_classes = 5'd17;
        @(posedge clk);
        #1;
        check(error === 1'b1 && busy === 1'b0, "T7 num_classes=17 sets error");
        @(negedge clk);
        start = 1'b0;

        // Recovery with valid start clears error
        clear_vec();
        vec[0] = 32'sd5; vec[1] = 32'sd9; vec[2] = 32'sd1;
        run_scores(3, 1, 32'sd9, 1'b0, "T7 recovery clears error");

        if (errors == 0)
            $display("PASS: tb_argmax_unit (%0d checks passed)", checks);
        else
            $display("FAIL: tb_argmax_unit (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #50000;
        $display("FAIL: tb_argmax_unit watchdog timeout");
        $finish;
    end

endmodule
