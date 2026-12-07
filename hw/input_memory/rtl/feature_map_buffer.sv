// Module: feature_map_buffer
// Description: Dual-bank on-chip storage for input and intermediate feature maps.
//
//   Bank convention for ping-pong operation:
//     - Writes go to bank `bank_sel`.
//     - Reads come from bank `~bank_sel`.
//   So during a layer, the compute engine reads the source bank and writes the
//   destination bank. A swap (bank_sel toggled by bram_controller/ping_pong_controller)
//   exchanges the two roles for the next layer.
//
//   Read: rd_en with rd_addr. rd_data and rd_valid appear one cycle later
//         (synchronous read). Read-before-write is not an issue because the
//         read and write always target different banks.

module feature_map_buffer #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH      = 4096,
    parameter int ADDR_WIDTH = $clog2(DEPTH)
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Bank Selection (0/1 ping-pong); selects the write bank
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

    (* ram_style = "block" *) logic signed [DATA_WIDTH-1:0] bank0 [DEPTH];
    (* ram_style = "block" *) logic signed [DATA_WIDTH-1:0] bank1 [DEPTH];

    always_ff @(posedge clk) begin
        if (wr_en) begin
            if (bank_sel)
                bank1[wr_addr] <= wr_data;
            else
                bank0[wr_addr] <= wr_data;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_valid <= 1'b0;
            rd_data  <= '0;
        end else begin
            rd_valid <= rd_en;
            if (rd_en) begin
                if (bank_sel)
                    rd_data <= bank0[rd_addr];
                else
                    rd_data <= bank1[rd_addr];
            end
        end
    end

endmodule
