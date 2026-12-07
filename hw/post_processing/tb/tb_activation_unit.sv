`timescale 1ns/1ps

// Testbench: tb_activation_unit
// Verifies activation_unit.sv across Bypass (2'b00), ReLU (2'b01), unsupported
// modes (2'b10, 2'b11), back-to-back mode switching, backpressure stalls, and reset.

module tb_activation_unit;

    localparam int DATA_W = 8;

    logic                     clk;
    logic                     rst_n;
    logic [1:0]               act_sel;
    logic                     data_valid;
    logic                     data_ready;
    logic signed [DATA_W-1:0] data_in;
    logic signed [DATA_W-1:0] zero_point;
    logic                     out_valid;
    logic                     out_ready;
    logic signed [DATA_W-1:0] data_out;
    logic                     error;

    activation_unit #(
        .DATA_W (DATA_W),
        .USE_ZP (1'b0)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .act_sel    (act_sel),
        .data_valid (data_valid),
        .data_ready (data_ready),
        .data_in    (data_in),
        .zero_point (zero_point),
        .out_valid  (out_valid),
        .out_ready  (out_ready),
        .data_out   (data_out),
        .error      (error)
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
        act_sel    = 2'b00;
        data_valid = 1'b0;
        data_in    = '0;
        zero_point = '0;
        out_ready  = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    task automatic drive_and_check(
        input logic [1:0]               mode,
        input logic signed [DATA_W-1:0] din,
        input logic signed [DATA_W-1:0] exp_dout,
        input logic                     exp_err,
        input string                    tag
    );
        @(negedge clk);
        act_sel    = mode;
        data_valid = 1'b1;
        data_in    = din;
        @(posedge clk);
        #1;
        check(out_valid === 1'b1,     {tag, ": out_valid=1"});
        check(data_out  === exp_dout, $sformatf("%s: got=%0d exp=%0d", tag, data_out, exp_dout));
        check(error     === exp_err,  $sformatf("%s: err got=%0b exp=%0b", tag, error, exp_err));
    endtask

    initial begin
        $dumpfile("simulation/waveforms/tb_activation_unit.vcd");
        $dumpvars(0, tb_activation_unit);
        $display("=== tb_activation_unit ===");

        // T1: Reset state
        do_reset();
        check(out_valid === 1'b0 && data_out === 8'sd0 && error === 1'b0 && data_ready === 1'b1,
              "T1 reset state");

        // T2: Bypass mode preserves negative, zero, positive, min/max INT8
        drive_and_check(2'b00, -8'sd128, -8'sd128, 1'b0, "T2 bypass -128");
        drive_and_check(2'b00, -8'sd1,   -8'sd1,   1'b0, "T2 bypass -1");
        drive_and_check(2'b00,  8'sd0,    8'sd0,   1'b0, "T2 bypass 0");
        drive_and_check(2'b00,  8'sd127,  8'sd127, 1'b0, "T2 bypass +127");

        // T3: ReLU mode back-to-back after Bypass
        drive_and_check(2'b01, -8'sd128,  8'sd0,   1'b0, "T3 relu -128");
        drive_and_check(2'b01, -8'sd1,    8'sd0,   1'b0, "T3 relu -1");
        drive_and_check(2'b01,  8'sd0,    8'sd0,   1'b0, "T3 relu 0");
        drive_and_check(2'b01,  8'sd127,  8'sd127, 1'b0, "T3 relu +127");

        // T4: Unsupported modes flag error and output 0 safely, then recover cleanly
        drive_and_check(2'b10,  8'sd55,   8'sd0,   1'b1, "T4 unsupported 2'b10");
        drive_and_check(2'b11, -8'sd55,   8'sd0,   1'b1, "T4 unsupported 2'b11");
        drive_and_check(2'b01,  8'sd42,   8'sd42,  1'b0, "T4 recovery to relu +42");
        drive_and_check(2'b00, -8'sd42,  -8'sd42,  1'b0, "T4 switch to bypass -42");

        // Drain T4 output before testing stall from empty pipeline
        @(negedge clk);
        data_valid = 1'b0;
        @(posedge clk);
        #1;
        check(out_valid === 1'b0, "T4 drain before stall test");

        // T5: Backpressure stall across mode switch (ReLU -> Bypass)
        @(negedge clk);
        out_ready  = 1'b0;
        act_sel    = 2'b01;
        data_valid = 1'b1;
        data_in    = -8'sd25;
        @(posedge clk);
        #1;
        check(out_valid === 1'b1 && data_out === 8'sd0 && error === 1'b0,
              "T5 stall ReLU latched 0");
        check(data_ready === 1'b0, "T5 stall data_ready=0");

        @(negedge clk);
        act_sel = 2'b00;
        data_in = -8'sd99;
        repeat (2) begin
            @(posedge clk);
            #1;
            check(out_valid === 1'b1 && data_out === 8'sd0,
                  "T5 stall holds ReLU output");
        end

        @(negedge clk);
        out_ready = 1'b1;
        @(posedge clk);
        #1;
        check(out_valid === 1'b1 && data_out === -8'sd99 && error === 1'b0,
              "T5 release outputs queued bypass -99");

        @(negedge clk);
        data_valid = 1'b0;
        @(posedge clk);
        #1;
        check(out_valid === 1'b0, "T5 drain");

        // T6: Sync reset mid-error
        drive_and_check(2'b10, 8'sd10, 8'sd0, 1'b1, "T6 pre-reset err");
        @(negedge clk);
        data_valid = 1'b0;
        rst_n      = 1'b0;
        @(posedge clk);
        #1;
        check(out_valid === 1'b0 && data_out === 8'sd0 && error === 1'b0,
              "T6 sync reset clears error and valid");

        if (errors == 0)
            $display("PASS: tb_activation_unit (%0d checks passed)", checks);
        else
            $display("FAIL: tb_activation_unit (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #50000;
        $display("FAIL: tb_activation_unit watchdog timeout");
        $finish;
    end

endmodule
