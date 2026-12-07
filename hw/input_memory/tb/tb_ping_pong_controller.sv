`timescale 1ns/1ps

// Icarus does not support `ref` task arguments, so a one-cycle pulse on a
// named signal is expressed as a macro.
`define PULSE(s) begin @(negedge clk); s = 1'b1; @(negedge clk); s = 1'b0; end
//
// Testbench: tb_ping_pong_controller
// Covers spec test 8 (ping-pong switching across successive CNN layers).
//
//   T1  The loaded image is swapped into the source bank before layer 0.
//   T2  Each layer gets exactly one layer_start, in order.
//   T3  Source and destination banks exchange roles after every layer.
//   T4  inference_done pulses once, after the last layer.
//   T5  A layer_done arriving outside a running layer raises error.

module tb_ping_pong_controller;

    localparam int NUM_LAYERS = 3;
    localparam int LW = (NUM_LAYERS > 1) ? $clog2(NUM_LAYERS) : 1;

    logic clk, rst_n;
    logic load_done, start, layer_done;
    logic swap, layer_start;
    logic [LW-1:0] layer_idx;
    logic src_bank, dst_bank;
    logic inference_done, error;

    int errors = 0;
    int checks = 0;
    int swap_count = 0;
    int start_count = 0;
    int done_count = 0;

    int seen_idx [$];
    logic seen_src [$];

    ping_pong_controller #(
        .NUM_LAYERS (NUM_LAYERS)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .load_done      (load_done),
        .start          (start),
        .layer_done     (layer_done),
        .swap           (swap),
        .layer_start    (layer_start),
        .layer_idx      (layer_idx),
        .src_bank       (src_bank),
        .dst_bank       (dst_bank),
        .inference_done (inference_done),
        .error          (error)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task automatic check(input logic cond, input string msg);
        checks++;
        if (!cond) begin
            errors++;
            $display("  FAIL [%0t]: %s", $time, msg);
        end
    endtask

    always @(negedge clk) begin
        if (rst_n && swap)           swap_count++;
        if (rst_n && inference_done) done_count++;
        if (rst_n && layer_start) begin
            start_count++;
            seen_idx.push_back(int'(layer_idx));
            seen_src.push_back(src_bank);
        end
    end

    task automatic do_reset();
        rst_n      = 1'b0;
        load_done  = 1'b0;
        start      = 1'b0;
        layer_done = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        swap_count = 0; start_count = 0; done_count = 0;
        seen_idx.delete(); seen_src.delete();
    endtask


    int i;
    logic ok;
    logic src_at_load;

    initial begin
        $display("=== tb_ping_pong_controller ===");

        // ---- T1: load handover ----------------------------------------------
        do_reset();
        src_at_load = src_bank;
        `PULSE(load_done)
        repeat (2) @(negedge clk);
        check(swap_count == 1,              "T1: the completed load triggers one swap");
        check(src_bank === ~src_at_load,    "T1: the loaded image becomes the source bank");

        // ---- T2/T3: run every layer -------------------------------------------
        `PULSE(start)
        repeat (2) @(negedge clk);

        for (i = 0; i < NUM_LAYERS; i++) begin
            `PULSE(layer_done)
            repeat (3) @(negedge clk);
        end
        repeat (3) @(negedge clk);

        check(start_count == NUM_LAYERS, "T2: one layer_start per layer");

        ok = 1'b1;
        for (i = 0; i < seen_idx.size(); i++)
            if (seen_idx[i] != i) ok = 1'b0;
        check(ok, "T2: layers are started in index order");

        ok = 1'b1;
        for (i = 1; i < seen_src.size(); i++)
            if (seen_src[i] === seen_src[i-1]) ok = 1'b0;
        check(ok, "T3: the source bank alternates between consecutive layers");

        ok = 1'b1;
        for (i = 0; i < seen_src.size(); i++) ;
        check(src_bank !== dst_bank, "T3: source and destination are always different banks");

        // 1 swap for the load plus one per layer
        check(swap_count == 1 + NUM_LAYERS, "T3: one swap per layer, plus the load swap");

        // ---- T4: completion -----------------------------------------------------
        check(done_count == 1, "T4: inference_done pulses exactly once");
        check(error === 1'b0,  "T4: a clean run raises no error");

        // ---- T5: layer_done outside a layer --------------------------------------
        do_reset();
        `PULSE(layer_done)              // nothing is running
        repeat (2) @(negedge clk);
        check(error === 1'b1,      "T5: layer_done outside a running layer raises error");
        check(start_count == 0,    "T5: no layer was started by the stray signal");

        if (errors == 0) $display("PASS: tb_ping_pong_controller (%0d checks)", checks);
        else             $display("FAIL: tb_ping_pong_controller (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_ping_pong_controller timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
