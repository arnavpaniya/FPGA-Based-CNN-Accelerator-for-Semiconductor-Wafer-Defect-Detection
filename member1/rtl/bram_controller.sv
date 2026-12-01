// Module: bram_controller
// Description: Arbitrates the single write port of feature_map_buffer between the
//              input loader and the post-processing writeback, tracks the active
//              ping-pong bank, and forwards compute reads.
//
//   Phases:
//     - Load phase (busy = 0): only the input writer (in_wr_*) may write.
//     - Layer phase (busy = 1, from layer_start until ping_pong_swap): only the
//       post-processing writer (pp_wr_*) may write.
//
//   Each write request is acknowledged with *_wr_ready. A request that breaks the
//   phase rule is not acknowledged, and `error` is latched. This covers an input
//   write during a layer, a post-processing write outside a layer, and both
//   writers requesting in the same cycle. Errors clear only on reset.
//
//   Bank handling: `ping_pong_swap` toggles the bank and ends the layer phase.
//   `fmap_bank_sel` is the write bank. The reader uses the opposite bank.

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

    logic bank_q;
    logic busy_q;
    logic error_q;

    wire in_ok = in_wr_en && !busy_q;
    wire pp_ok = pp_wr_en && busy_q && !in_wr_en;
    wire misuse = (in_wr_en && busy_q) || (pp_wr_en && !busy_q) || (in_wr_en && pp_wr_en);

    assign in_wr_ready  = in_ok;
    assign pp_wr_ready  = pp_ok;

    assign fmap_wr_en   = in_ok || pp_ok;
    assign fmap_wr_addr = in_ok ? in_wr_addr : pp_wr_addr;
    assign fmap_wr_data = in_ok ? in_wr_data : pp_wr_data;

    assign fmap_rd_en   = rd_en;
    assign fmap_rd_addr = rd_addr;
    assign rd_data      = fmap_rd_data;
    assign rd_valid     = fmap_rd_valid;

    assign fmap_bank_sel = bank_q;
    assign busy          = busy_q;
    assign error         = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            bank_q  <= 1'b0;
            busy_q  <= 1'b0;
            error_q <= 1'b0;
        end else begin
            if (ping_pong_swap) begin
                bank_q <= ~bank_q;
                busy_q <= 1'b0;
            end else if (layer_start) begin
                busy_q <= 1'b1;
            end

            if (misuse)
                error_q <= 1'b1;
        end
    end

endmodule
