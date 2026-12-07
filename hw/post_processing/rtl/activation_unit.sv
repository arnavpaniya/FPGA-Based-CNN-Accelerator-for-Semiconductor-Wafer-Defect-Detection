// Module: activation_unit
`timescale 1ns/1ps

// Description: Configurable activation selector controlled by Member 4's
//              layer_scheduler. Instantiates relu_unit for ReLU mode and
//              provides a matched-latency bypass path.
//
// Modes (act_sel):
//   2'b00 : Bypass (data_out = data_in)
//   2'b01 : ReLU   (relu_unit: max(0, data_in) or max(zero_point, data_in))
//   2'b10 : Reserved / unsupported -> data_out = 0, error = 1
//   2'b11 : Reserved / unsupported -> data_out = 0, error = 1
//
// Latency: 1 clock cycle across all modes, 1 sample/cycle throughput.

module activation_unit #(
    parameter int DATA_W = 8,
    parameter bit USE_ZP = 1'b0
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Mode control from Member 4 layer_scheduler
    input  logic [1:0]                act_sel,

    // Upstream handshake & input
    input  logic                      data_valid,
    output logic                      data_ready,
    input  logic signed [DATA_W-1:0]  data_in,
    input  logic signed [DATA_W-1:0]  zero_point,

    // Downstream handshake & output
    output logic                      out_valid,
    input  logic                      out_ready,
    output logic signed [DATA_W-1:0]  data_out,
    output logic                      error
);

    localparam logic [1:0] ACT_BYPASS = 2'b00;
    localparam logic [1:0] ACT_RELU   = 2'b01;

    logic                      relu_in_valid;
    logic                      relu_in_ready;
    logic                      relu_out_valid;
    logic signed [DATA_W-1:0]  relu_data_out;

    logic                      aux_out_valid_q;
    logic signed [DATA_W-1:0]  aux_data_out_q;
    logic                      aux_error_q;

    wire any_out_valid = relu_out_valid || aux_out_valid_q;
    wire accept_in     = data_valid && data_ready;
    wire consume_out   = any_out_valid && out_ready;

    assign data_ready    = !any_out_valid || out_ready;
    assign relu_in_valid = accept_in && (act_sel == ACT_RELU);

    relu_unit #(
        .DATA_W (DATA_W),
        .USE_ZP (USE_ZP)
    ) u_relu (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (relu_in_valid),
        .data_ready (relu_in_ready),
        .data_in    (data_in),
        .zero_point (zero_point),
        .out_valid  (relu_out_valid),
        .out_ready  (out_ready),
        .data_out   (relu_data_out)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            aux_out_valid_q <= 1'b0;
            aux_data_out_q  <= '0;
            aux_error_q     <= 1'b0;
        end else begin
            if (accept_in && (act_sel != ACT_RELU)) begin
                aux_out_valid_q <= 1'b1;
                if (act_sel == ACT_BYPASS) begin
                    aux_data_out_q <= data_in;
                    aux_error_q    <= 1'b0;
                end else begin
                    aux_data_out_q <= '0;
                    aux_error_q    <= 1'b1;
                end
            end else if (consume_out) begin
                aux_out_valid_q <= 1'b0;
                aux_error_q     <= 1'b0;
            end
        end
    end

    assign out_valid = relu_out_valid || aux_out_valid_q;
    assign data_out  = relu_out_valid ? relu_data_out : aux_data_out_q;
    assign error     = aux_out_valid_q ? aux_error_q : 1'b0;

endmodule
