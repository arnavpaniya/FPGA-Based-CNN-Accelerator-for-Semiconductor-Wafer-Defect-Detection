`timescale 1ns/1ps
//
// Testbench: tb_image_formatter
// Covers spec test 3 (Image Formatting: ordering and representation).
//
// A small 4x2 single-channel image is used so the whole frame can be checked
// pixel by pixel: 8 pixels, 4 per 32-bit word, 2 words per frame.
//
//   T1  Every pixel is emitted once, in raster order, LSB byte of each word first,
//       converted from uint8 to signed INT8 by the zero-point flip.
//   T2  pixel_last marks the final pixel and done pulses once.
//   T3  A frame_last on the wrong word raises error.

module tb_image_formatter;

    localparam int IN_WIDTH    = 32;
    localparam int PIXEL_WIDTH = 8;
    localparam int IMG_WIDTH   = 4;
    localparam int IMG_HEIGHT  = 2;
    localparam int IN_CHANNELS = 1;

    localparam int PIX_PER_WORD = IN_WIDTH / PIXEL_WIDTH;
    localparam int TOTAL_PIX    = IMG_WIDTH * IMG_HEIGHT * IN_CHANNELS;
    localparam int TOTAL_WORDS  = TOTAL_PIX / PIX_PER_WORD;

    logic                          clk, rst_n;
    logic                          start, busy, done, error;
    logic [IN_WIDTH-1:0]           data_in;
    logic                          data_valid, data_ready, frame_last;
    logic signed [PIXEL_WIDTH-1:0] pixel_out;
    logic                          pixel_valid, pixel_ready, pixel_last;

    int errors = 0;
    int checks = 0;
    int done_count = 0;
    int last_count = 0;

    logic signed [PIXEL_WIDTH-1:0] pix_q [$];

    // Reference image: pixel n has raw byte value n+1
    function automatic logic [PIXEL_WIDTH-1:0] raw_pix(input int n);
        return PIXEL_WIDTH'(n + 1);
    endfunction

    // The DUT maps uint8 to signed INT8 with a zero-point flip of the MSB
    function automatic logic signed [PIXEL_WIDTH-1:0] expect_pix(input int n);
        return $signed(raw_pix(n) ^ {1'b1, {(PIXEL_WIDTH-1){1'b0}}});
    endfunction

    image_formatter #(
        .IN_WIDTH    (IN_WIDTH),
        .PIXEL_WIDTH (PIXEL_WIDTH),
        .IMG_WIDTH   (IMG_WIDTH),
        .IMG_HEIGHT  (IMG_HEIGHT),
        .IN_CHANNELS (IN_CHANNELS)
    ) dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .start       (start),
        .busy        (busy),
        .done        (done),
        .error       (error),
        .data_in     (data_in),
        .data_valid  (data_valid),
        .data_ready  (data_ready),
        .frame_last  (frame_last),
        .pixel_out   (pixel_out),
        .pixel_valid (pixel_valid),
        .pixel_ready (pixel_ready),
        .pixel_last  (pixel_last)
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
        if (rst_n && pixel_valid && pixel_ready) begin
            pix_q.push_back(pixel_out);
            if (pixel_last) last_count++;
        end
        if (rst_n && done) done_count++;
    end

    task automatic do_reset();
        rst_n       = 1'b0;
        start       = 1'b0;
        data_in     = '0;
        data_valid  = 1'b0;
        frame_last  = 1'b0;
        pixel_ready = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        pix_q.delete();
        done_count = 0;
        last_count = 0;
    endtask

    task automatic pulse_start();
        @(negedge clk); start = 1'b1;
        @(negedge clk); start = 1'b0;
    endtask

    task automatic send_word(input logic [IN_WIDTH-1:0] d, input logic l);
        @(negedge clk);
        data_in    = d;
        data_valid = 1'b1;
        frame_last = l;
        while (!data_ready) @(negedge clk);
        @(posedge clk);
        @(negedge clk);
        data_valid = 1'b0;
        frame_last = 1'b0;
    endtask

    int w, b, i;
    logic [IN_WIDTH-1:0] word;
    logic ok;

    initial begin
        $display("=== tb_image_formatter ===");

        // ---- T1/T2: a complete, well-formed frame -------------------------
        do_reset();
        pulse_start();
        for (w = 0; w < TOTAL_WORDS; w++) begin
            // Pack 4 pixels per word, pixel 0 in the least significant byte
            word = '0;
            for (b = 0; b < PIX_PER_WORD; b++)
                word[b*PIXEL_WIDTH +: PIXEL_WIDTH] = raw_pix(w*PIX_PER_WORD + b);
            send_word(word, (w == TOTAL_WORDS-1));
        end
        repeat (10) @(negedge clk);

        check(pix_q.size() == TOTAL_PIX, "T1: every pixel emitted exactly once");
        ok = 1'b1;
        for (i = 0; i < pix_q.size(); i++)
            if (pix_q[i] !== expect_pix(i)) begin
                ok = 1'b0;
                $display("    pixel %0d: got %0d expected %0d", i, pix_q[i], expect_pix(i));
            end
        check(ok,                "T1: raster order and signed INT8 conversion correct");
        check(last_count == 1,   "T2: pixel_last marks exactly one pixel");
        check(done_count == 1,   "T2: done pulses once at end of frame");
        check(error === 1'b0,    "T2: no error on a well-formed frame");
        check(busy  === 1'b0,    "T2: formatter returns to idle");

        // ---- T3: frame_last on the wrong word -----------------------------
        do_reset();
        pulse_start();
        word = '0;
        for (b = 0; b < PIX_PER_WORD; b++)
            word[b*PIXEL_WIDTH +: PIXEL_WIDTH] = raw_pix(b);
        send_word(word, 1'b1);          // frame_last on word 0 of a 2-word frame
        repeat (6) @(negedge clk);

        check(error === 1'b1, "T3: frame_last on the wrong word raises error");
        check(busy  === 1'b0, "T3: short frame is abandoned, not left hanging");

        if (errors == 0) $display("PASS: tb_image_formatter (%0d checks)", checks);
        else             $display("FAIL: tb_image_formatter (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_image_formatter timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
