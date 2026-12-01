// Module: feature_map_buffer
// Description: On-chip BRAM storage for input and intermediate feature maps.
//              Supports dual-bank / ping-pong buffering between layers.

module feature_map_buffer #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH      = 4096,
    parameter int ADDR_WIDTH = $clog2(DEPTH)
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Bank Selection (0/1 ping-pong)
    input  logic                    bank_sel,

    // Write Port
    input  logic                    wr_en,
    input  logic [ADDR_WIDTH-1:0]   wr_addr,
    input  logic signed [DATA_WIDTH-1:0] wr_data,

    // Read Port
    input  logic                    rd_en,
    input  logic [ADDR_WIDTH-1:0]   rd_addr,
    output logic signed [DATA_WIDTH-1:0] rd_data,
    output logic                    rd_valid
);

    // TODO: Implement dual-bank BRAM with synchronous read/write and bank switching.

endmodule
