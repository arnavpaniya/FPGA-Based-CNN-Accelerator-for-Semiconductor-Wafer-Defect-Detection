`timescale 1ns/1ps

module tb_bram_controller;

    localparam int DATA_WIDTH = 8;
    localparam int ADDR_WIDTH = 12;

    logic                         clk;
    logic                         rst_n;
    logic                         layer_start;
    logic                         ping_pong_swap;
    logic                         busy;
    logic                         error;
    logic                         in_wr_en;
    logic [ADDR_WIDTH-1:0]        in_wr_addr;
    logic signed [DATA_WIDTH-1:0] in_wr_data;
    logic                         in_wr_ready;
    logic                         pp_wr_en;
    logic [ADDR_WIDTH-1:0]        pp_wr_addr;
    logic signed [DATA_WIDTH-1:0] pp_wr_data;
    logic                         pp_wr_ready;
    logic                         rd_en;
    logic [ADDR_WIDTH-1:0]        rd_addr;
    logic signed [DATA_WIDTH-1:0] rd_data;
    logic                         rd_valid;
    logic                         fmap_bank_sel;
    logic                         fmap_wr_en;
    logic [ADDR_WIDTH-1:0]        fmap_wr_addr;
    logic signed [DATA_WIDTH-1:0] fmap_wr_data;
    logic                         fmap_rd_en;
    logic [ADDR_WIDTH-1:0]        fmap_rd_addr;
    logic signed [DATA_WIDTH-1:0] fmap_rd_data;
    logic                         fmap_rd_valid;

    bram_controller #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .layer_start    (layer_start),
        .ping_pong_swap (ping_pong_swap),
        .busy           (busy),
        .error          (error),
        .in_wr_en       (in_wr_en),
        .in_wr_addr     (in_wr_addr),
        .in_wr_data     (in_wr_data),
        .in_wr_ready    (in_wr_ready),
        .pp_wr_en       (pp_wr_en),
        .pp_wr_addr     (pp_wr_addr),
        .pp_wr_data     (pp_wr_data),
        .pp_wr_ready    (pp_wr_ready),
        .rd_en          (rd_en),
        .rd_addr        (rd_addr),
        .rd_data        (rd_data),
        .rd_valid       (rd_valid),
        .fmap_bank_sel  (fmap_bank_sel),
        .fmap_wr_en     (fmap_wr_en),
        .fmap_wr_addr   (fmap_wr_addr),
        .fmap_wr_data   (fmap_wr_data),
        .fmap_rd_en     (fmap_rd_en),
        .fmap_rd_addr   (fmap_rd_addr),
        .fmap_rd_data   (fmap_rd_data),
        .fmap_rd_valid  (fmap_rd_valid)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        rst_n          = 1'b0;
        layer_start    = 1'b0;
        ping_pong_swap = 1'b0;
        in_wr_en       = 1'b0;
        in_wr_addr     = '0;
        in_wr_data     = '0;
        pp_wr_en       = 1'b0;
        pp_wr_addr     = '0;
        pp_wr_data     = '0;
        rd_en          = 1'b0;
        rd_addr        = '0;
        fmap_rd_data   = '0;
        fmap_rd_valid  = 1'b0;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // TODO: Add arbitration, ping-pong swap, and collision error tests.
        $display("tb_bram_controller: skeleton ready");
        $finish;
    end

endmodule
