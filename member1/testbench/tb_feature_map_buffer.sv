`timescale 1ns/1ps
//
// Testbench: tb_feature_map_buffer
// Covers spec test 4 (BRAM write/read-back) and the buffer half of test 8
// (ping-pong switching).
//
// Bank convention under test: writes go to bank_sel, reads come from ~bank_sel.
// That is what makes a layer read its source while writing its destination.
//
//   T1  Write-then-read across banks returns the written data.
//   T2  Toggling bank_sel exchanges the source and destination roles.
//   T3  A write to the destination bank cannot disturb the source bank
//       (no unintended overwriting while a layer is being consumed).
//   T4  rd_valid follows rd_en by one cycle.

module tb_feature_map_buffer;

    localparam int DATA_WIDTH = 8;
    localparam int DEPTH      = 64;
    localparam int ADDR_WIDTH = $clog2(DEPTH);

    logic                         clk, rst_n;
    logic                         bank_sel;
    logic                         wr_en;
    logic [ADDR_WIDTH-1:0]        wr_addr;
    logic signed [DATA_WIDTH-1:0] wr_data;
    logic                         rd_en;
    logic [ADDR_WIDTH-1:0]        rd_addr;
    logic signed [DATA_WIDTH-1:0] rd_data;
    logic                         rd_valid;

    int errors = 0;
    int checks = 0;

    feature_map_buffer #(
        .DATA_WIDTH (DATA_WIDTH),
        .DEPTH      (DEPTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .bank_sel (bank_sel),
        .wr_en    (wr_en),
        .wr_addr  (wr_addr),
        .wr_data  (wr_data),
        .rd_en    (rd_en),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .rd_valid (rd_valid)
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

    task automatic write_bank(input logic bank, input int a, input int v);
        @(negedge clk);
        bank_sel = bank;
        wr_en    = 1'b1;
        wr_addr  = ADDR_WIDTH'(a);
        wr_data  = DATA_WIDTH'(v);
        @(posedge clk);
        @(negedge clk);
        wr_en = 1'b0;
    endtask

    // Reads bank ~bank_sel, so set bank_sel to the opposite of the bank wanted.
    // On return, rd_data and rd_valid hold the result of the read.
    task automatic read_from(input logic bank, input int a);
        @(negedge clk);
        bank_sel = ~bank;
        rd_en    = 1'b1;
        rd_addr  = ADDR_WIDTH'(a);
        @(posedge clk);
        @(negedge clk);
        rd_en = 1'b0;
    endtask

    int a;
    logic ok;

    initial begin
        $display("=== tb_feature_map_buffer ===");

        rst_n    = 1'b0;
        bank_sel = 1'b0;
        wr_en    = 1'b0;
        wr_addr  = '0;
        wr_data  = '0;
        rd_en    = 1'b0;
        rd_addr  = '0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        check(rd_valid === 1'b0, "T4: rd_valid low after reset");

        // ---- T1: fill both banks with distinguishable data -----------------
        for (a = 0; a < 8; a++) write_bank(1'b0, a, 100 + a);   // bank 0
        for (a = 0; a < 8; a++) write_bank(1'b1, a, 10 + a);    // bank 1

        ok = 1'b1;
        for (a = 0; a < 8; a++) begin
            read_from(1'b0, a);
            if (rd_valid !== 1'b1)                  ok = 1'b0;
            if (rd_data  !== DATA_WIDTH'(100 + a))  ok = 1'b0;
        end
        check(ok, "T1: bank 0 reads back every written word");

        ok = 1'b1;
        for (a = 0; a < 8; a++) begin
            read_from(1'b1, a);
            if (rd_data !== DATA_WIDTH'(10 + a)) ok = 1'b0;
        end
        check(ok, "T1: bank 1 reads back every written word");

        // ---- T2: the two banks are independent under bank_sel ---------------
        // bank_sel = 0 means: write bank 0, read bank 1
        @(negedge clk); bank_sel = 1'b0; rd_en = 1'b1; rd_addr = ADDR_WIDTH'(3);
        @(posedge clk); @(negedge clk); rd_en = 1'b0;
        check(rd_data === DATA_WIDTH'(13), "T2: with bank_sel=0 the read side is bank 1");

        // bank_sel = 1 means: write bank 1, read bank 0
        @(negedge clk); bank_sel = 1'b1; rd_en = 1'b1; rd_addr = ADDR_WIDTH'(3);
        @(posedge clk); @(negedge clk); rd_en = 1'b0;
        check(rd_data === DATA_WIDTH'(103), "T2: toggling bank_sel swaps the read side to bank 0");

        // ---- T3: writing the destination does not disturb the source --------
        // bank_sel = 1: writes land in bank 1 while bank 0 is being read
        @(negedge clk);
        bank_sel = 1'b1;
        wr_en    = 1'b1;
        wr_addr  = ADDR_WIDTH'(3);
        wr_data  = DATA_WIDTH'(-55);
        @(posedge clk);
        @(negedge clk);
        wr_en = 1'b0;

        read_from(1'b0, 3);
        check(rd_data === DATA_WIDTH'(103), "T3: source bank is untouched by destination writes");
        read_from(1'b1, 3);
        check(rd_data === DATA_WIDTH'(-55), "T3: destination bank took the new value");

        // ---- T4: rd_valid timing ---------------------------------------------
        @(negedge clk);
        rd_en = 1'b0;
        @(posedge clk);
        @(negedge clk);
        check(rd_valid === 1'b0, "T4: rd_valid returns low when no read is issued");

        if (errors == 0) $display("PASS: tb_feature_map_buffer (%0d checks)", checks);
        else             $display("FAIL: tb_feature_map_buffer (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_feature_map_buffer timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
