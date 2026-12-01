// Module: line_buffer
// Description: Spatial row buffer for convolution window generation.
//              Stores incoming feature-map rows to provide parallel row taps
//              for KxK spatial kernels without re-reading external memory.

module line_buffer #(
    parameter int DATA_WIDTH  = 8,
    parameter int MAX_WIDTH   = 48,
    parameter int KERNEL_SIZE = 3
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Configuration / Control
    input  logic [$clog2(MAX_WIDTH+1)-1:0] img_width,
    input  logic                           clear,

    // Input Pixel Stream
    input  logic signed [DATA_WIDTH-1:0]   data_in,
    input  logic                           data_valid,
    output logic                           data_ready,

    // Parallel Row Outputs (KERNEL_SIZE rows)
    output logic signed [DATA_WIDTH-1:0]   row_out [KERNEL_SIZE],
    output logic                           row_valid,
    input  logic                           row_ready
);

    // TODO: Implement circular row-buffer BRAM/register array and row tap alignment.

endmodule
