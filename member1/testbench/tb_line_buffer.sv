`timescale 1ns/1ps
//
// Testbench: tb_line_buffer
// Covers spec test 6 (Line Buffer: row storage and delivery for window generation).
//
// A 4x4 image is streamed in raster order with pixel (r,c) carrying the value
// r*10 + c, so each tap can be identified by value alone.
//
//   T1  No taps are produced until KERNEL_SIZE-1 rows have been stored.
//   T2  Taps are vertically aligned: row_out[k] is the pixel k rows above.
//   T3  The correct number of windows is produced for the image.
//   T4  clear restarts row accumulation.

module tb_line_buffer;

    localparam int DATA_WIDTH  = 8;
    localparam int MAX_WIDTH   = 4;
    localparam int KERNEL_SIZE = 3;
    localparam int IMG_H       = 4;

    logic                           clk, rst_n;
    logic [$clog2(MAX_WIDTH+1)-1:0] img_width;
    logic                           clear;
    logic signed [DATA_WIDTH-1:0]   data_in;
    logic                           data_valid, data_ready;
    logic [KERNEL_SIZE*DATA_WIDTH-1:0] row_out;    // packed: tap k at k*DATA_WIDTH
    logic                           row_valid, row_ready;

    // Extracts tap k from the packed row_out vector as a signed value
    function automatic int tap(input int k);
        return int'($signed(row_out[k*DATA_WIDTH +: DATA_WIDTH]));
    endfunction

    int errors = 0;
    int checks = 0;

    // Captured taps
    int cap_r [$];
    int cap_c [$];
    int cap_t0 [$];
    int cap_t1 [$];
    int cap_t2 [$];
    int win_count = 0;

    line_buffer #(
        .DATA_WIDTH  (DATA_WIDTH),
        .MAX_WIDTH   (MAX_WIDTH),
        .KERNEL_SIZE (KERNEL_SIZE)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .img_width  (img_width),
        .clear      (clear),
        .data_in    (data_in),
        .data_valid (data_valid),
        .data_ready (data_ready),
        .row_out    (row_out),
        .row_valid  (row_valid),
        .row_ready  (row_ready)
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
        if (rst_n && row_valid && row_ready) begin
            cap_t0.push_back(tap(0));
            cap_t1.push_back(tap(1));
            cap_t2.push_back(tap(2));
            win_count++;
        end
    end

    task automatic do_reset();
        rst_n      = 1'b0;
        img_width  = MAX_WIDTH;
        clear      = 1'b0;
        data_in    = '0;
        data_valid = 1'b0;
        row_ready  = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        cap_t0.delete(); cap_t1.delete(); cap_t2.delete();
        win_count = 0;
    endtask

    task automatic send_pixel(input int v);
        @(negedge clk);
        data_in    = DATA_WIDTH'(v);
        data_valid = 1'b1;
        while (!data_ready) @(negedge clk);
        @(posedge clk);
        @(negedge clk);
        data_valid = 1'b0;
    endtask

    int r, c, i, idx;
    logic ok;

    initial begin
        $display("=== tb_line_buffer ===");

        // ---- T1/T2/T3: stream a 4x4 image ---------------------------------
        do_reset();

        // Rows 0 and 1: fill the line stores, no taps expected yet
        for (r = 0; r < KERNEL_SIZE-1; r++)
            for (c = 0; c < MAX_WIDTH; c++)
                send_pixel(r*10 + c);
        repeat (2) @(negedge clk);
        check(win_count == 0, "T1: no windows until KERNEL_SIZE-1 rows are stored");

        // Remaining rows produce one window per pixel
        for (r = KERNEL_SIZE-1; r < IMG_H; r++)
            for (c = 0; c < MAX_WIDTH; c++)
                send_pixel(r*10 + c);
        repeat (3) @(negedge clk);

        check(win_count == (IMG_H - (KERNEL_SIZE-1)) * MAX_WIDTH,
              "T3: one window per pixel from row KERNEL_SIZE-1 onward");

        // Verify vertical alignment of every captured window
        ok  = 1'b1;
        idx = 0;
        for (r = KERNEL_SIZE-1; r < IMG_H; r++) begin
            for (c = 0; c < MAX_WIDTH; c++) begin
                if (idx < win_count) begin
                    if (cap_t0[idx] != r*10 + c)        ok = 1'b0;
                    if (cap_t1[idx] != (r-1)*10 + c)    ok = 1'b0;
                    if (cap_t2[idx] != (r-2)*10 + c)    ok = 1'b0;
                    if (!ok && idx < 3)
                        $display("    window %0d (r=%0d c=%0d): taps %0d/%0d/%0d",
                                 idx, r, c, cap_t0[idx], cap_t1[idx], cap_t2[idx]);
                end
                idx++;
            end
        end
        check(ok, "T2: row_out[k] is the pixel k rows above, same column");

        // ---- T4: clear restarts accumulation -------------------------------
        @(negedge clk); clear = 1'b1;
        @(negedge clk); clear = 1'b0;
        cap_t0.delete(); cap_t1.delete(); cap_t2.delete();
        win_count = 0;

        for (c = 0; c < MAX_WIDTH; c++) send_pixel(90 + c);
        repeat (2) @(negedge clk);
        check(win_count == 0, "T4: after clear, no windows until rows refill");

        if (errors == 0) $display("PASS: tb_line_buffer (%0d checks)", checks);
        else             $display("FAIL: tb_line_buffer (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_line_buffer timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
