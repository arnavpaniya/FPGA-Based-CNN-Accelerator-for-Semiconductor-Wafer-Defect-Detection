// Module: requantizer
`timescale 1ns/1ps

// Description: Minimal, 100 MHz-pipelined 3-stage fixed-point requantizer
//              converting wide signed accumulations (INT32) to INT8.
//
// Pipeline Stages (single global stall enable for minimal LUT/FF footprint):
//   Stage 1: Signed multiply (data_in * mult_val) + config check
//   Stage 2: Arithmetic right shift (>>> shift_amt) + 1-bit round_up detection
//            (folded into Stage 3 adder to avoid a 64-bit Stage-2 carry chain)
//   Stage 3: (quot + round_up + out_zp) + signed saturation [OUT_MIN, OUT_MAX]
//
// Parameters:
//   IN_W       : Input width (default 32)
//   OUT_W      : Output width (default 8)
//   MULT_W     : Signed multiplier width (default 32; only positive M > 0 valid)
//   SHIFT_W    : Right-shift width (default 6)
//   ROUND_MODE : 0 = round-half-up, 1 = round-half-to-even, 2 = floor/truncate
//
// Latency: 3 clock cycles; throughput: 1 sample/cycle when out_ready == 1.

module requantizer #(
    parameter int IN_W       = 32,
    parameter int OUT_W      = 8,
    parameter int MULT_W     = 32,
    parameter int SHIFT_W    = 6,
    parameter int ROUND_MODE = 0
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Upstream handshake & operands
    input  logic                      data_valid,
    output logic                      data_ready,
    input  logic signed [IN_W-1:0]    data_in,
    input  logic signed [MULT_W-1:0]  mult_val,
    input  logic [SHIFT_W-1:0]        shift_amt,
    input  logic signed [OUT_W-1:0]   out_zp,

    // Downstream handshake & quantized result
    output logic                      out_valid,
    input  logic                      out_ready,
    output logic signed [OUT_W-1:0]   data_out,
    output logic                      sat_flag,
    output logic                      error
);

    localparam int PROD_W = IN_W + MULT_W;
    localparam logic signed [OUT_W-1:0]  OUT_MAX = {1'b0, {(OUT_W-1){1'b1}}};
    localparam logic signed [OUT_W-1:0]  OUT_MIN = {1'b1, {(OUT_W-1){1'b0}}};
    localparam logic signed [PROD_W-1:0] SAT_MAX = {{(PROD_W-OUT_W){1'b0}}, OUT_MAX};
    localparam logic signed [PROD_W-1:0] SAT_MIN = {{(PROD_W-OUT_W){1'b1}}, OUT_MIN};

    // Single-enable backpressure control
    logic s3_valid_q;
    wire  pipe_en    = !s3_valid_q || out_ready;
    assign data_ready = pipe_en;

    // Stage 1 registers
    logic                      s1_valid_q;
    logic signed [PROD_W-1:0]  s1_prod_q;
    logic [SHIFT_W-1:0]        s1_shift_q;
    logic signed [OUT_W-1:0]   s1_zp_q;
    logic                      s1_err_q;

    wire cfg_err_in = mult_val[MULT_W-1] || (mult_val == '0) ||
                      ({1'b0, shift_amt} >= PROD_W[SHIFT_W:0]);

    // Stage 2 combinational shift & 1-bit rounding decision (no 64-bit carry chains!)
    wire signed [PROD_W-1:0] s1_quot      = s1_prod_q >>> s1_shift_q;
    wire                     s1_quot_lsb  = s1_quot[0];
    wire [SHIFT_W-1:0]       s1_sh_m1     = s1_shift_q - {{(SHIFT_W-1){1'b0}}, 1'b1};
    wire                     s1_half_bit  = (s1_shift_q == '0) ? 1'b0 : s1_prod_q[s1_sh_m1];
    wire [SHIFT_W:0]         s1_lshift    = PROD_W[SHIFT_W:0] + 1 - {1'b0, s1_shift_q};
    wire [PROD_W-1:0]        s1_low_bits  = s1_prod_q[PROD_W-1:0] << s1_lshift;
    wire                     s1_sticky    = (s1_shift_q <= {{(SHIFT_W-1){1'b0}}, 1'b1}) ? 1'b0 : (|s1_low_bits);

    logic s2_round_comb;
    always_comb begin
        if (s1_shift_q == '0) begin
            s2_round_comb = 1'b0;
        end else if (ROUND_MODE == 0) begin
            s2_round_comb = s1_half_bit;
        end else if (ROUND_MODE == 1) begin
            s2_round_comb = s1_half_bit && (s1_sticky || s1_quot_lsb);
        end else begin
            s2_round_comb = 1'b0;
        end
    end

    // Stage 2 registers
    logic                      s2_valid_q;
    logic signed [PROD_W-1:0]  s2_quot_q;
    logic                      s2_round_q;
    logic signed [OUT_W-1:0]   s2_zp_q;
    logic                      s2_err_q;

    // Stage 3 combinational round + zero-point add + signed saturation
    wire signed [PROD_W-1:0] s3_zp_ext   = {{(PROD_W-OUT_W){s2_zp_q[OUT_W-1]}}, s2_zp_q};
    wire signed [PROD_W-1:0] s3_rnd_ext  = {{(PROD_W-1){1'b0}}, s2_round_q};
    wire signed [PROD_W-1:0] s3_sum      = s2_quot_q + s3_zp_ext + s3_rnd_ext;
    wire                     s3_ovf_pos  = (s3_sum > SAT_MAX);
    wire                     s3_ovf_neg  = (s3_sum < SAT_MIN);
    wire                     s3_sat_comb = s3_ovf_pos || s3_ovf_neg;
    wire signed [OUT_W-1:0]  s3_out_comb = s3_ovf_pos ? OUT_MAX :
                                           s3_ovf_neg ? OUT_MIN :
                                           s3_sum[OUT_W-1:0];

    // Stage 3 output registers
    logic signed [OUT_W-1:0] s3_out_q;
    logic                    s3_sat_q;
    logic                    s3_err_q;

    assign out_valid = s3_valid_q;
    assign data_out  = s3_out_q;
    assign sat_flag  = s3_sat_q;
    assign error     = s3_err_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            s1_valid_q  <= 1'b0;
            s1_prod_q   <= '0;
            s1_shift_q  <= '0;
            s1_zp_q     <= '0;
            s1_err_q    <= 1'b0;

            s2_valid_q  <= 1'b0;
            s2_quot_q   <= '0;
            s2_round_q  <= 1'b0;
            s2_zp_q     <= '0;
            s2_err_q    <= 1'b0;

            s3_valid_q  <= 1'b0;
            s3_out_q    <= '0;
            s3_sat_q    <= 1'b0;
            s3_err_q    <= 1'b0;
        end else if (pipe_en) begin
            // Stage 1
            s1_valid_q <= data_valid;
            if (data_valid) begin
                s1_prod_q  <= data_in * mult_val;
                s1_shift_q <= shift_amt;
                s1_zp_q    <= out_zp;
                s1_err_q   <= cfg_err_in;
            end else begin
                s1_err_q <= 1'b0;
            end

            // Stage 2
            s2_valid_q <= s1_valid_q;
            s2_quot_q  <= s1_quot;
            s2_round_q <= s2_round_comb;
            s2_zp_q    <= s1_zp_q;
            s2_err_q   <= s1_err_q;

            // Stage 3
            s3_valid_q <= s2_valid_q;
            if (s2_valid_q) begin
                s3_out_q <= s2_err_q ? {OUT_W{1'b0}} : s3_out_comb;
                s3_sat_q <= s2_err_q ? 1'b0          : s3_sat_comb;
                s3_err_q <= s2_err_q;
            end else begin
                s3_sat_q <= 1'b0;
                s3_err_q <= 1'b0;
            end
        end
    end

endmodule
