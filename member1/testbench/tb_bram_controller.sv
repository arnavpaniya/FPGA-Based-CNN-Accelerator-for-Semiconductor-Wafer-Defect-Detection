`timescale 1ns/1ps

// Icarus does not support `ref` task arguments, so a one-cycle pulse on a
// named signal is expressed as a macro.
`define PULSE(s) begin @(negedge clk); s = 1'b1; @(negedge clk); s = 1'b0; end
//
// Testbench: tb_bram_controller
// Covers spec test 4 (memory access coordination) and test 8 (ping-pong switching),
// plus the arbitration rule that two writers never drive the buffer port at once.
//
//   T1  Load phase: the input writer is granted and its data reaches the buffer port.
//   T2  Layer phase: the post-processing writer is granted instead.
//   T3  ping_pong_swap toggles the bank and ends the layer phase.
//   T4  Reads are passed through to the buffer and back unchanged.
//   T5  A phase violation or a two-writer collision is refused and latches error.

module tb_bram_controller;

    localparam int DATA_WIDTH = 8;
    localparam int ADDR_WIDTH = 12;

    logic                         clk, rst_n;
    logic                         layer_start, ping_pong_swap;
    logic                         busy, error;
    logic                         in_wr_en;
    logic [ADDR_WIDTH-1:0]        in_wr_addr;
    logic signed [DATA_WIDTH-1:0] in_wr_data;
    logic                         in_wr_ready;
    logic                         pp_wr_en;
    logic [ADDR_WIDTH-1:0]        pp_wr_addr;
    logic signed [DATA_WIDTH-1:0] pp_wr_data;
    logic                         pp_wr_ready;
    logic                         rd_en;
    logic [ADDR_WIDTH-1:0]        rd_addr;
    logic signed [DATA_WIDTH-1:0] rd_data;
    logic                         rd_valid;
    logic                         fmap_bank_sel;
    logic                         fmap_wr_en;
    logic [ADDR_WIDTH-1:0]        fmap_wr_addr;
    logic signed [DATA_WIDTH-1:0] fmap_wr_data;
    logic                         fmap_rd_en;
    logic [ADDR_WIDTH-1:0]        fmap_rd_addr;
    logic signed [DATA_WIDTH-1:0] fmap_rd_data;
    logic                         fmap_rd_valid;

    int errors = 0;
    int checks = 0;

    bram_controller #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .layer_start    (layer_start),
        .ping_pong_swap (ping_pong_swap),
        .busy           (busy),
        .error          (error),
        .in_wr_en       (in_wr_en),
        .in_wr_addr     (in_wr_addr),
        .in_wr_data     (in_wr_data),
        .in_wr_ready    (in_wr_ready),
        .pp_wr_en       (pp_wr_en),
        .pp_wr_addr     (pp_wr_addr),
        .pp_wr_data     (pp_wr_data),
        .pp_wr_ready    (pp_wr_ready),
        .rd_en          (rd_en),
        .rd_addr        (rd_addr),
        .rd_data        (rd_data),
        .rd_valid       (rd_valid),
        .fmap_bank_sel  (fmap_bank_sel),
        .fmap_wr_en     (fmap_wr_en),
        .fmap_wr_addr   (fmap_wr_addr),
        .fmap_wr_data   (fmap_wr_data),
        .fmap_rd_en     (fmap_rd_en),
        .fmap_rd_addr   (fmap_rd_addr),
        .fmap_rd_data   (fmap_rd_data),
        .fmap_rd_valid  (fmap_rd_valid)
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

    task automatic do_reset();
        rst_n          = 1'b0;
        layer_start    = 1'b0;
        ping_pong_swap = 1'b0;
        in_wr_en       = 1'b0;
        in_wr_addr     = '0;
        in_wr_data     = '0;
        pp_wr_en       = 1'b0;
        pp_wr_addr     = '0;
        pp_wr_data     = '0;
        rd_en          = 1'b0;
        rd_addr        = '0;
        fmap_rd_data   = '0;
        fmap_rd_valid  = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask


    logic bank_before;

    initial begin
        $display("=== tb_bram_controller ===");

        do_reset();
        check(busy  === 1'b0, "reset: controller starts in the load phase");
        check(error === 1'b0, "reset: no error after reset");

        // ---- T1: load phase, input writer granted ---------------------------
        @(negedge clk);
        in_wr_en   = 1'b1;
        in_wr_addr = 12'h123;
        in_wr_data = -8'sd42;
        @(negedge clk);
        check(in_wr_ready  === 1'b1,     "T1: input writer granted during load");
        check(fmap_wr_en   === 1'b1,     "T1: write reaches the buffer port");
        check(fmap_wr_addr === 12'h123,  "T1: address forwarded unchanged");
        check(fmap_wr_data === -8'sd42,  "T1: data forwarded unchanged");
        @(posedge clk);
        @(negedge clk);
        in_wr_en = 1'b0;

        // ---- T4: read passthrough --------------------------------------------
        @(negedge clk);
        rd_en        = 1'b1;
        rd_addr      = 12'h0AB;
        fmap_rd_data = 8'sd77;
        fmap_rd_valid = 1'b1;
        @(negedge clk);
        check(fmap_rd_en   === 1'b1,    "T4: read enable forwarded to the buffer");
        check(fmap_rd_addr === 12'h0AB, "T4: read address forwarded to the buffer");
        check(rd_data      === 8'sd77,  "T4: buffer data returned to the reader");
        check(rd_valid     === 1'b1,    "T4: buffer rd_valid returned to the reader");
        @(negedge clk);
        rd_en = 1'b0; fmap_rd_valid = 1'b0;

        // ---- T2: layer phase, post-processing writer granted -----------------
        `PULSE(layer_start)
        @(negedge clk);
        check(busy === 1'b1, "T2: layer_start enters the layer phase");

        @(negedge clk);
        pp_wr_en   = 1'b1;
        pp_wr_addr = 12'h456;
        pp_wr_data = 8'sd99;
        @(negedge clk);
        check(pp_wr_ready  === 1'b1,    "T2: post-processing writer granted during a layer");
        check(fmap_wr_en   === 1'b1,    "T2: its write reaches the buffer port");
        check(fmap_wr_addr === 12'h456, "T2: its address is forwarded");
        check(fmap_wr_data === 8'sd99,  "T2: its data is forwarded");
        check(error        === 1'b0,    "T2: no error raised by legal traffic");
        @(posedge clk);
        @(negedge clk);
        pp_wr_en = 1'b0;

        // ---- T3: ping-pong swap ----------------------------------------------
        bank_before = fmap_bank_sel;
        `PULSE(ping_pong_swap)
        @(negedge clk);
        check(fmap_bank_sel === ~bank_before, "T3: swap toggles the active bank");
        check(busy          === 1'b0,         "T3: swap ends the layer phase");

        // Two swaps return to the original bank
        `PULSE(layer_start)
        `PULSE(ping_pong_swap)
        @(negedge clk);
        check(fmap_bank_sel === bank_before, "T3: a second swap returns to the first bank");

        // ---- T5: phase violations --------------------------------------------
        // Post-processing write outside a layer
        do_reset();
        @(negedge clk);
        pp_wr_en = 1'b1;
        @(negedge clk);
        check(pp_wr_ready === 1'b0, "T5: post-processing write refused outside a layer");
        check(fmap_wr_en  === 1'b0, "T5: refused write does not reach the buffer");
        @(posedge clk);
        @(negedge clk);
        pp_wr_en = 1'b0;
        check(error === 1'b1, "T5: the violation latches error");

        // Input write during a layer
        do_reset();
        `PULSE(layer_start)
        @(negedge clk);
        in_wr_en = 1'b1;
        @(negedge clk);
        check(in_wr_ready === 1'b0, "T5: input write refused during a layer");
        @(posedge clk);
        @(negedge clk);
        in_wr_en = 1'b0;
        check(error === 1'b1, "T5: that violation latches error too");

        // Both writers at once
        do_reset();
        @(negedge clk);
        in_wr_en = 1'b1;
        pp_wr_en = 1'b1;
        @(negedge clk);
        check(!(in_wr_ready && pp_wr_ready), "T5: two writers are never granted together");
        @(posedge clk);
        @(negedge clk);
        in_wr_en = 1'b0;
        pp_wr_en = 1'b0;
        check(error === 1'b1, "T5: a writer collision latches error");

        if (errors == 0) $display("PASS: tb_bram_controller (%0d checks)", checks);
        else             $display("FAIL: tb_bram_controller (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_bram_controller timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
