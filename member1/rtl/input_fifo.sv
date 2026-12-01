// Module: input_fifo
// Description: Synchronous first-word-fall-through FIFO that buffers AXI-Stream
//              words between axi_stream_input and image_formatter and applies
//              backpressure when full.
//
//   - Write side: a write is accepted when wr_valid && wr_ready (wr_ready = !full).
//   - Read side:  rd_valid = !empty and rd_data shows the head word combinationally,
//                 so a read is taken when rd_valid && rd_ready.
//   - Simultaneous read and write are supported. When full, a write is refused
//     while a read still proceeds.

module input_fifo #(
    parameter int DATA_WIDTH = 32,
    parameter int DEPTH      = 16,                 // must be a power of two
    parameter int ADDR_WIDTH = $clog2(DEPTH)
) (
    input  logic                  clk,
    input  logic                  rst_n,

    // Write side
    input  logic                  wr_valid,
    output logic                  wr_ready,
    input  logic [DATA_WIDTH-1:0] wr_data,

    // Read side (first-word-fall-through)
    input  logic                  rd_ready,
    output logic                  rd_valid,
    output logic [DATA_WIDTH-1:0] rd_data,

    // Status
    output logic                  full,
    output logic                  empty,
    output logic [ADDR_WIDTH:0]   count
);

    logic [DATA_WIDTH-1:0] mem [DEPTH];
    logic [ADDR_WIDTH:0]   wr_ptr;   // one extra bit distinguishes full from empty
    logic [ADDR_WIDTH:0]   rd_ptr;

    wire do_wr = wr_valid && wr_ready;
    wire do_rd = rd_valid && rd_ready;

    assign count    = wr_ptr - rd_ptr;
    assign empty    = (count == '0);
    assign full     = (count == (ADDR_WIDTH+1)'(DEPTH));
    assign wr_ready = !full;
    assign rd_valid = !empty;
    assign rd_data  = mem[rd_ptr[ADDR_WIDTH-1:0]];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
        end else begin
            if (do_wr) begin
                mem[wr_ptr[ADDR_WIDTH-1:0]] <= wr_data;
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (do_rd)
                rd_ptr <= rd_ptr + 1'b1;
        end
    end

endmodule
