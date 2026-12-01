// Module: bram_controller
// Description: Arbitrates and sequences synchronous BRAM read/write requests
//              across input loading, compute reads, and post-processing writes.

module bram_controller #(
    parameter int DATA_WIDTH = 8,
    parameter int ADDR_WIDTH = 12
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Control
    input  logic                    layer_start,
    input  logic                    ping_pong_swap,
    output logic                    busy,
    output logic                    error,

    // Writer Client 0: Image Formatter (initial input load)
    input  logic                    in_wr_en,
    input  logic [ADDR_WIDTH-1:0]   in_wr_addr,
    input  logic signed [DATA_WIDTH-1:0] in_wr_data,
    output logic                    in_wr_ready,

    // Writer Client 1: Post-Processing (layer output writeback)
    input  logic                    pp_wr_en,
    input  logic [ADDR_WIDTH-1:0]   pp_wr_addr,
    input  logic signed [DATA_WIDTH-1:0] pp_wr_data,
    output logic                    pp_wr_ready,

    // Reader Client: Compute / Line Buffer
    input  logic                    rd_en,
    input  logic [ADDR_WIDTH-1:0]   rd_addr,
    output logic signed [DATA_WIDTH-1:0] rd_data,
    output logic                    rd_valid,

    // Feature Map Buffer Interface
    output logic                    fmap_bank_sel,
    output logic                    fmap_wr_en,
    output logic [ADDR_WIDTH-1:0]   fmap_wr_addr,
    output logic signed [DATA_WIDTH-1:0] fmap_wr_data,
    output logic                    fmap_rd_en,
    output logic [ADDR_WIDTH-1:0]   fmap_rd_addr,
    input  logic signed [DATA_WIDTH-1:0] fmap_rd_data,
    input  logic                    fmap_rd_valid
);

    // TODO: Implement write arbitration, bank toggle, and collision/error detection.

endmodule
