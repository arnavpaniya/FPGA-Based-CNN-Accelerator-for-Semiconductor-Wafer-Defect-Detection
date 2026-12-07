// Module: memory_address_generator
// Description: Maps a tensor coordinate (row, col, channel) to a linear BRAM address
//              for a given tensor layout, and checks that the address is in bounds.
//
//   Layouts:
//     layout_hwc = 0 (CHW): addr = base + ch*H*W + row*W + col
//     layout_hwc = 1 (HWC): addr = base + (row*W + col)*C + ch
//
//   Request protocol: req with row, col, ch. One cycle later:
//     - if in bounds: addr_valid = 1 and addr holds the address.
//     - if out of bounds (row >= H, col >= W, ch >= C, or address >= 2^ADDR_WIDTH):
//       error = 1 and addr_valid = 0. addr is zero, so no invalid location is used.
//   Both outputs are single-cycle pulses that follow req.

module memory_address_generator #(
    parameter int ADDR_WIDTH = 12,
    parameter int COORD_W    = 16
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Tensor configuration (static during a layer)
    input  logic [ADDR_WIDTH-1:0]   base_addr,
    input  logic [COORD_W-1:0]      dim_w,        // width  (W)
    input  logic [COORD_W-1:0]      dim_h,        // height (H)
    input  logic [COORD_W-1:0]      dim_c,        // channels (C)
    input  logic                    layout_hwc,   // 0 = CHW, 1 = HWC

    // Coordinate request
    input  logic                    req,
    input  logic [COORD_W-1:0]      row,
    input  logic [COORD_W-1:0]      col,
    input  logic [COORD_W-1:0]      ch,

    // Result
    output logic [ADDR_WIDTH-1:0]   addr,
    output logic                    addr_valid,
    output logic                    error
);

    logic [31:0] lin;        // full-precision address before the bounds check
    logic        oob;        // out-of-bounds indication for the request

    always_comb begin
        if (layout_hwc)
            lin = 32'(base_addr) + ((32'(row) * 32'(dim_w) + 32'(col)) * 32'(dim_c)) + 32'(ch);
        else
            lin = 32'(base_addr) + (32'(ch) * 32'(dim_h) * 32'(dim_w)) + (32'(row) * 32'(dim_w)) + 32'(col);

        oob = (row >= dim_h) || (col >= dim_w) || (ch >= dim_c) ||
              (lin >= (32'd1 << ADDR_WIDTH));
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr       <= '0;
            addr_valid <= 1'b0;
            error      <= 1'b0;
        end else begin
            addr_valid <= req && !oob;
            error      <= req && oob;
            if (req && !oob)
                addr <= lin[ADDR_WIDTH-1:0];
            else if (req)
                addr <= '0;
        end
    end

endmodule
