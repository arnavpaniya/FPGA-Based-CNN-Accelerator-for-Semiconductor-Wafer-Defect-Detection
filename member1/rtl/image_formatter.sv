// Module: image_formatter
// Description: Unpacks and formats incoming stream words into the model's
//              agreed tensor layout and signed INT8 representation.

module image_formatter #(
    parameter int IN_WIDTH    = 32,
    parameter int PIXEL_WIDTH = 8,
    parameter int IMG_WIDTH   = 48,
    parameter int IMG_HEIGHT  = 48,
    parameter int IN_CHANNELS = 1
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Control
    input  logic                    start,
    output logic                    busy,
    output logic                    done,
    output logic                    error,

    // Upstream Interface (from axi_stream_input)
    input  logic [IN_WIDTH-1:0]     data_in,
    input  logic                    data_valid,
    output logic                    data_ready,
    input  logic                    frame_last,

    // Downstream Interface (to feature_map_buffer / bram_controller)
    output logic signed [PIXEL_WIDTH-1:0] pixel_out,
    output logic                          pixel_valid,
    input  logic                          pixel_ready,
    output logic                          pixel_last
);

    // TODO: Implement stream unpacking, tensor ordering, and pixel emission.

endmodule
