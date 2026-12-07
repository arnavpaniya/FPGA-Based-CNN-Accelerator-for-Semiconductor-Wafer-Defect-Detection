// Module: line_buffer
// Description: Spatial row buffer for convolution window generation.
//
//   Pixels arrive in raster order (row by row, img_width pixels per row). For each
//   accepted pixel at column c the module outputs KERNEL_SIZE vertically aligned taps:
//       row_out[0] = current pixel          (row r,   column c)
//       row_out[1] = pixel one row above    (row r-1, column c)
//       ...
//       row_out[K-1] = pixel K-1 rows above (row r-K+1, column c)
//   Taps are valid once K-1 full rows have been stored (row_valid). Horizontal
//   sliding is left to window_generator, which consumes these taps.
//
//   row_out is a PACKED vector, not an unpacked array: tap k occupies
//   row_out[k*DATA_WIDTH +: DATA_WIDTH] and is interpreted as signed by the
//   consumer. Packed ports are chosen for tool portability (unpacked array ports
//   are not handled consistently across simulators).
//
//   Limitations (see docs): no border padding. Outputs start at row K-1.
//   KERNEL_SIZE must be >= 2. img_width must be <= MAX_WIDTH.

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

    // Parallel Row Outputs: tap k at row_out[k*DATA_WIDTH +: DATA_WIDTH]
    output logic [KERNEL_SIZE*DATA_WIDTH-1:0] row_out,
    output logic                           row_valid,
    input  logic                           row_ready
);

    localparam int COL_W = $clog2(MAX_WIDTH+1);
    localparam int ROW_W = $clog2(KERNEL_SIZE);

    // lines[k][c] holds the pixel k+1 rows above the current row, at column c
    logic signed [DATA_WIDTH-1:0] lines [KERNEL_SIZE-1][MAX_WIDTH];

    logic [COL_W-1:0] col;
    logic [ROW_W-1:0] row_cnt;     // completed rows, saturating at KERNEL_SIZE-1

    wire  accept    = data_valid && data_ready;
    wire  taps_ok   = (row_cnt == ROW_W'(KERNEL_SIZE-1));
    wire  end_of_row = (col == img_width - 1'b1);

    assign data_ready = !row_valid || row_ready;

    always_ff @(posedge clk) begin
        if (!rst_n || clear) begin
            col       <= '0;
            row_cnt   <= '0;
            row_valid <= 1'b0;
        end else begin
            // Output register is drained when consumed. A new accept below
            // overrides this with a fresh row_valid.
            if (row_valid && row_ready)
                row_valid <= 1'b0;

            if (accept) begin
                // Taps use the values stored from earlier rows, not this write
                row_out[0 +: DATA_WIDTH] <= data_in;
                for (int k = 1; k < KERNEL_SIZE; k++)
                    row_out[k*DATA_WIDTH +: DATA_WIDTH] <= lines[k-1][col];
                row_valid <= taps_ok;

                // Shift this column down the line stores
                lines[0][col] <= data_in;
                for (int k = 1; k < KERNEL_SIZE-1; k++)
                    lines[k][col] <= lines[k-1][col];

                // Advance the column and row counters
                if (end_of_row) begin
                    col <= '0;
                    if (row_cnt != ROW_W'(KERNEL_SIZE-1))
                        row_cnt <= row_cnt + 1'b1;
                end else begin
                    col <= col + 1'b1;
                end
            end
        end
    end

endmodule
