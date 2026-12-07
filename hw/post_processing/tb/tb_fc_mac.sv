`timescale 1ns/1ps

// Testbench: tb_fc_mac
// Verifies fc_mac.sv:
//   T1: Reset behavior
//   T2: Preload-bias + 8-term signed dot product (positive & negative operands)
//   T3: Simultaneous clear_acc + mac_valid on first term + back-to-back neuron
//   T4: Single-term neuron (mac_last on first beat)
//   T5: Positive & negative INT32 overflow saturation + sticky overflow flag
//   T6: Downstream result_ready=0 hold + sync reset

module tb_fc_mac;

    localparam int DATA_W   = 8;
    localparam int WEIGHT_W = 8;
    localparam int BIAS_W   = 32;
    localparam int ACC_W    = 32;

    logic                        clk;
    logic                        rst_n;
    logic                        clear_acc;
    logic                        load_bias;
    logic signed [BIAS_W-1:0]    bias_in;
    logic                        mac_valid;
    logic                        mac_last;
    logic signed [DATA_W-1:0]    feat_in;
    logic signed [WEIGHT_W-1:0]  weight_in;
    logic                        result_valid;
    logic                        result_ready;
    logic signed [ACC_W-1:0]     acc_out;
    logic                        overflow;

    fc_mac #(
        .DATA_W   (DATA_W),
        .WEIGHT_W (WEIGHT_W),
        .BIAS_W   (BIAS_W),
        .ACC_W    (ACC_W),
        .SATURATE (1'b1)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .clear_acc    (clear_acc),
        .load_bias    (load_bias),
        .bias_in      (bias_in),
        .mac_valid    (mac_valid),
        .mac_last     (mac_last),
        .feat_in      (feat_in),
        .weight_in    (weight_in),
        .result_valid (result_valid),
        .result_ready (result_ready),
        .acc_out      (acc_out),
        .overflow     (overflow)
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
        clear_acc    = 1'b0;
        load_bias    = 1'b0;
        bias_in      = '0;
        mac_valid    = 1'b0;
        mac_last     = 1'b0;
        feat_in      = '0;
        weight_in    = '0;
        result_ready = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [7:0] f_vec [0:7];
    logic signed [7:0] w_vec [0:7];
    int expected;

    initial begin
        $dumpfile("simulation/waveforms/tb_fc_mac.vcd");
        $dumpvars(0, tb_fc_mac);
        $display("=== tb_fc_mac ===");

        // T1: Reset checks
        do_reset();
        check(result_valid === 1'b0 && acc_out === 32'sd0 && overflow === 1'b0,
              "T1 reset state");

        // T2: Preload bias (-500), then accumulate 8 signed INT8*INT8 terms
        f_vec[0] = -8'sd128; w_vec[0] =  8'sd127; // -16256
        f_vec[1] = -8'sd128; w_vec[1] = -8'sd128; // +16384
        f_vec[2] =  8'sd10;  w_vec[2] = -8'sd20;  // -200
        f_vec[3] =  8'sd0;   w_vec[3] =  8'sd99;  // 0
        f_vec[4] =  8'sd15;  w_vec[4] =  8'sd3;   // +45
        f_vec[5] = -8'sd7;   w_vec[5] =  8'sd11;  // -77
        f_vec[6] =  8'sd127; w_vec[6] =  8'sd127; // +16129
        f_vec[7] = -8'sd1;   w_vec[7] =  8'sd1;   // -1
        expected = -500 - 16256 + 16384 - 200 + 0 + 45 - 77 + 16129 - 1;

        @(negedge clk);
        clear_acc = 1'b1;
        load_bias = 1'b1;
        bias_in   = -32'sd500;
        @(posedge clk);
        #1;
        check(acc_out === -32'sd500 && result_valid === 1'b0, "T2 bias preloaded");

        @(negedge clk);
        clear_acc = 1'b0;
        load_bias = 1'b0;
        for (int i = 0; i < 8; i++) begin
            @(negedge clk);
            mac_valid = 1'b1;
            mac_last  = (i == 7);
            feat_in   = f_vec[i];
            weight_in = w_vec[i];
            @(posedge clk);
        end
        #1;
        check(result_valid === 1'b1 && acc_out === expected && overflow === 1'b0,
              $sformatf("T2 dot product: got=%0d exp=%0d", acc_out, expected));

        // T3: Back-to-back neuron using simultaneous clear_acc + mac_valid (and gap cycle)
        @(negedge clk);
        clear_acc = 1'b1;
        load_bias = 1'b1;
        bias_in   = 32'sd1000;
        mac_valid = 1'b1;
        mac_last  = 1'b0;
        feat_in   = 8'sd12;
        weight_in = -8'sd10; // 1000 - 120 = 880
        @(posedge clk);
        #1;
        check(result_valid === 1'b0 && acc_out === 32'sd880, "T3 simultaneous clear+mac");

        // Gap cycle with mac_valid=0
        @(negedge clk);
        clear_acc = 1'b0;
        mac_valid = 1'b0;
        @(posedge clk);
        #1;
        check(acc_out === 32'sd880, "T3 idle gap preserves acc");

        // Final beat with result_ready=0 to verify hold
        @(negedge clk);
        result_ready = 1'b0;
        mac_valid    = 1'b1;
        mac_last     = 1'b1;
        feat_in      = 8'sd5;
        weight_in    = 8'sd4; // 880 + 20 = 900
        @(posedge clk);
        #1;
        check(result_valid === 1'b1 && acc_out === 32'sd900, "T3 result_valid asserted");

        @(negedge clk);
        mac_valid = 1'b0;
        mac_last  = 1'b0;
        repeat (2) begin
            @(posedge clk);
            #1;
            check(result_valid === 1'b1 && acc_out === 32'sd900,
                  "T3 held stable under result_ready=0");
        end
        @(negedge clk);
        result_ready = 1'b1;
        @(posedge clk);
        #1;
        check(result_valid === 1'b0, "T3 result_valid cleared on accept");

        // T4: Single-term neuron (clear_acc + mac_valid + mac_last together)
        @(negedge clk);
        clear_acc = 1'b1;
        load_bias = 1'b0;
        mac_valid = 1'b1;
        mac_last  = 1'b1;
        feat_in   = -8'sd11;
        weight_in = -8'sd9; // +99
        @(posedge clk);
        #1;
        check(result_valid === 1'b1 && acc_out === 32'sd99 && overflow === 1'b0,
              "T4 single-term neuron = 99");

        // T5: Positive overflow saturation & sticky overflow across subsequent terms
        @(negedge clk);
        clear_acc = 1'b1;
        load_bias = 1'b1;
        bias_in   = 32'sd2147483640;
        mac_valid = 1'b1;
        mac_last  = 1'b0;
        feat_in   = 8'sd10;
        weight_in = 8'sd10; // +100 -> overflows INT32_MAX
        @(posedge clk);
        #1;
        check(acc_out === 32'sd2147483647 && overflow === 1'b1,
              "T5 positive overflow saturated & flagged");

        @(negedge clk);
        clear_acc = 1'b0;
        mac_valid = 1'b1;
        mac_last  = 1'b1;
        feat_in   = -8'sd1;
        weight_in = 8'sd1; // subtracts 1 -> overflow must stay sticky!
        @(posedge clk);
        #1;
        check(result_valid === 1'b1 && overflow === 1'b1,
              "T5 sticky overflow preserved on mac_last");

        // Negative overflow test
        @(negedge clk);
        clear_acc = 1'b1;
        load_bias = 1'b1;
        bias_in   = -32'sd2147483640;
        mac_valid = 1'b1;
        mac_last  = 1'b1;
        feat_in   = -8'sd10;
        weight_in = 8'sd10; // -100 -> underflows INT32_MIN
        @(posedge clk);
        #1;
        check(acc_out === -32'sd2147483648 && overflow === 1'b1,
              "T5 negative overflow saturated to INT32_MIN & flagged");

        // T6: Sync reset clears valid, acc, and overflow
        @(negedge clk);
        mac_valid = 1'b0;
        rst_n     = 1'b0;
        @(posedge clk);
        #1;
        check(result_valid === 1'b0 && acc_out === 32'sd0 && overflow === 1'b0,
              "T6 sync reset cleared state");

        if (errors == 0)
            $display("PASS: tb_fc_mac (%0d checks passed)", checks);
        else
            $display("FAIL: tb_fc_mac (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #50000;
        $display("FAIL: tb_fc_mac watchdog timeout");
        $finish;
    end

endmodule
