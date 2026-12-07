// Horizontal 3x3 window generator for the Member 1 line_buffer interface.
//
// Member 1 supplies three vertically aligned bytes for each accepted column:
//   row_out[23:16] = top row, row_out[15:8] = middle row,
//   row_out[7:0]   = current/bottom row.
// This module stores only horizontal history. It does not store image rows.
// The line buffer suppresses its first two image rows; this module suppresses
// the first two columns of every row and does not add padding.
//
// Packed window byte order is row-major with the first (top-left) pixel in
// window_out[7:0], then top-to-bottom and left-to-right. The last (bottom-right)
// pixel occupies window_out[71:64] when DATA_WIDTH is 8.
//
// img_width must be stable for a frame and in the range 3..MAX_WIDTH. A clear
// starts a new frame's horizontal state but does not latch img_width.
module window_generator #(
    parameter int DATA_WIDTH = 8,
    parameter int MAX_WIDTH  = 48
) (
    input  logic                              clk,
    input  logic                              rst_n,       // active-low synchronous reset
    input  logic                              clear,       // active-high synchronous clear
    input  logic [$clog2(MAX_WIDTH+1)-1:0]    img_width,

    input  logic [3*DATA_WIDTH-1:0]           row_out,
    input  logic                              row_valid,
    output logic                              row_ready,

    output logic [9*DATA_WIDTH-1:0]           window_out,
    output logic                              window_valid,
    input  logic                              window_ready
);

    localparam int COL_WIDTH = $clog2(MAX_WIDTH+1);

    logic [COL_WIDTH-1:0] column_index;

    // Before the current column is accepted, each history contains the two
    // previous bytes: [upper] is column x-2 and [lower] is column x-1.
    logic [2*DATA_WIDTH-1:0] top_history;
    logic [2*DATA_WIDTH-1:0] middle_history;
    logic [2*DATA_WIDTH-1:0] bottom_history;

    wire input_accept = row_valid && row_ready;
    wire end_of_row   = (column_index == (img_width - 1'b1));

    // A one-entry output buffer supports a consume and replacement on the
    // same clock edge. While full and stalled, it blocks new row taps.
    assign row_ready = rst_n && !clear && (!window_valid || window_ready);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            column_index <= '0;
            top_history  <= '0;
            middle_history <= '0;
            bottom_history <= '0;
            window_out   <= '0;
            window_valid <= 1'b0;
        end else if (clear) begin
            column_index <= '0;
            top_history  <= '0;
            middle_history <= '0;
            bottom_history <= '0;
            window_out   <= '0;
            window_valid <= 1'b0;
        end else begin
            // Retire a consumed output. An accepted input below can replace it
            // on this same edge and set window_valid again.
            if (window_valid && window_ready)
                window_valid <= 1'b0;

            if (input_accept) begin
                if (column_index >= 2) begin
                    // Each row is packed left-to-right, starting at bit zero.
                    window_out[0*DATA_WIDTH +: DATA_WIDTH] <= top_history[2*DATA_WIDTH-1 -: DATA_WIDTH];
                    window_out[1*DATA_WIDTH +: DATA_WIDTH] <= top_history[DATA_WIDTH-1:0];
                    window_out[2*DATA_WIDTH +: DATA_WIDTH] <= row_out[2*DATA_WIDTH +: DATA_WIDTH];

                    window_out[3*DATA_WIDTH +: DATA_WIDTH] <= middle_history[2*DATA_WIDTH-1 -: DATA_WIDTH];
                    window_out[4*DATA_WIDTH +: DATA_WIDTH] <= middle_history[DATA_WIDTH-1:0];
                    window_out[5*DATA_WIDTH +: DATA_WIDTH] <= row_out[DATA_WIDTH +: DATA_WIDTH];

                    window_out[6*DATA_WIDTH +: DATA_WIDTH] <= bottom_history[2*DATA_WIDTH-1 -: DATA_WIDTH];
                    window_out[7*DATA_WIDTH +: DATA_WIDTH] <= bottom_history[DATA_WIDTH-1:0];
                    window_out[8*DATA_WIDTH +: DATA_WIDTH] <= row_out[0 +: DATA_WIDTH];
                    window_valid <= 1'b1;
                end else begin
                    // No horizontal 3-pixel span exists for columns 0 or 1.
                    window_valid <= 1'b0;
                end

                if (end_of_row) begin
                    // Do not let the last columns of one row enter the next.
                    column_index  <= '0;
                    top_history   <= '0;
                    middle_history <= '0;
                    bottom_history <= '0;
                end else begin
                    column_index <= column_index + 1'b1;
                    top_history <= {top_history[DATA_WIDTH-1:0],
                                    row_out[2*DATA_WIDTH +: DATA_WIDTH]};
                    middle_history <= {middle_history[DATA_WIDTH-1:0],
                                       row_out[DATA_WIDTH +: DATA_WIDTH]};
                    bottom_history <= {bottom_history[DATA_WIDTH-1:0],
                                       row_out[0 +: DATA_WIDTH]};
                end
            end
        end
    end

endmodule
