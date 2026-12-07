`timescale 1ns/1ps

// Testbench: tb_requantizer
// Verifies requantizer.sv for ROUND_MODE=0 (half-up) and ROUND_MODE=1
// (half-to-even) against Python golden vectors, including continuous
// pipelined streaming, backpressure stalls mid-pipeline, saturation, error
// handling, and reset.

module tb_requantizer;

    localparam int IN_W    = 32;
    localparam int OUT_W   = 8;
    localparam int MULT_W  = 32;
    localparam int SHIFT_W = 6;
    localparam int NUM_VEC = 100;

    logic                      clk;
    logic                      rst_n;
    logic                      data_valid;
    logic                      data_ready_0;
    logic                      data_ready_1;
    logic signed [IN_W-1:0]    data_in;
    logic signed [MULT_W-1:0]  mult_val;
    logic [SHIFT_W-1:0]        shift_amt;
    logic signed [OUT_W-1:0]   out_zp;

    logic                      out_valid_0, out_valid_1;
    logic                      out_ready;
    logic signed [OUT_W-1:0]   data_out_0, data_out_1;
    logic                      sat_0, sat_1;
    logic                      err_0, err_1;

    requantizer #(
        .IN_W       (IN_W),
        .OUT_W      (OUT_W),
        .MULT_W     (MULT_W),
        .SHIFT_W    (SHIFT_W),
        .ROUND_MODE (0)
    ) dut_half_up (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (data_valid),
        .data_ready (data_ready_0),
        .data_in    (data_in),
        .mult_val   (mult_val),
        .shift_amt  (shift_amt),
        .out_zp     (out_zp),
        .out_valid  (out_valid_0),
        .out_ready  (out_ready),
        .data_out   (data_out_0),
        .sat_flag   (sat_0),
        .error      (err_0)
    );

    requantizer #(
        .IN_W       (IN_W),
        .OUT_W      (OUT_W),
        .MULT_W     (MULT_W),
        .SHIFT_W    (SHIFT_W),
        .ROUND_MODE (1)
    ) dut_even (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (data_valid),
        .data_ready (data_ready_1),
        .data_in    (data_in),
        .mult_val   (mult_val),
        .shift_amt  (shift_amt),
        .out_zp     (out_zp),
        .out_valid  (out_valid_1),
        .out_ready  (out_ready),
        .data_out   (data_out_1),
        .sat_flag   (sat_1),
        .error      (err_1)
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
        rst_n      = 1'b0;
        data_valid = 1'b0;
        data_in    = '0;
        mult_val   = 32'sd1;
        shift_amt  = '0;
        out_zp     = '0;
        out_ready  = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [31:0] v_in    [0:NUM_VEC-1];
    logic signed [31:0] v_mult  [0:NUM_VEC-1];
    int                 v_shift [0:NUM_VEC-1];
    logic signed [7:0]  v_zp    [0:NUM_VEC-1];
    logic signed [7:0]  v_out0  [0:NUM_VEC-1];
    logic               v_sat0  [0:NUM_VEC-1];
    logic signed [7:0]  v_out1  [0:NUM_VEC-1];
    logic               v_sat1  [0:NUM_VEC-1];
    logic               v_err   [0:NUM_VEC-1];

    int fd, rc;
    int in_idx, out_idx;
    int cyc;

    initial begin
        $dumpfile("simulation/waveforms/tb_requantizer.vcd");
        $dumpvars(0, tb_requantizer);

        fd = $fopen("python_reference/requantizer_vectors.hex", "r");
        if (fd == 0) begin
            $display("FAIL: Could not open python_reference/requantizer_vectors.hex");
            $finish;
        end
        for (int i = 0; i < NUM_VEC; i++) begin
            rc = $fscanf(fd, "%h %h %d %h %h %d %h %d %d\n",
                         v_in[i], v_mult[i], v_shift[i], v_zp[i],
                         v_out0[i], v_sat0[i], v_out1[i], v_sat1[i], v_err[i]);
            if (rc != 9) begin
                $display("FAIL: Bad requantizer vector at line %0d", i);
                $finish;
            end
        end
        $fclose(fd);

        $display("=== tb_requantizer ===");

        // T1: Reset check
        do_reset();
        check(out_valid_0 === 1'b0 && data_out_0 === 8'sd0 && sat_0 === 1'b0 && err_0 === 1'b0,
              "T1 reset state");

        // T2: Full pipelined stream with periodic out_ready=0 backpressure
        in_idx  = 0;
        out_idx = 0;
        cyc     = 0;
        while (out_idx < NUM_VEC) begin
            logic in_fire, out_fire;
            logic signed [7:0] snap_o0, snap_o1;
            logic snap_s0, snap_s1, snap_e0, snap_e1;

            @(negedge clk);
            cyc++;
            // Stall downstream periodically (every 7th cycle) to exercise pipeline freeze
            out_ready = (cyc % 7 != 0);

            if (in_idx < NUM_VEC) begin
                data_valid = 1'b1;
                data_in    = v_in[in_idx];
                mult_val   = v_mult[in_idx];
                shift_amt  = v_shift[in_idx][SHIFT_W-1:0];
                out_zp     = v_zp[in_idx];
            end else begin
                data_valid = 1'b0;
                data_in    = '0;
                mult_val   = 32'sd1;
                shift_amt  = '0;
                out_zp     = '0;
            end

            #1;
            in_fire  = data_valid && data_ready_0;
            out_fire = out_valid_0 && out_ready;
            snap_o0  = data_out_0;
            snap_s0  = sat_0;
            snap_e0  = err_0;
            snap_o1  = data_out_1;
            snap_s1  = sat_1;
            snap_e1  = err_1;

            @(posedge clk);
            #1;
            if (in_fire)
                in_idx++;

            if (out_fire) begin
                check(snap_o0 === v_out0[out_idx] && snap_s0 === v_sat0[out_idx] && snap_e0 === v_err[out_idx],
                      $sformatf("T2 mode0[%0d]: got(%0d,s=%0b,e=%0b) exp(%0d,s=%0b,e=%0b)",
                                out_idx, snap_o0, snap_s0, snap_e0,
                                v_out0[out_idx], v_sat0[out_idx], v_err[out_idx]));
                check(snap_o1 === v_out1[out_idx] && snap_s1 === v_sat1[out_idx] && snap_e1 === v_err[out_idx],
                      $sformatf("T2 mode1[%0d]: got(%0d,s=%0b,e=%0b) exp(%0d,s=%0b,e=%0b)",
                                out_idx, snap_o1, snap_s1, snap_e1,
                                v_out1[out_idx], v_sat1[out_idx], v_err[out_idx]));
                out_idx++;
            end
        end

        // Ensure pipeline drains completely
        @(negedge clk);
        data_valid = 1'b0;
        out_ready  = 1'b1;
        repeat (4) @(posedge clk);
        #1;
        check(out_valid_0 === 1'b0 && out_valid_1 === 1'b0, "T2 pipeline drained");

        // T3: Mid-flight synchronous reset clears pipeline
        @(negedge clk);
        data_valid = 1'b1;
        data_in    = 32'sd1234;
        mult_val   = 32'sd1;
        shift_amt  = 6'd0;
        @(posedge clk);
        @(negedge clk);
        rst_n = 1'b0;
        @(posedge clk);
        #1;
        check(out_valid_0 === 1'b0 && data_out_0 === 8'sd0 && err_0 === 1'b0,
              "T3 sync reset clears pipeline");

        if (errors == 0)
            $display("PASS: tb_requantizer (%0d checks passed)", checks);
        else
            $display("FAIL: tb_requantizer (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #100000;
        $display("FAIL: tb_requantizer watchdog timeout");
        $finish;
    end

endmodule
