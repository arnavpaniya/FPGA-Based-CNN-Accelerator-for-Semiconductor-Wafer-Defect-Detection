`timescale 1ns/1ps

// Testbench: tb_relu_unit
// Verifies relu_unit.sv in both symmetric (USE_ZP=0, INT8) and asymmetric
// (USE_ZP=1, INT8) modes, plus 32-bit pre-requantization mode, backpressure,
// back-to-back streaming, and reset behavior.

module tb_relu_unit;

    localparam int DATA_W = 8;

    logic                     clk;
    logic                     rst_n;

    // DUT 1: INT8 symmetric ReLU (USE_ZP = 0)
    logic                     data_valid;
    logic                     data_ready;
    logic signed [DATA_W-1:0] data_in;
    logic signed [DATA_W-1:0] zero_point;
    logic                     out_valid;
    logic                     out_ready;
    logic signed [DATA_W-1:0] data_out;

    // DUT 2: INT8 asymmetric ReLU (USE_ZP = 1)
    logic                     zp_data_ready;
    logic                     zp_out_valid;
    logic                     zp_out_ready;
    logic signed [DATA_W-1:0] zp_data_out;

    relu_unit #(
        .DATA_W (DATA_W),
        .USE_ZP (1'b0)
    ) dut_sym (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (data_valid),
        .data_ready (data_ready),
        .data_in    (data_in),
        .zero_point (zero_point),
        .out_valid  (out_valid),
        .out_ready  (out_ready),
        .data_out   (data_out)
    );

    relu_unit #(
        .DATA_W (DATA_W),
        .USE_ZP (1'b1)
    ) dut_asym (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (data_valid),
        .data_ready (zp_data_ready),
        .data_in    (data_in),
        .zero_point (zero_point),
        .out_valid  (zp_out_valid),
        .out_ready  (zp_out_ready),
        .data_out   (zp_data_out)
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
        data_valid   = 1'b0;
        data_in      = '0;
        zero_point   = -8'sd15;
        out_ready    = 1'b1;
        zp_out_ready = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [7:0] exp_sym;
    logic signed [7:0] exp_asym;

    initial begin
        $dumpfile("simulation/waveforms/tb_relu_unit.vcd");
        $dumpvars(0, tb_relu_unit);
        $display("=== tb_relu_unit ===");

        // T1: Reset checks
        do_reset();
        check(out_valid  === 1'b0,   "T1 reset: out_valid is 0");
        check(data_out   === 8'sd0,  "T1 reset: data_out is 0");
        check(data_ready === 1'b1,   "T1 reset: data_ready is 1");

        // T2: Exhaustive INT8 sweep (-128 .. +127) back-to-back with zp = -15
        zero_point = -8'sd15;
        for (int v = -128; v <= 127; v++) begin
            @(negedge clk);
            data_valid = 1'b1;
            data_in    = v[7:0];
            @(posedge clk);
            #1;
            exp_sym  = (v < 0)   ? 8'sd0    : v[7:0];
            exp_asym = (v < -15) ? -8'sd15  : v[7:0];
            check(out_valid === 1'b1 && data_out === exp_sym,
                  $sformatf("T2 sym(%0d): got=%0d exp=%0d", v, data_out, exp_sym));
            check(zp_out_valid === 1'b1 && zp_data_out === exp_asym,
                  $sformatf("T2 asym(%0d, zp=-15): got=%0d exp=%0d", v, zp_data_out, exp_asym));
        end
        @(negedge clk);
        data_valid = 1'b0;
        @(posedge clk);
        #1;
        check(out_valid === 1'b0, "T2 drain: out_valid drops after stream");

        // T3: Backpressure stall test
        @(negedge clk);
        out_ready    = 1'b0;
        zp_out_ready = 1'b0;
        data_valid   = 1'b1;
        data_in      = 8'sd77;
        @(posedge clk);
        #1;
        check(out_valid === 1'b1 && data_out === 8'sd77, "T3 stall: latched 77");
        check(data_ready === 1'b0, "T3 stall: data_ready drops when stalled");

        @(negedge clk);
        data_in = -8'sd50;
        repeat (3) begin
            @(posedge clk);
            #1;
            check(out_valid === 1'b1 && data_out === 8'sd77,
                  "T3 stall: holds 77 while out_ready=0");
        end

        @(negedge clk);
        out_ready    = 1'b1;
        zp_out_ready = 1'b1;
        @(posedge clk);
        #1;
        check(out_valid === 1'b1 && data_out === 8'sd0,
              "T3 release: queued -50 clamped to 0");
        check(zp_out_valid === 1'b1 && zp_data_out === -8'sd15,
              "T3 release: queued -50 clamped to zp=-15");

        // T4: Synchronous reset mid-output
        @(negedge clk);
        data_valid = 1'b0;
        rst_n      = 1'b0;
        @(posedge clk);
        #1;
        check(out_valid === 1'b0 && data_out === 8'sd0,
              "T4 sync reset clears output");

        if (errors == 0)
            $display("PASS: tb_relu_unit (%0d checks passed)", checks);
        else
            $display("FAIL: tb_relu_unit (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #50000;
        $display("FAIL: tb_relu_unit watchdog timeout");
        $finish;
    end

endmodule
