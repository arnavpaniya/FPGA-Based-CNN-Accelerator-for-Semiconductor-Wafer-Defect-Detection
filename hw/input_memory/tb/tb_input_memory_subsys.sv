`timescale 1ns/1ps
//
// Testbench: tb_input_memory_subsys
// Subsystem integration test for all ten Member 1 modules.
//
// Data path under test:
//
//   AXI source --> axi_stream_input --> input_fifo --> image_formatter --> bram_controller
//                  (input_controller starts rx + formatter, reports done/error)       |
//                                                                                     v
//   ping_pong_controller --swap/layer_start--> bram_controller <--> feature_map_buffer
//                                                     ^
//   memory_address_generator --addr/addr_valid--> rd port --> line_buffer (K = 3)
//
//   weight_buffer is loaded and read by the testbench in the same run (it has no
//   dependency on the feature-map path, but it shares the clock/reset convention).
//
// Glue that a real top level (Member 4) would own is kept in this file and is minimal:
//   - TLAST travels with the data through the FIFO as bit 32 of a 33-bit word.
//   - A write-address counter turns the formatter's raster pixel stream into
//     in_wr_addr (CHW, single channel, base 0).
//   - The compute engine is emulated by the testbench: during each layer it reads the
//     source bank through memory_address_generator and writes dst = src ^ MASK(layer)
//     through the post-processing write port, at the same time.
//
// Tests:
//   T1  End-to-end inference with backpressure: stalled BRAM writes and source gaps.
//       Checks image -> BRAM contents, MAG + BRAM readback, line-buffer taps, every
//       ping-pong swap, layer writeback into the destination bank, source-bank
//       isolation, and weight_buffer lane reads.
//   T2  Back-to-back second inference without reset (bank state carries over).
//   E1  Early TLAST: load fails with error, no done, no bank swap.
//   E2  Timeout on a short frame. A reload without reset fails loudly, and a full
//       inference after reset succeeds (recovery).
//   E3  BRAM arbitration misuse: a post-processing write outside a layer and an input
//       write during a layer are both refused and latch bram_controller.error.
//   E4  layer_done while no layer runs latches ping_pong_controller.error.
//   E5  Out-of-bounds address requests raise MAG error and issue no BRAM read.
//
// Stimulus is driven on negedge. Handshakes and monitors sample on posedge, where the
// transfer actually happens (pre-NBA values), so there is no stimulus/sampling race.

module tb_input_memory_subsys;

    // ------------------------------------------------------------------ parameters
    localparam int IMG_W      = 8;
    localparam int IMG_H      = 6;
    localparam int IMG_C      = 1;
    localparam int NPIX       = IMG_W * IMG_H * IMG_C;   // 48 pixels
    localparam int NBEATS     = NPIX / 4;                // 12 x 32-bit beats
    localparam int FIFO_DEPTH = 4;
    localparam int FM_DEPTH   = 64;
    localparam int FM_AW      = 6;
    localparam int K          = 3;
    localparam int NUM_LAYERS = 2;
    localparam int TIMEOUT    = 400;
    localparam int WB_DEPTH   = 64;
    localparam int WB_AW      = 6;
    localparam int LANES      = 4;
    localparam int COORD_W    = 16;
    localparam int LB_W       = $clog2(IMG_W + 1);

    // Emulated per-layer transform: dst = src ^ MASK(layer). Distinct masks make
    // the final output differ from the input, so a bank mix-up cannot pass.
    // (A function, because Icarus does not support unpacked-array parameters.)
    function automatic logic [7:0] MASK(input int layer);
        return (layer == 0) ? 8'h55 : 8'h0F;
    endfunction

    // ------------------------------------------------------------------ signals
    logic clk, rst_n;

    // AXI4-Stream source
    logic [31:0] s_tdata;
    logic        s_tvalid, s_tready, s_tlast;

    // input_controller
    logic load_start, ic_busy, ic_done, ic_error;
    logic rx_start, rx_busy, rx_done, rx_error;
    logic fmt_start, fmt_busy, fmt_done, fmt_error;

    // axi_stream_input -> input_fifo
    logic [31:0] rx_data;
    logic        rx_valid, rx_ready, rx_last;

    // input_fifo -> image_formatter
    logic [32:0] ff_rd_data;
    logic        ff_rd_valid, ff_rd_ready, ff_full, ff_empty;
    logic [$clog2(FIFO_DEPTH):0] ff_count;

    // image_formatter -> bram_controller (input writer)
    logic signed [7:0] pix;
    logic              pix_valid, pix_ready, pix_last;
    logic              wr_stall;              // testbench-injected write backpressure
    logic [FM_AW-1:0]  wr_ptr;
    logic              in_wr_en, in_wr_ready;
    logic signed [7:0] in_wr_data;
    logic              tb_in_wr;              // E3: illegal input write during a layer

    // bram_controller
    logic              layer_start, pp_swap, bc_busy, bc_error;
    logic              pp_wr_en, pp_wr_ready;
    logic [FM_AW-1:0]  pp_wr_addr;
    logic signed [7:0] pp_wr_data;
    logic              rd_en, rd_valid;
    logic [FM_AW-1:0]  rd_addr;
    logic signed [7:0] rd_data;

    // feature_map_buffer
    logic              fm_bank, fm_wr_en, fm_rd_en, fm_rd_valid;
    logic [FM_AW-1:0]  fm_wr_addr, fm_rd_addr;
    logic signed [7:0] fm_wr_data, fm_rd_data;

    // ping_pong_controller
    logic ppc_load_done, tb_load_done, ppc_start, layer_done;
    logic ppc_layer_idx, src_bank, dst_bank, inf_done, ppc_error;

    // memory_address_generator
    logic [FM_AW-1:0]   mag_base, mag_addr;
    logic [COORD_W-1:0] mag_row, mag_col, mag_ch;
    logic               mag_req, mag_hwc, mag_valid, mag_error;

    // line_buffer
    logic           lb_clear, lb_ready, lb_row_valid;
    logic [K*8-1:0] lb_row_out;

    // weight_buffer
    logic                   wb_wr_en, wb_rd_en, wb_rd_valid;
    logic [WB_AW-1:0]       wb_wr_addr, wb_rd_addr;
    logic signed [7:0]      wb_wr_data;
    logic [LANES*8-1:0]     wb_rd_data;

    // ------------------------------------------------------------------ DUT chain
    input_controller #(.TIMEOUT_CYCLES(TIMEOUT)) u_ic (
        .clk, .rst_n,
        .load_start, .busy(ic_busy), .done(ic_done), .error(ic_error),
        .rx_start, .rx_done, .rx_error,
        .fmt_start, .fmt_done, .fmt_error
    );

    axi_stream_input #(.DATA_WIDTH(32), .EXPECTED_BEATS(NBEATS)) u_rx (
        .clk, .rst_n,
        .start(rx_start), .busy(rx_busy), .done(rx_done), .error(rx_error),
        .s_axis_tdata(s_tdata), .s_axis_tvalid(s_tvalid),
        .s_axis_tready(s_tready), .s_axis_tlast(s_tlast),
        .data_out(rx_data), .data_valid(rx_valid), .data_ready(rx_ready),
        .frame_last(rx_last)
    );

    input_fifo #(.DATA_WIDTH(33), .DEPTH(FIFO_DEPTH)) u_fifo (
        .clk, .rst_n,
        .wr_valid(rx_valid), .wr_ready(rx_ready), .wr_data({rx_last, rx_data}),
        .rd_ready(ff_rd_ready), .rd_valid(ff_rd_valid), .rd_data(ff_rd_data),
        .full(ff_full), .empty(ff_empty), .count(ff_count)
    );

    image_formatter #(
        .IN_WIDTH(32), .PIXEL_WIDTH(8),
        .IMG_WIDTH(IMG_W), .IMG_HEIGHT(IMG_H), .IN_CHANNELS(IMG_C)
    ) u_fmt (
        .clk, .rst_n,
        .start(fmt_start), .busy(fmt_busy), .done(fmt_done), .error(fmt_error),
        .data_in(ff_rd_data[31:0]), .data_valid(ff_rd_valid), .data_ready(ff_rd_ready),
        .frame_last(ff_rd_data[32]),
        .pixel_out(pix), .pixel_valid(pix_valid), .pixel_ready(pix_ready),
        .pixel_last(pix_last)
    );

    // Glue: pixel stream -> input write port (raster order == CHW address, C = 1)
    assign in_wr_en   = (pix_valid && !wr_stall) || tb_in_wr;
    assign in_wr_data = tb_in_wr ? 8'sd99 : pix;
    assign pix_ready  = in_wr_ready && !wr_stall;

    always_ff @(posedge clk) begin
        if (!rst_n || load_start) wr_ptr <= '0;
        else if (pix_valid && pix_ready) wr_ptr <= wr_ptr + 1'b1;
    end

    bram_controller #(.DATA_WIDTH(8), .ADDR_WIDTH(FM_AW)) u_bc (
        .clk, .rst_n,
        .layer_start(layer_start), .ping_pong_swap(pp_swap),
        .busy(bc_busy), .error(bc_error),
        .in_wr_en, .in_wr_addr(wr_ptr), .in_wr_data, .in_wr_ready,
        .pp_wr_en, .pp_wr_addr, .pp_wr_data, .pp_wr_ready,
        .rd_en, .rd_addr, .rd_data, .rd_valid,
        .fmap_bank_sel(fm_bank),
        .fmap_wr_en(fm_wr_en), .fmap_wr_addr(fm_wr_addr), .fmap_wr_data(fm_wr_data),
        .fmap_rd_en(fm_rd_en), .fmap_rd_addr(fm_rd_addr),
        .fmap_rd_data(fm_rd_data), .fmap_rd_valid(fm_rd_valid)
    );

    feature_map_buffer #(.DATA_WIDTH(8), .DEPTH(FM_DEPTH)) u_fmb (
        .clk, .rst_n,
        .bank_sel(fm_bank),
        .wr_en(fm_wr_en), .wr_addr(fm_wr_addr), .wr_data(fm_wr_data),
        .rd_en(fm_rd_en), .rd_addr(fm_rd_addr), .rd_data(fm_rd_data), .rd_valid(fm_rd_valid)
    );

    assign ppc_load_done = ic_done || tb_load_done;

    ping_pong_controller #(.NUM_LAYERS(NUM_LAYERS)) u_ppc (
        .clk, .rst_n,
        .load_done(ppc_load_done), .start(ppc_start), .layer_done,
        .swap(pp_swap), .layer_start, .layer_idx(ppc_layer_idx),
        .src_bank, .dst_bank, .inference_done(inf_done), .error(ppc_error)
    );

    memory_address_generator #(.ADDR_WIDTH(FM_AW), .COORD_W(COORD_W)) u_mag (
        .clk, .rst_n,
        .base_addr(mag_base),
        .dim_w(COORD_W'(IMG_W)), .dim_h(COORD_W'(IMG_H)), .dim_c(COORD_W'(IMG_C)),
        .layout_hwc(mag_hwc),
        .req(mag_req), .row(mag_row), .col(mag_col), .ch(mag_ch),
        .addr(mag_addr), .addr_valid(mag_valid), .error(mag_error)
    );

    // A valid address becomes a BRAM read on the next cycle; an OOB request reads nothing
    assign rd_en   = mag_valid;
    assign rd_addr = mag_addr;

    line_buffer #(.DATA_WIDTH(8), .MAX_WIDTH(IMG_W), .KERNEL_SIZE(K)) u_lb (
        .clk, .rst_n,
        .img_width(LB_W'(IMG_W)), .clear(lb_clear),
        .data_in(rd_data), .data_valid(rd_valid), .data_ready(lb_ready),
        .row_out(lb_row_out), .row_valid(lb_row_valid), .row_ready(1'b1)
    );

    weight_buffer #(.DATA_WIDTH(8), .DEPTH(WB_DEPTH), .NUM_LANES(LANES)) u_wb (
        .clk, .rst_n,
        .wr_en(wb_wr_en), .wr_addr(wb_wr_addr), .wr_data(wb_wr_data),
        .rd_en(wb_rd_en), .rd_addr(wb_rd_addr), .rd_data(wb_rd_data), .rd_valid(wb_rd_valid)
    );

    // ------------------------------------------------------------------ clock
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // ------------------------------------------------------------------ scoreboard
    int errors = 0;
    int checks = 0;

    task check(input logic cond, input string msg);
        checks++;
        if (!cond) begin
            errors++;
            $display("  FAIL [%0t]: %s", $time, msg);
        end
    endtask

    logic [7:0]        img_bytes [NPIX];   // raw uint8 image sent over AXI
    logic signed [7:0] exp_src   [NPIX];   // expected contents of the bank being read

    // Event counters and stream monitors (posedge = the real handshake edge)
    int swap_cnt, ls_cnt, inf_cnt, ic_done_cnt, ic_err_cnt, mag_err_cnt;
    int bp_cycles, bank_mismatch, lb_drop;
    bit ff_full_seen;
    logic ic_error_d;

    logic signed [7:0] rd_q [$];           // every BRAM read result, in order
    int                lb_in_cnt, lb_out_cnt, lb_mis;
    int                lb_exp_q [$];       // pixel index of each expected line-buffer output
    logic [LANES*8-1:0] wb_q [$];

    always @(posedge clk) begin
        if (!rst_n) begin
            ic_error_d <= 1'b0;
        end else begin
            ic_error_d <= ic_error;
            if (pp_swap)                 swap_cnt++;
            if (layer_start)             ls_cnt++;
            if (inf_done)                inf_cnt++;
            if (ic_done)                 ic_done_cnt++;
            if (ic_error && !ic_error_d) ic_err_cnt++;
            if (mag_error)               mag_err_cnt++;
            if (s_tvalid && !s_tready && rx_busy) bp_cycles++;
            if (ff_full)                 ff_full_seen = 1'b1;

            // ppc's dst_bank mirrors bram_controller's write bank, except in the one
            // cycle where the swap pulse is in flight.
            if (!pp_swap && dst_bank !== fm_bank) bank_mismatch++;

            // Reads must never be dropped: the line buffer is always ready here
            if (rd_valid && !lb_ready) lb_drop++;

            if (rd_valid) rd_q.push_back(rd_data);

            // Line-buffer scoreboard: pop before push keeps strict FIFO order
            if (lb_row_valid) begin
                int idx;
                lb_out_cnt++;
                if (lb_exp_q.size() == 0) begin
                    lb_mis++;
                end else begin
                    idx = lb_exp_q.pop_front();
                    for (int k = 0; k < K; k++)
                        if (lb_row_out[k*8 +: 8] !== exp_src[idx - k*IMG_W]) lb_mis++;
                end
            end
            if (rd_valid && lb_ready) begin
                if (lb_in_cnt / IMG_W >= K-1) lb_exp_q.push_back(lb_in_cnt);
                lb_in_cnt++;
            end

            if (wb_rd_valid) wb_q.push_back(wb_rd_data);
        end
    end

    // ------------------------------------------------------------------ helpers
    task do_reset();
        rst_n        = 1'b0;
        load_start   = 1'b0;
        s_tdata      = '0;
        s_tvalid     = 1'b0;
        s_tlast      = 1'b0;
        wr_stall     = 1'b0;
        tb_in_wr     = 1'b0;
        tb_load_done = 1'b0;
        pp_wr_en     = 1'b0;
        pp_wr_addr   = '0;
        pp_wr_data   = '0;
        ppc_start    = 1'b0;
        layer_done   = 1'b0;
        mag_base     = '0;
        mag_hwc      = 1'b0;
        mag_req      = 1'b0;
        mag_row      = '0;
        mag_col      = '0;
        mag_ch       = '0;
        lb_clear     = 1'b0;
        wb_wr_en     = 1'b0;
        wb_wr_addr   = '0;
        wb_wr_data   = '0;
        wb_rd_en     = 1'b0;
        wb_rd_addr   = '0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        swap_cnt = 0; ls_cnt = 0; inf_cnt = 0; ic_done_cnt = 0; ic_err_cnt = 0;
        mag_err_cnt = 0; bp_cycles = 0; bank_mismatch = 0; lb_drop = 0;
        ff_full_seen = 1'b0;
    endtask

    task pulse_load_start();
        @(negedge clk); load_start = 1'b1;
        @(negedge clk); load_start = 1'b0;
    endtask

    function logic signed [7:0] bank_word(input logic bank, input int a);
        return bank ? u_fmb.bank1[a] : u_fmb.bank0[a];
    endfunction

    function void make_image(input int seed);
        for (int p = 0; p < NPIX; p++)
            img_bytes[p] = 8'((seed * 13) + (p * 29) + (p * p));
    endfunction

    // Sends `nbeats` AXI beats from img_bytes, TLAST on beat `last_idx`
    // (-1 for none). With `gaps`, TVALID drops for 2 cycles after every third beat.
    task axi_send(input int nbeats, input int last_idx, input bit gaps);
        for (int j = 0; j < nbeats; j++) begin
            if (gaps && (j % 3 == 1)) begin
                @(negedge clk); s_tvalid = 1'b0;
                @(negedge clk);
            end
            @(negedge clk);
            s_tdata  = {img_bytes[4*j+3], img_bytes[4*j+2], img_bytes[4*j+1], img_bytes[4*j]};
            s_tvalid = 1'b1;
            s_tlast  = (j == last_idx);
            do @(posedge clk); while (!s_tready);
        end
        @(negedge clk);
        s_tvalid = 1'b0;
        s_tlast  = 1'b0;
    endtask

    // Write-side backpressure: a long stall (fills the FIFO and stops TREADY),
    // then a sparse stall pattern, then free-running.
    task stall_writes();
        wr_stall = 1'b1;
        repeat (40) @(negedge clk);
        for (int c = 0; c < 60; c++) begin
            wr_stall = (c % 4 == 0);
            @(negedge clk);
        end
        wr_stall = 1'b0;
    endtask

    // Reads every pixel through MAG -> bram_controller -> feature_map_buffer and
    // pushes the stream into the line buffer. Checks values against exp_src.
    task readback_check(input string tag);
        int mis;
        @(negedge clk); lb_clear = 1'b1;
        @(negedge clk); lb_clear = 1'b0;
        rd_q.delete(); lb_exp_q.delete();
        lb_in_cnt = 0; lb_out_cnt = 0; lb_mis = 0;
        mag_base = '0; mag_hwc = 1'b0; mag_ch = '0;
        for (int r = 0; r < IMG_H; r++)
            for (int c = 0; c < IMG_W; c++) begin
                mag_req = 1'b1;
                mag_row = COORD_W'(r);
                mag_col = COORD_W'(c);
                @(negedge clk);
            end
        mag_req = 1'b0;
        repeat (4) @(negedge clk);

        check(rd_q.size() == NPIX, {tag, ": every address read back once"});
        mis = 0;
        for (int p = 0; p < rd_q.size(); p++)
            if (rd_q[p] !== exp_src[p]) mis++;
        check(mis == 0, {tag, ": BRAM readback matches expected tensor"});
        check(lb_out_cnt == (IMG_H - K + 1) * IMG_W, {tag, ": line buffer emits one tap column per pixel from row K-1"});
        check(lb_mis == 0 && lb_exp_q.size() == 0, {tag, ": line buffer taps are the K vertically aligned pixels"});
    endtask

    // Emulated layer writeback through the post-processing port
    task pp_write_all(input int layer);
        int refused;
        refused = 0;
        for (int p = 0; p < NPIX; p++) begin
            @(negedge clk);
            pp_wr_en   = 1'b1;
            pp_wr_addr = FM_AW'(p);
            pp_wr_data = exp_src[p] ^ MASK(layer);
            @(posedge clk);
            if (!pp_wr_ready) refused++;
        end
        @(negedge clk);
        pp_wr_en = 1'b0;
        check(refused == 0, $sformatf("layer %0d: every writeback is granted during the layer", layer));
    endtask

    task weight_check();
        int mis;
        logic [LANES*8-1:0] wb_word;
        for (int a = 0; a < 16; a++) begin
            @(negedge clk);
            wb_wr_en   = 1'b1;
            wb_wr_addr = WB_AW'(a);
            wb_wr_data = 8'(a * 17 - 100);
        end
        // Two tail words at the end of memory, for the out-of-range lane check
        @(negedge clk); wb_wr_addr = WB_AW'(WB_DEPTH-2); wb_wr_data = 8'sd11;
        @(negedge clk); wb_wr_addr = WB_AW'(WB_DEPTH-1); wb_wr_data = 8'sd22;
        @(negedge clk); wb_wr_en = 1'b0;

        wb_q.delete();
        for (int a = 0; a < 16; a += 4) begin
            wb_rd_en = 1'b1; wb_rd_addr = WB_AW'(a);
            @(negedge clk);
        end
        wb_rd_en = 1'b1; wb_rd_addr = WB_AW'(WB_DEPTH-2);
        @(negedge clk);
        wb_rd_en = 1'b0;
        repeat (2) @(negedge clk);

        check(wb_q.size() == 5, "weights: one rd_valid per read request");
        mis = 0;
        for (int i = 0; i < 4 && i < wb_q.size(); i++) begin
            wb_word = wb_q[i];                 // Icarus: no part-select on a queue element
            for (int k = 0; k < LANES; k++)
                if (wb_word[k*8 +: 8] !== 8'((4*i + k) * 17 - 100)) mis++;
        end
        check(mis == 0, "weights: lane k returns word rd_addr+k");
        if (wb_q.size() == 5)
            check(wb_q[4] === {8'd0, 8'd0, 8'sd22, 8'sd11},
                  "weights: lanes past DEPTH read as zero");
    endtask

    // One complete inference: load the image, then NUM_LAYERS emulated layers
    task run_inference(input int seed, input bit bp, input string tag);
        logic bank0;
        int   sw0, ls0, inf0, d0, e0, mis, iso;

        make_image(seed);
        for (int p = 0; p < NPIX; p++) exp_src[p] = img_bytes[p] ^ 8'h80;

        sw0 = swap_cnt; ls0 = ls_cnt; inf0 = inf_cnt; d0 = ic_done_cnt; e0 = ic_err_cnt;
        bank0 = fm_bank;
        bp_cycles = 0; ff_full_seen = 1'b0;

        // ---- load -----------------------------------------------------------
        pulse_load_start();
        fork
            axi_send(NBEATS, NBEATS-1, bp);
            if (bp) stall_writes();
        join
        wait (ic_done_cnt != d0 || ic_err_cnt != e0);
        @(negedge clk);

        check(ic_done_cnt == d0 + 1, {tag, ": input_controller reports done once"});
        check(ic_err_cnt == e0 && !ic_error, {tag, ": load completes without error"});
        if (bp) begin
            check(ff_full_seen,  {tag, ": write stall backs up into a full FIFO"});
            check(bp_cycles > 0, {tag, ": FIFO backpressure reaches TREADY"});
        end
        mis = 0;
        for (int p = 0; p < NPIX; p++)
            if (bank_word(bank0, p) !== exp_src[p]) mis++;
        check(mis == 0, {tag, ": AXI bytes land in BRAM as signed INT8, raster order, LSB first"});

        // load_done -> swap: the loaded bank becomes the read (source) bank
        wait (swap_cnt == sw0 + 1);
        repeat (2) @(negedge clk);
        check(fm_bank == !bank0,   {tag, ": swap after load makes the loaded bank the source"});
        check(src_bank == bank0,   {tag, ": ppc src_bank points at the loaded image"});

        // Weights are loaded while the controller waits for start
        weight_check();

        // ---- layers ---------------------------------------------------------
        @(negedge clk); ppc_start = 1'b1;
        @(negedge clk); ppc_start = 1'b0;

        for (int L = 0; L < NUM_LAYERS; L++) begin
            wait (ls_cnt == ls0 + L + 1);
            @(negedge clk);
            check(bc_busy == 1'b1 && ppc_layer_idx == L,
                  $sformatf("%s layer %0d: layer phase entered with correct index", tag, L));

            // Compute engine reads the source bank while writeback fills the destination
            fork
                readback_check($sformatf("%s layer %0d", tag, L));
                pp_write_all(L);
            join

            mis = 0; iso = 0;
            for (int p = 0; p < NPIX; p++) begin
                if (bank_word(fm_bank, p)  !== (exp_src[p] ^ MASK(L))) mis++;
                if (bank_word(!fm_bank, p) !== exp_src[p])             iso++;
            end
            check(mis == 0, $sformatf("%s layer %0d: writeback lands in the destination bank", tag, L));
            check(iso == 0, $sformatf("%s layer %0d: source bank untouched during writeback", tag, L));

            for (int p = 0; p < NPIX; p++) exp_src[p] = exp_src[p] ^ MASK(L);

            @(negedge clk); layer_done = 1'b1;
            @(negedge clk); layer_done = 1'b0;
        end

        wait (inf_cnt == inf0 + 1);
        repeat (2) @(negedge clk);
        check(swap_cnt == sw0 + NUM_LAYERS + 1, {tag, ": N layers produce N+1 bank swaps"});
        check(bc_busy == 1'b0, {tag, ": bram_controller leaves the layer phase"});

        // After the last swap the final layer output is the readable bank
        readback_check({tag, " final"});

        check(bank_mismatch == 0, {tag, ": ppc dst_bank tracks bram_controller bank"});
        check(lb_drop == 0,       {tag, ": no BRAM read lost at the line buffer"});
        check(!bc_error && !ppc_error, {tag, ": no arbitration or sequencing error"});
    endtask

    // ------------------------------------------------------------------ tests
    int t0;
    logic signed [7:0] v_before;
    logic ready_seen;

    initial begin
        $display("=== tb_input_memory_subsys ===");

        // ---- T1: end-to-end with backpressure ------------------------------
        do_reset();
        run_inference(1, 1'b1, "T1");

        // ---- T2: second inference, no reset --------------------------------
        run_inference(2, 1'b0, "T2");

        // ---- E1: early TLAST ------------------------------------------------
        do_reset();
        make_image(3);
        pulse_load_start();
        axi_send(4, 3, 1'b0);                  // TLAST on beat 3 of 12
        // input_controller aborts on rx_error at once; the formatter flags the same
        // word only when it reaches it (4 pixels/word), so allow it to drain.
        repeat (30) @(negedge clk);
        check(ic_err_cnt == 1 && ic_error, "E1: early TLAST fails the load");
        check(ic_done_cnt == 0,            "E1: no load done on a bad frame");
        check(rx_error && fmt_error,       "E1: receiver and formatter both flag the frame");
        check(swap_cnt == 0 && fm_bank == 1'b0, "E1: failed load does not swap banks");
        check(!ppc_error,                  "E1: ping-pong controller stays clean");

        // ---- E2: timeout, reload without reset, recovery -------------------
        do_reset();
        make_image(4);
        t0 = $time;
        pulse_load_start();
        axi_send(5, -1, 1'b0);                 // short frame, no TLAST
        wait (ic_err_cnt == 1);
        check(($time - t0) / 10 >= TIMEOUT, "E2: error raised by timeout, not earlier");
        check(ic_done_cnt == 0 && swap_cnt == 0, "E2: timed-out load does not complete or swap");
        check(rx_busy, "E2: receiver is left waiting (abandoned, not restarted)");

        pulse_load_start();                    // reload without reset
        repeat (10) @(negedge clk);
        check(ic_err_cnt == 2 && ic_done_cnt == 0,
              "E2: reload without reset fails loudly instead of corrupting the buffer");

        do_reset();
        run_inference(5, 1'b0, "E2 recovery");

        // ---- E3: BRAM arbitration misuse -----------------------------------
        do_reset();
        v_before = u_fmb.bank0[5];
        @(negedge clk);
        pp_wr_en = 1'b1; pp_wr_addr = 6'd5; pp_wr_data = 8'sd77;
        @(posedge clk); ready_seen = pp_wr_ready;
        @(negedge clk); pp_wr_en = 1'b0;
        @(negedge clk);
        check(!ready_seen, "E3: post-processing write outside a layer is refused");
        check(bc_error,    "E3: misuse latches bram_controller.error");
        check(u_fmb.bank0[5] === v_before, "E3: refused write does not reach the buffer");

        do_reset();
        @(negedge clk); tb_load_done = 1'b1;
        @(negedge clk); tb_load_done = 1'b0;
        wait (swap_cnt == 1);
        @(negedge clk); ppc_start = 1'b1;
        @(negedge clk); ppc_start = 1'b0;
        wait (ls_cnt == 1);
        @(negedge clk);
        v_before = bank_word(fm_bank, 0);
        tb_in_wr = 1'b1;
        @(posedge clk); ready_seen = in_wr_ready;
        @(negedge clk); tb_in_wr = 1'b0;
        @(negedge clk);
        check(!ready_seen, "E3: input write during a layer is refused");
        check(bc_error,    "E3: input-during-layer latches bram_controller.error");
        check(bank_word(fm_bank, 0) === v_before, "E3: refused input write does not reach the buffer");

        // ---- E4: layer_done with no layer running ---------------------------
        do_reset();
        @(negedge clk); layer_done = 1'b1;
        @(negedge clk); layer_done = 1'b0;
        @(negedge clk);
        check(ppc_error,      "E4: stray layer_done latches ping_pong_controller.error");
        check(swap_cnt == 0,  "E4: stray layer_done does not swap banks");

        // ---- E5: out-of-bounds addresses -----------------------------------
        do_reset();
        rd_q.delete();
        mag_req = 1'b1; mag_row = COORD_W'(IMG_H); mag_col = '0;          // row == H
        @(negedge clk);
        mag_hwc = 1'b1; mag_base = 6'd40; mag_row = 5; mag_col = 7;       // 40+47 >= 64
        @(negedge clk);
        mag_base = 6'd8; mag_row = 1; mag_col = 2;                        // 8 + 10 = 18
        @(negedge clk);
        mag_req = 1'b0;
        repeat (3) @(negedge clk);
        check(mag_err_cnt == 2, "E5: both out-of-bounds requests raise MAG error");
        check(rd_q.size() == 1, "E5: only the in-bounds request issues a BRAM read");
        check(mag_addr == 6'd18, "E5: HWC address with base offset is correct");

        if (errors == 0) $display("PASS: tb_input_memory_subsys (%0d checks)", checks);
        else             $display("FAIL: tb_input_memory_subsys (%0d of %0d checks failed)", errors, checks);
        $finish;
    end

    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_input_memory_subsys timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
