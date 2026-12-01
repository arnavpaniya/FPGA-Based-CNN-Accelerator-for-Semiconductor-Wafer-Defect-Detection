`timescale 1ns/1ps
//
// Testbench: tb_memory_address_generator
// Covers spec test 7 (address boundaries; no invalid memory location is accessed).
//
//   T1  CHW layout addresses match the reference formula for every coordinate.
//   T2  HWC layout addresses match the reference formula for every coordinate.
//   T3  base_addr is applied as an offset.
//   T4  Out-of-range coordinates raise error and withhold addr_valid.
//   T5  An address that would exceed the memory depth raises error.
//   T6  The CHW and HWC sweeps each cover the tensor exactly once (no collisions,
//       no gaps), which is what guarantees no feature-map value is overwritten.

module tb_memory_address_generator;

    localparam int ADDR_WIDTH = 12;
    localparam int COORD_W    = 16;

    localparam int W = 4;
    localparam int H = 3;
    localparam int C = 2;

    logic                  clk, rst_n;
    logic [ADDR_WIDTH-1:0] base_addr;
    logic [COORD_W-1:0]    dim_w, dim_h, dim_c;
    logic                  layout_hwc;
    logic                  req;
    logic [COORD_W-1:0]    row, col, ch;
    logic [ADDR_WIDTH-1:0] addr;
    logic                  addr_valid, error;

    int errors = 0;
    int checks = 0;

    memory_address_generator #(
        .ADDR_WIDTH (ADDR_WIDTH),
        .COORD_W    (COORD_W)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .base_addr  (base_addr),
        .dim_w      (dim_w),
        .dim_h      (dim_h),
        .dim_c      (dim_c),
        .layout_hwc (layout_hwc),
        .req        (req),
        .row        (row),
        .col        (col),
        .ch         (ch),
        .addr       (addr),
        .addr_valid (addr_valid),
        .error      (error)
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

    task automatic request(input int r, input int c_, input int k);
        @(negedge clk);
        req = 1'b1;
        row = COORD_W'(r);
        col = COORD_W'(c_);
        ch  = COORD_W'(k);
        @(posedge clk);
        @(negedge clk);
        req = 1'b0;         // addr / addr_valid / error are settled now
    endtask

    localparam int ADDR_SPACE = 1 << ADDR_WIDTH;

    int r, c_, k, i;
    int expect_addr;
    int cover_cnt;
    logic ok;
    // hit[a] counts how many times address a was generated during a sweep.
    // A plain array is used because Icarus does not support associative arrays.
    int hit [0:ADDR_SPACE-1];

    task automatic clear_hits();
        for (int n = 0; n < ADDR_SPACE; n++) hit[n] = 0;
    endtask

    // A sweep is correct only if every tensor element maps to its own address:
    // no address generated twice, and exactly C*H*W addresses used.
    task automatic check_coverage(input int expected, input string msg);
        ok = 1'b1;
        cover_cnt = 0;
        for (int n = 0; n < ADDR_SPACE; n++) begin
            if (hit[n] > 1)  ok = 1'b0;
            if (hit[n] == 1) cover_cnt++;
        end
        if (cover_cnt != expected) ok = 1'b0;
        check(ok, msg);
    endtask

    initial begin
        $display("=== tb_memory_address_generator ===");

        rst_n      = 1'b0;
        base_addr  = '0;
        dim_w      = COORD_W'(W);
        dim_h      = COORD_W'(H);
        dim_c      = COORD_W'(C);
        layout_hwc = 1'b0;
        req        = 1'b0;
        row = '0; col = '0; ch = '0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        // ---- T1/T6: CHW sweep ------------------------------------------------
        layout_hwc = 1'b0;
        ok = 1'b1;
        clear_hits();
        for (k = 0; k < C; k++)
            for (r = 0; r < H; r++)
                for (c_ = 0; c_ < W; c_++) begin
                    request(r, c_, k);
                    expect_addr = k*H*W + r*W + c_;
                    if (addr_valid !== 1'b1)        ok = 1'b0;
                    if (error      !== 1'b0)        ok = 1'b0;
                    if (int'(addr) != expect_addr)  ok = 1'b0;
                    hit[int'(addr)]++;
                end
        check(ok, "T1: CHW addresses match ch*H*W + row*W + col");

        check_coverage(C*H*W, "T6: CHW sweep covers every element exactly once");

        // ---- T2/T6: HWC sweep ------------------------------------------------
        layout_hwc = 1'b1;
        ok = 1'b1;
        clear_hits();
        for (r = 0; r < H; r++)
            for (c_ = 0; c_ < W; c_++)
                for (k = 0; k < C; k++) begin
                    request(r, c_, k);
                    expect_addr = (r*W + c_)*C + k;
                    if (addr_valid !== 1'b1)        ok = 1'b0;
                    if (int'(addr) != expect_addr)  ok = 1'b0;
                    hit[int'(addr)]++;
                end
        check(ok, "T2: HWC addresses match (row*W + col)*C + ch");

        check_coverage(C*H*W, "T6: HWC sweep covers every element exactly once");

        // ---- T3: base offset --------------------------------------------------
        layout_hwc = 1'b0;
        base_addr  = 12'd100;
        request(1, 2, 1);
        check(addr === ADDR_WIDTH'(100 + 1*H*W + 1*W + 2), "T3: base_addr offsets the result");
        check(addr_valid === 1'b1, "T3: an in-range offset address stays valid");
        base_addr = '0;

        // ---- T4: out-of-range coordinates ---------------------------------------
        request(H, 0, 0);
        check(error === 1'b1,      "T4: row >= dim_h raises error");
        check(addr_valid === 1'b0, "T4: no valid address for an out-of-range row");

        request(0, W, 0);
        check(error === 1'b1,      "T4: col >= dim_w raises error");
        check(addr_valid === 1'b0, "T4: no valid address for an out-of-range column");

        request(0, 0, C);
        check(error === 1'b1,      "T4: ch >= dim_c raises error");
        check(addr_valid === 1'b0, "T4: no valid address for an out-of-range channel");

        // In-range again: error must clear
        request(0, 0, 0);
        check(error === 1'b0,      "T4: error clears on the next valid request");
        check(addr_valid === 1'b1, "T4: valid request after an error still works");

        // ---- T5: address beyond the memory depth ---------------------------------
        base_addr = ADDR_WIDTH'((1 << ADDR_WIDTH) - 2);     // only 2 words left
        request(0, 3, 0);                                    // offset 3 overflows
        check(error === 1'b1,      "T5: an address past the memory depth raises error");
        check(addr_valid === 1'b0, "T5: no address is emitted past the memory depth");
        check(addr === '0,         "T5: addr is forced to zero rather than wrapping");

        if (errors == 0) $display("PASS: tb_memory_address_generator (%0d checks)", checks);
        else             $display("FAIL: tb_memory_address_generator (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_memory_address_generator timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
