`timescale 1ns/1ps
//
// Testbench: tb_input_fifo
// Covers spec test 2 (FIFO: empty, full, simultaneous read/write, backpressure).
//
//   T1  Empty on reset; rd_valid low, wr_ready high.
//   T2  Fill to DEPTH: full asserts, wr_ready drops (backpressure).
//   T3  Drain: words come back in write order, then empty asserts.
//   T4  Simultaneous read and write hold the occupancy steady.

module tb_input_fifo;

    localparam int DATA_WIDTH = 32;
    localparam int DEPTH      = 4;
    localparam int ADDR_WIDTH = $clog2(DEPTH);

    logic                  clk, rst_n;
    logic                  wr_valid, wr_ready;
    logic [DATA_WIDTH-1:0] wr_data;
    logic                  rd_ready, rd_valid;
    logic [DATA_WIDTH-1:0] rd_data;
    logic                  full, empty;
    logic [ADDR_WIDTH:0]   count;

    int errors = 0;
    int checks = 0;

    input_fifo #(
        .DATA_WIDTH (DATA_WIDTH),
        .DEPTH      (DEPTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .wr_valid (wr_valid),
        .wr_ready (wr_ready),
        .wr_data  (wr_data),
        .rd_ready (rd_ready),
        .rd_valid (rd_valid),
        .rd_data  (rd_data),
        .full     (full),
        .empty    (empty),
        .count    (count)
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

    int i;
    logic ok;

    initial begin
        $display("=== tb_input_fifo ===");

        rst_n    = 1'b0;
        wr_valid = 1'b0;
        wr_data  = '0;
        rd_ready = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        // ---- T1: empty after reset ---------------------------------------
        check(empty    === 1'b1, "T1: empty asserted after reset");
        check(rd_valid === 1'b0, "T1: rd_valid low when empty");
        check(full     === 1'b0, "T1: not full after reset");
        check(wr_ready === 1'b1, "T1: wr_ready high when not full");
        check(count    == 0,     "T1: count is zero after reset");

        // ---- T2: fill to capacity ----------------------------------------
        ok = 1'b1;
        for (i = 0; i < DEPTH; i++) begin
            @(negedge clk);
            if (wr_ready !== 1'b1) ok = 1'b0;
            wr_valid = 1'b1;
            wr_data  = 32'hC0DE_0000 + i;
            @(posedge clk);
        end
        @(negedge clk);
        wr_valid = 1'b0;

        check(ok,                "T2: wr_ready stayed high for every write up to DEPTH");
        check(full     === 1'b1, "T2: full asserts at DEPTH entries");
        check(wr_ready === 1'b0, "T2: wr_ready drops when full (backpressure)");
        check(count    == DEPTH, "T2: count equals DEPTH");
        check(empty    === 1'b0, "T2: not empty when full");

        // A write offered while full must be refused
        @(negedge clk);
        wr_valid = 1'b1;
        wr_data  = 32'hDEAD_BEEF;
        @(posedge clk);
        @(negedge clk);
        wr_valid = 1'b0;
        check(count == DEPTH, "T2: write while full is refused, count unchanged");

        // ---- T3: drain in order ------------------------------------------
        ok = 1'b1;
        for (i = 0; i < DEPTH; i++) begin
            @(negedge clk);
            if (rd_valid !== 1'b1)                  ok = 1'b0;
            if (rd_data  !== 32'hC0DE_0000 + i)     ok = 1'b0;
            rd_ready = 1'b1;
            @(posedge clk);
        end
        @(negedge clk);
        rd_ready = 1'b0;

        check(ok,                "T3: words read back in write order (FIFO, no DEAD_BEEF)");
        check(empty    === 1'b1, "T3: empty after draining every word");
        check(rd_valid === 1'b0, "T3: rd_valid low once empty");
        check(count    == 0,     "T3: count back to zero");

        // ---- T4: simultaneous read and write -----------------------------
        for (i = 0; i < 2; i++) begin
            @(negedge clk);
            wr_valid = 1'b1;
            wr_data  = 32'h5500_0000 + i;
            @(posedge clk);
        end
        @(negedge clk);
        wr_valid = 1'b0;
        check(count == 2, "T4: two words queued before the concurrent test");

        // Read and write in the same cycle, twice
        for (i = 0; i < 2; i++) begin
            @(negedge clk);
            wr_valid = 1'b1;
            wr_data  = 32'h7700_0000 + i;
            rd_ready = 1'b1;
            @(posedge clk);
        end
        @(negedge clk);
        wr_valid = 1'b0;
        rd_ready = 1'b0;

        check(count == 2, "T4: simultaneous read+write leaves occupancy unchanged");
        check(rd_data === 32'h7700_0000, "T4: head is now the first concurrently written word");

        if (errors == 0) $display("PASS: tb_input_fifo (%0d checks)", checks);
        else             $display("FAIL: tb_input_fifo (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_input_fifo timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
