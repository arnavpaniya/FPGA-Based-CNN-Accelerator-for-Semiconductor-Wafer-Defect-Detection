`timescale 1ns/1ps

module tb_line_buffer;

    localparam int DATA_WIDTH  = 8;
    localparam int MAX_WIDTH   = 48;
    localparam int KERNEL_SIZE = 3;

    logic                                clk;
    logic                                rst_n;
    logic [$clog2(MAX_WIDTH+1)-1:0]      img_width;
    logic                                clear;
    logic signed [DATA_WIDTH-1:0]        data_in;
    logic                                data_valid;
    logic                                data_ready;
    logic signed [DATA_WIDTH-1:0]        row_out [KERNEL_SIZE];
    logic                                row_valid;
    logic                                row_ready;

    line_buffer #(
        .DATA_WIDTH  (DATA_WIDTH),
        .MAX_WIDTH   (MAX_WIDTH),
        .KERNEL_SIZE (KERNEL_SIZE)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .img_width  (img_width),
        .clear      (clear),
        .data_in    (data_in),
        .data_valid (data_valid),
        .data_ready (data_ready),
        .row_out    (row_out),
        .row_valid  (row_valid),
        .row_ready  (row_ready)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        rst_n      = 1'b0;
        img_width  = MAX_WIDTH;
        clear      = 1'b0;
        data_in    = '0;
        data_valid = 1'b0;
        row_ready  = 1'b1;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // TODO: Add self-checking multi-row buffering and wrap-around tests.
        $display("tb_line_buffer: skeleton ready");
        $finish;
    end

endmodule
