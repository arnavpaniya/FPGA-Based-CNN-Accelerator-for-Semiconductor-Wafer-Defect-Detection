// Module: fc_mac
`timescale 1ns/1ps

// Description: Minimal sequential signed multiply-accumulate (MAC) unit for
//              the final Fully Connected (FC) classifier layer.
//
// Operation:
//   Y = sum_{i=0}^{N-1} (feat_in[i] * weight_in[i]) + bias_in
//
// Resource Footprint (XC7Z020):
//   1 x DSP48E1 (INT8 x INT8 -> INT16 product + INT32 accumulation).
//
// Control Semantics:
//   - clear_acc=1, mac_valid=0 : Clears acc_out (or preloads bias_in if load_bias=1)
//                                and resets sticky overflow.
//   - clear_acc=1, mac_valid=1 : Starts a new neuron on the first MAC beat
//                                (base = load_bias ? bias_in : 0) + feat*weight.
//   - mac_valid=1, mac_last=1  : Completes current neuron and asserts result_valid.

module fc_mac #(
    parameter int DATA_W   = 8,
    parameter int WEIGHT_W = 8,
    parameter int BIAS_W   = 32,
    parameter int ACC_W    = 32,
    parameter bit SATURATE = 1'b1
) (
    input  logic                        clk,
    input  logic                        rst_n,

    // Accumulator control & bias preload
    input  logic                        clear_acc,
    input  logic                        load_bias,
    input  logic signed [BIAS_W-1:0]    bias_in,

    // Streaming MAC operands
    input  logic                        mac_valid,
    input  logic                        mac_last,
    input  logic signed [DATA_W-1:0]    feat_in,
    input  logic signed [WEIGHT_W-1:0]  weight_in,

    // Downstream result handshake
    output logic                        result_valid,
    input  logic                        result_ready,
    output logic signed [ACC_W-1:0]     acc_out,
    output logic                        overflow
);

    localparam int PROD_W = DATA_W + WEIGHT_W;
    localparam int SUM_W  = ACC_W + 1;

    localparam logic signed [SUM_W-1:0] ACC_MAX = {1'b0, 1'b0, {(ACC_W-1){1'b1}}};
    localparam logic signed [SUM_W-1:0] ACC_MIN = {1'b1, 1'b1, {(ACC_W-1){1'b0}}};
    localparam logic signed [ACC_W-1:0] OUT_MAX = {1'b0, {(ACC_W-1){1'b1}}};
    localparam logic signed [ACC_W-1:0] OUT_MIN = {1'b1, {(ACC_W-1){1'b0}}};

    logic signed [ACC_W-1:0] acc_q;
    logic                    result_valid_q;
    logic                    overflow_q;

    // Extended operands for exact signed addition & overflow detection
    (* use_dsp = "yes" *) wire signed [PROD_W-1:0] prod = feat_in * weight_in;
    wire signed [SUM_W-1:0]  prod_ext  = {{(SUM_W-PROD_W){prod[PROD_W-1]}}, prod};
    wire signed [ACC_W-1:0]  bias_fit  = bias_in[ACC_W-1:0];
    wire signed [SUM_W-1:0]  bias_ext  = {{(SUM_W-BIAS_W){bias_in[BIAS_W-1]}}, bias_in};
    wire signed [SUM_W-1:0]  acc_ext   = {acc_q[ACC_W-1], acc_q};

    wire signed [SUM_W-1:0]  base_ext  = clear_acc ? (load_bias ? bias_ext : {SUM_W{1'b0}}) : acc_ext;
    wire signed [SUM_W-1:0]  sum_full  = base_ext + prod_ext;
    wire                     ovf_pos   = (BIAS_W <= ACC_W)
                                         ? (!sum_full[ACC_W] && sum_full[ACC_W-1])
                                         : (sum_full > ACC_MAX);
    wire                     ovf_neg   = (BIAS_W <= ACC_W)
                                         ? (sum_full[ACC_W] && !sum_full[ACC_W-1])
                                         : (sum_full < ACC_MIN);
    wire                     step_ovf  = ovf_pos || ovf_neg;

    wire signed [ACC_W-1:0]  sum_trunc = sum_full[ACC_W-1:0];
    wire signed [ACC_W-1:0]  next_acc  = SATURATE
                                         ? (ovf_pos ? OUT_MAX : (ovf_neg ? OUT_MIN : sum_trunc))
                                         : sum_trunc;

    wire hold_result = result_valid_q && !result_ready;

    assign result_valid = result_valid_q;
    assign acc_out      = acc_q;
    assign overflow     = overflow_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            acc_q          <= '0;
            result_valid_q <= 1'b0;
            overflow_q     <= 1'b0;
        end else if (!hold_result) begin
            if (result_valid_q && result_ready)
                result_valid_q <= 1'b0;

            if (mac_valid) begin
                acc_q      <= next_acc;
                overflow_q <= (clear_acc ? 1'b0 : overflow_q) || step_ovf;
                if (mac_last)
                    result_valid_q <= 1'b1;
            end else if (clear_acc) begin
                acc_q      <= load_bias ? bias_fit : {ACC_W{1'b0}};
                overflow_q <= 1'b0;
            end
        end
    end

endmodule
