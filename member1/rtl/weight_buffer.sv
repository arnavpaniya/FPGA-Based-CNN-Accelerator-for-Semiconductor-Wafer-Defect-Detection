// Module: weight_buffer
// Description: On-chip BRAM storage for quantized convolution and classifier
//              weights, supporting synchronous read access for the compute engine.

module weight_buffer #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH      = 4096,
    parameter int ADDR_WIDTH = $clog2(DEPTH),
    parameter int NUM_LANES  = 4
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Write Port (weight loading)
    input  logic                    wr_en,
    input  logic [ADDR_WIDTH-1:0]   wr_addr,
    input  logic signed [DATA_WIDTH-1:0] wr_data,

    // Read Port (compute engine)
    input  logic                    rd_en,
    input  logic [ADDR_WIDTH-1:0]   rd_addr,
    output logic signed [DATA_WIDTH-1:0] rd_data [NUM_LANES],
    output logic                    rd_valid
);

    // TODO: Implement banked/wide BRAM storage for parallel MAC lane reads.

endmodule
