// Module: axi_stream_input
// Description: AXI4-Stream slave receiver for incoming wafer image/tensor data.
//              Handles TVALID/TREADY/TLAST handshaking and forwards unpacked
//              stream beats to the downstream image_formatter.

module axi_stream_input #(
    parameter int DATA_WIDTH = 32
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Control
    input  logic                    start,
    output logic                    busy,
    output logic                    done,
    output logic                    error,

    // AXI4-Stream Slave Interface
    input  logic [DATA_WIDTH-1:0]   s_axis_tdata,
    input  logic                    s_axis_tvalid,
    output logic                    s_axis_tready,
    input  logic                    s_axis_tlast,

    // Downstream Interface
    output logic [DATA_WIDTH-1:0]   data_out,
    output logic                    data_valid,
    input  logic                    data_ready,
    output logic                    frame_last
);

    // TODO: Implement AXI4-Stream reception, TLAST tracking, and error handling.

endmodule
