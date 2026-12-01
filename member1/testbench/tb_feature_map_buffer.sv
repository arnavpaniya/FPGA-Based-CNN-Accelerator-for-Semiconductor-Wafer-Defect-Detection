`timescale 1ns/1ps

module tb_feature_map_buffer;

    localparam int DATA_WIDTH = 8;
    localparam int DEPTH      = 4096;
    localparam int ADDR_WIDTH = $clog2(DEPTH);

    logic                         clk;
    logic                         rst_n;
    logic                         bank_sel;
    logic                         wr_en;
    logic [ADDR_WIDTH-1:0]        wr_addr;
    logic signed [DATA_WIDTH-1:0] wr_data;
    logic                         rd_en;
    logic [ADDR_WIDTH-1:0]        rd_addr;
    logic signed [DATA_WIDTH-1:0] rd_data;
    logic                         rd_valid;

    feature_map_buffer #(
        .DATA_WIDTH (DATA_WIDTH),
        .DEPTH      (DEPTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .bank_sel (bank_sel),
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
        rst_n    = 1'b0;
        bank_sel = 1'b0;
        wr_en    = 1'b0;
        wr_addr  = '0;
        wr_data  = '0;
        rd_en    = 1'b0;
        rd_addr  = '0;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // TODO: Add self-checking dual-bank ping-pong read/write tests.
        $display("tb_feature_map_buffer: skeleton ready");
        $finish;
    end

endmodule
