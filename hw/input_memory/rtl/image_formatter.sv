// Module: image_formatter
// Description: Unpacks 32-bit stream words into signed INT8 pixels in raster order
//              (row-major, channel-first for a single channel).
//
//   - Bytes within a word are taken least-significant byte first: pixel 0 of a word
//     is word[7:0], pixel 1 is word[15:8], and so on.
//   - Each uint8 pixel is converted to signed INT8 by subtracting 128
//     (equivalently, flipping the MSB). This matches the assumed zero-point of the
//     quantized model. Confirm this against the PyTorch preprocessing pipeline.
//   - Exactly IMG_WIDTH*IMG_HEIGHT*IN_CHANNELS pixels are emitted per frame.
//     `frame_last` must mark the final input word. Any mismatch sets `error` and
//     aborts the frame. `done` pulses when the last pixel is accepted downstream.

module image_formatter #(
    parameter int IN_WIDTH    = 32,
    parameter int PIXEL_WIDTH = 8,
    parameter int IMG_WIDTH   = 48,
    parameter int IMG_HEIGHT  = 48,
    parameter int IN_CHANNELS = 1
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Control
    input  logic                    start,
    output logic                    busy,
    output logic                    done,
    output logic                    error,

    // Upstream Interface (from axi_stream_input)
    input  logic [IN_WIDTH-1:0]     data_in,
    input  logic                    data_valid,
    output logic                    data_ready,
    input  logic                    frame_last,

    // Downstream Interface (to feature_map_buffer / bram_controller)
    output logic signed [PIXEL_WIDTH-1:0] pixel_out,
    output logic                          pixel_valid,
    input  logic                          pixel_ready,
    output logic                          pixel_last
);

    localparam int PIX_PER_WORD = IN_WIDTH / PIXEL_WIDTH;
    localparam int TOTAL_PIX    = IMG_WIDTH * IMG_HEIGHT * IN_CHANNELS;
    localparam int TOTAL_WORDS  = TOTAL_PIX / PIX_PER_WORD;
    localparam logic [PIXEL_WIDTH-1:0] SIGN_FLIP = {1'b1, {(PIXEL_WIDTH-1){1'b0}}};

    logic [IN_WIDTH-1:0] word_q;
    logic                have_word;
    int                  byte_idx;
    int                  word_cnt;
    int                  pix_cnt;
    logic                busy_q;
    logic                done_q;
    logic                error_q;
    logic                out_valid;
    logic                out_last;
    logic signed [PIXEL_WIDTH-1:0] out_pix;

    logic [PIXEL_WIDTH-1:0] raw_pix;
    logic                   word_mismatch;

    assign busy        = busy_q;
    assign done        = done_q;
    assign error       = error_q;
    assign data_ready  = busy_q && !have_word && (word_cnt < TOTAL_WORDS);
    assign pixel_valid = out_valid;
    assign pixel_out   = out_pix;
    assign pixel_last  = out_last;

    assign raw_pix       = word_q[byte_idx*PIXEL_WIDTH +: PIXEL_WIDTH];
    // A word is the last of the frame iff it is word number TOTAL_WORDS-1,
    // and that word must carry frame_last. Anything else is a mismatch.
    assign word_mismatch = data_valid && data_ready &&
                           ((word_cnt == TOTAL_WORDS-1) != frame_last);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            word_q    <= '0;
            have_word <= 1'b0;
            byte_idx  <= 0;
            word_cnt  <= 0;
            pix_cnt   <= 0;
            busy_q    <= 1'b0;
            done_q    <= 1'b0;
            error_q   <= 1'b0;
            out_valid <= 1'b0;
            out_last  <= 1'b0;
            out_pix   <= '0;
        end else begin
            done_q <= 1'b0;

            // Frame start
            if (start && !busy_q) begin
                busy_q  <= 1'b1;
                word_cnt <= 0;
                pix_cnt  <= 0;
                error_q  <= 1'b0;
            end else if (start && busy_q) begin
                error_q <= 1'b1;
            end

            // Word acceptance. data_ready requires !have_word, and emission below
            // requires have_word, so the two are mutually exclusive and may be
            // written as independent statements.
            if (data_valid && data_ready) begin
                word_q    <= data_in;
                have_word <= 1'b1;
                byte_idx  <= 0;
                word_cnt  <= word_cnt + 1;
            end

            // Pixel emission and output-register drain. This must NOT be chained
            // to the acceptance branch above: if acceptance suppressed the drain,
            // a held pixel would stay valid for a second cycle and be consumed twice.
            if (have_word && (!out_valid || pixel_ready)) begin
                out_valid <= 1'b1;
                out_pix   <= $signed(raw_pix ^ SIGN_FLIP);
                out_last  <= (pix_cnt == TOTAL_PIX-1);
                pix_cnt   <= pix_cnt + 1;
                byte_idx  <= (byte_idx == PIX_PER_WORD-1) ? 0 : byte_idx + 1;
                if (byte_idx == PIX_PER_WORD-1)
                    have_word <= 1'b0;
            end
            else if (out_valid && pixel_ready) begin
                out_valid <= 1'b0;
            end

            // Frame completion: the last pixel has been accepted downstream
            if (busy_q && out_valid && out_last && pixel_ready) begin
                busy_q <= 1'b0;
                done_q <= 1'b1;
            end

            // Frame-size mismatch aborts the frame. Written last so it wins.
            if (word_mismatch) begin
                error_q   <= 1'b1;
                busy_q    <= 1'b0;
                done_q    <= 1'b1;
                have_word <= 1'b0;
                out_valid <= 1'b0;
            end
        end
    end

endmodule
