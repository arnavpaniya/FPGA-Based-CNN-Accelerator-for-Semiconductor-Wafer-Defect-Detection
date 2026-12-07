// Module: global_avg_pool
`timescale 1ns/1ps

// Description: Minimal global average pooling (GAP) across HxW spatial elements
//              for each of C channels. Enabled only when required by the model.
//
// Architecture (Minimal XC7Z020 footprint):
//   - Single ACC_W-bit signed spatial accumulator (0 BRAMs).
//   - Single DSP48E1-sized fixed-point reciprocal scaling stage:
//       scaled = (acc * inv_hw_mult + round_offset) >>> inv_hw_shift
//     followed by signed clamp to [-(2^(DATA_W-1)), 2^(DATA_W-1)-1].
//
// Parameters:
//   DATA_W : Signed activation width (default 8)
//   MAX_H  : Maximum spatial height (default 48)
//   MAX_W  : Maximum spatial width (default 48)
//   MAX_C  : Maximum channel count (default 256)
//   ACC_W  : Spatial accumulator width (default DATA_W + 12 = 20 bits)
//   MULT_W : Unsigned reciprocal multiplier width (default 17 -> 18b signed DSP B-port)

module global_avg_pool #(
    parameter int DATA_W = 8,
    parameter int MAX_H  = 48,
    parameter int MAX_W  = 48,
    parameter int MAX_C  = 256,
    parameter int ACC_W  = DATA_W + 12,
    parameter int MULT_W = 17
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Control & configuration
    input  logic                      start,
    input  logic [7:0]                cfg_height,
    input  logic [7:0]                cfg_width,
    input  logic [9:0]                cfg_channels,
    input  logic [MULT_W-1:0]         inv_hw_mult,
    input  logic [5:0]                inv_hw_shift,

    // Upstream spatial stream (channel-major: H*W pixels per channel)
    input  logic                      data_valid,
    output logic                      data_ready,
    input  logic signed [DATA_W-1:0]  data_in,

    // Downstream pooled vector (1 output per channel)
    output logic                      out_valid,
    input  logic                      out_ready,
    output logic signed [DATA_W-1:0]  data_out,

    // Status
    output logic                      busy,
    output logic                      done,
    output logic                      error
);

    localparam int PROD_W = ACC_W + MULT_W + 1;
    localparam int MAX_HW = MAX_H * MAX_W;
    localparam int HW_W   = (MAX_HW <= 2) ? 2 : $clog2(MAX_HW + 1);
    localparam int CH_W   = 10;

    localparam logic signed [DATA_W-1:0] OUT_MAX = {1'b0, {(DATA_W-1){1'b1}}};
    localparam logic signed [DATA_W-1:0] OUT_MIN = {1'b1, {(DATA_W-1){1'b0}}};
    localparam logic signed [PROD_W-1:0] SAT_MAX = {{(PROD_W-DATA_W){1'b0}}, OUT_MAX};
    localparam logic signed [PROD_W-1:0] SAT_MIN = {{(PROD_W-DATA_W){1'b1}}, OUT_MIN};

    typedef enum logic [2:0] {
        ST_IDLE  = 3'd0,
        ST_ACCUM = 3'd1,
        ST_SHIFT = 3'd2,
        ST_SAT   = 3'd3,
        ST_OUT   = 3'd4
    } state_t;

    state_t                    state_q;
    logic [HW_W-1:0]           hw_total_q;
    logic [CH_W-1:0]           ch_total_q;
    logic [HW_W-1:0]           pix_cnt_q;
    logic [CH_W-1:0]           ch_cnt_q;
    logic [MULT_W-1:0]         mult_q;
    logic [5:0]                shift_q;
    logic signed [PROD_W-1:0]  round_off_q;

    logic signed [ACC_W-1:0]   acc_q;
    logic signed [PROD_W-1:0]  prod_q;
    logic signed [PROD_W-1:0]  shifted_q;

    logic                      out_valid_q;
    logic signed [DATA_W-1:0]  data_out_q;
    logic                      done_q;
    logic                      error_q;

    wire [15:0] cfg_hw_full = cfg_height * cfg_width;
    wire cfg_bad = (cfg_height == 8'd0) || (cfg_height > MAX_H[7:0]) ||
                   (cfg_width  == 8'd0) || (cfg_width  > MAX_W[7:0]) ||
                   (cfg_channels == 10'd0) || (cfg_channels > MAX_C[9:0]) ||
                   (inv_hw_mult == '0) || (inv_hw_shift >= PROD_W[5:0]);

    // Combinational scaling split across ST_SHIFT and ST_SAT for >100 MHz timing
    wire signed [PROD_W-1:0] prod_rounded = prod_q + round_off_q;
    wire signed [PROD_W-1:0] prod_shifted = prod_rounded >>> shift_q;

    logic signed [DATA_W-1:0] sat_val;
    assign sat_val = (shifted_q > SAT_MAX) ? OUT_MAX :
                     (shifted_q < SAT_MIN) ? OUT_MIN :
                     shifted_q[DATA_W-1:0];

    wire signed [ACC_W-1:0] data_in_ext = {{(ACC_W-DATA_W){data_in[DATA_W-1]}}, data_in};
    wire signed [ACC_W-1:0] next_acc    = acc_q + data_in_ext;
    wire signed [MULT_W:0]  mult_signed = {1'b0, mult_q};

    assign data_ready = (state_q == ST_ACCUM);
    assign out_valid  = out_valid_q;
    assign data_out   = data_out_q;
    assign busy       = (state_q != ST_IDLE);
    assign done       = done_q;
    assign error      = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q     <= ST_IDLE;
            hw_total_q  <= '0;
            ch_total_q  <= '0;
            pix_cnt_q   <= '0;
            ch_cnt_q    <= '0;
            mult_q      <= '0;
            shift_q     <= '0;
            round_off_q <= '0;
            acc_q       <= '0;
            prod_q      <= '0;
            shifted_q   <= '0;
            out_valid_q <= 1'b0;
            data_out_q  <= '0;
            done_q      <= 1'b0;
            error_q     <= 1'b0;
        end else begin
            done_q <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    out_valid_q <= 1'b0;
                    if (start) begin
                        if (cfg_bad) begin
                            error_q <= 1'b1;
                        end else begin
                            error_q     <= 1'b0;
                            hw_total_q  <= cfg_hw_full[HW_W-1:0];
                            ch_total_q  <= cfg_channels;
                            mult_q      <= inv_hw_mult;
                            shift_q     <= inv_hw_shift;
                            round_off_q <= (inv_hw_shift == 6'd0)
                                           ? {PROD_W{1'b0}}
                                           : ({{(PROD_W-1){1'b0}}, 1'b1} << (inv_hw_shift - 6'd1));
                            pix_cnt_q   <= '0;
                            ch_cnt_q    <= '0;
                            acc_q       <= '0;
                            state_q     <= ST_ACCUM;
                        end
                    end
                end

                ST_ACCUM: begin
                    if (data_valid) begin
                        if (pix_cnt_q == (hw_total_q - {{(HW_W-1){1'b0}}, 1'b1})) begin
                            prod_q    <= next_acc * mult_signed;
                            pix_cnt_q <= '0;
                            acc_q     <= '0;
                            state_q   <= ST_SHIFT;
                        end else begin
                            acc_q     <= next_acc;
                            pix_cnt_q <= pix_cnt_q + {{(HW_W-1){1'b0}}, 1'b1};
                        end
                    end
                end

                ST_SHIFT: begin
                    shifted_q <= prod_shifted;
                    state_q   <= ST_SAT;
                end

                ST_SAT: begin
                    data_out_q  <= sat_val;
                    out_valid_q <= 1'b1;
                    state_q     <= ST_OUT;
                end

                ST_OUT: begin
                    if (out_ready) begin
                        out_valid_q <= 1'b0;
                        if (ch_cnt_q == (ch_total_q - {{(CH_W-1){1'b0}}, 1'b1})) begin
                            done_q  <= 1'b1;
                            state_q <= ST_IDLE;
                        end else begin
                            ch_cnt_q <= ch_cnt_q + {{(CH_W-1){1'b0}}, 1'b1};
                            state_q  <= ST_ACCUM;
                        end
                    end
                end

                default: begin
                    state_q <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
