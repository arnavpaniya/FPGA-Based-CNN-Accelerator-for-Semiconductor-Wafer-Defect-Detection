// Module: bias_adder
`timescale 1ns/1ps

// Description: Adds per-channel signed trained bias to raw signed convolution
//              accumulation from Member 2, with configurable signed saturation
//              and AXI-Stream-style valid/ready handshaking.
//
// Operation:
//   sum = sext(acc_in) + sext(bias_in)  [at SUM_W = max(ACC_W, BIAS_W) + 1 bits]
//   If SATURATE == 1: clamps sum to [-(2^(ACC_W-1)), 2^(ACC_W-1)-1].
//   If SATURATE == 0: wraps sum to lower ACC_W bits.
//   Asserts `error` alongside `out_valid` whenever signed overflow occurs.
//
// Latency: 1 clock cycle (registered output stage, 1 sample/cycle throughput).

module bias_adder #(
    parameter int ACC_W    = 32,
    parameter int BIAS_W   = 32,
    parameter bit SATURATE = 1'b1
) (
    input  logic                     clk,
    input  logic                     rst_n,

    // Upstream handshake & operands
    input  logic                     data_valid,
    output logic                     data_ready,
    input  logic signed [ACC_W-1:0]  acc_in,
    input  logic signed [BIAS_W-1:0] bias_in,

    // Downstream handshake & result
    output logic                     out_valid,
    input  logic                     out_ready,
    output logic signed [ACC_W-1:0]  bias_out,
    output logic                     error
);

    localparam int MAX_W = (ACC_W > BIAS_W) ? ACC_W : BIAS_W;
    localparam int SUM_W = MAX_W + 1;

    // Exact signed bounds of ACC_W represented at SUM_W precision
    localparam logic signed [SUM_W-1:0] ACC_MAX = {
        {(SUM_W - ACC_W){1'b0}}, 1'b0, {(ACC_W - 1){1'b1}}
    };
    localparam logic signed [SUM_W-1:0] ACC_MIN = {
        {(SUM_W - ACC_W){1'b1}}, 1'b1, {(ACC_W - 1){1'b0}}
    };

    localparam logic signed [ACC_W-1:0] OUT_MAX = {1'b0, {(ACC_W - 1){1'b1}}};
    localparam logic signed [ACC_W-1:0] OUT_MIN = {1'b1, {(ACC_W - 1){1'b0}}};

    // Combinational extended addition & overflow check
    logic signed [SUM_W-1:0] acc_ext;
    logic signed [SUM_W-1:0] bias_ext;
    logic signed [SUM_W-1:0] sum_full;
    logic                    ovf_pos;
    logic                    ovf_neg;
    logic                    ovf_any;
    logic signed [ACC_W-1:0] sum_trunc;
    logic signed [ACC_W-1:0] next_bias_out;

    assign acc_ext   = {{(SUM_W - ACC_W){acc_in[ACC_W-1]}}, acc_in};
    assign bias_ext  = {{(SUM_W - BIAS_W){bias_in[BIAS_W-1]}}, bias_in};
    assign sum_full  = acc_ext + bias_ext;
    assign sum_trunc = sum_full[ACC_W-1:0];

    assign ovf_pos = (sum_full > ACC_MAX);
    assign ovf_neg = (sum_full < ACC_MIN);
    assign ovf_any = ovf_pos || ovf_neg;

    always_comb begin
        if (SATURATE) begin
            if (ovf_pos)
                next_bias_out = OUT_MAX;
            else if (ovf_neg)
                next_bias_out = OUT_MIN;
            else
                next_bias_out = sum_trunc;
        end else begin
            next_bias_out = sum_trunc;
        end
    end

    // Registered output stage with full valid/ready backpressure
    logic                    out_valid_q;
    logic signed [ACC_W-1:0] bias_out_q;
    logic                    error_q;

    wire accept_in   = data_valid && data_ready;
    wire consume_out = out_valid_q && out_ready;

    assign data_ready = !out_valid_q || out_ready;
    assign out_valid  = out_valid_q;
    assign bias_out   = bias_out_q;
    assign error      = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            out_valid_q <= 1'b0;
            bias_out_q  <= '0;
            error_q     <= 1'b0;
        end else begin
            if (accept_in) begin
                out_valid_q <= 1'b1;
                bias_out_q  <= next_bias_out;
                error_q     <= ovf_any;
            end else if (consume_out) begin
                out_valid_q <= 1'b0;
                error_q     <= 1'b0;
            end
        end
    end

endmodule
