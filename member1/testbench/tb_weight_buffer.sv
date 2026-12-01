`timescale 1ns/1ps

module tb_weight_buffer;

    localparam int DATA_WIDTH = 8;
    localparam int DEPTH      = 4096;
    localparam int ADDR_WIDTH = $clog2(DEPTH);
    localparam int NUM_LANES  = 4;

    logic                         clk;
    logic                         rst_n;
    logic                         wr_en;
    logic [ADDR_WIDTH-1:0]        wr_addr;
    logic signed [DATA_WIDTH-1:0] wr_data;
    logic                         rd_en;
    logic [ADDR_WIDTH-1:0]        rd_addr;
    logic signed [DATA_WIDTH-1:0] rd_data [NUM_LANES];
    logic                         rd_valid;

    weight_buffer #(
        .DATA_WIDTH (DATA_WIDTH),
        .DEPTH      (DEPTH),
        .ADDR_WIDTH (ADDR_WIDTH),
        .NUM_LANES  (NUM_LANES)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .wr_en    (wr_en),
        .wr_addr  (wr_addr),
        .wr_data  (wr_data),
        .rd_en    (rd_en),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .rd_valid (rd_valid)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        rst_n   = 1'b0;
        wr_en   = 1'b0;
        wr_addr = '0;
        wr_data = '0;
        rd_en   = 1'b0;
        rd_addr = '0;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // TODO: Add self-checking write/read-back tests across all MAC lanes.
        $display("tb_weight_buffer: skeleton ready");
        $finish;
    end

endmodule
