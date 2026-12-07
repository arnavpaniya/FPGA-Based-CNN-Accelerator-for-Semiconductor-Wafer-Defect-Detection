// Module: relu_unit
`timescale 1ns/1ps

// Description: Signed Rectified Linear Unit (ReLU) with optional asymmetric
//              zero-point clamp threshold and valid/ready backpressure.
//
// Operation:
//   threshold = (USE_ZP == 1) ? zero_point : 0
//   data_out  = (data_in < threshold) ? threshold : data_in
//
// Latency: 1 clock cycle (registered output stage, 1 sample/cycle throughput).

module relu_unit #(
    parameter int DATA_W = 8,
    parameter bit USE_ZP = 1'b0
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Upstream handshake & input
    input  logic                      data_valid,
    output logic                      data_ready,
    input  logic signed [DATA_W-1:0]  data_in,
    input  logic signed [DATA_W-1:0]  zero_point,

    // Downstream handshake & output
    output logic                      out_valid,
    input  logic                      out_ready,
    output logic signed [DATA_W-1:0]  data_out
);

    logic signed [DATA_W-1:0] threshold;
    logic signed [DATA_W-1:0] next_out;

    assign threshold = USE_ZP ? zero_point : {DATA_W{1'b0}};
    assign next_out  = (data_in < threshold) ? threshold : data_in;

    logic                      out_valid_q;
    logic signed [DATA_W-1:0]  data_out_q;

    wire accept_in   = data_valid && data_ready;
    wire consume_out = out_valid_q && out_ready;

    assign data_ready = !out_valid_q || out_ready;
    assign out_valid  = out_valid_q;
    assign data_out   = data_out_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            out_valid_q <= 1'b0;
            data_out_q  <= '0;
        end else begin
            if (accept_in) begin
                out_valid_q <= 1'b1;
                data_out_q  <= next_out;
            end else if (consume_out) begin
                out_valid_q <= 1'b0;
            end
        end
    end

endmodule
