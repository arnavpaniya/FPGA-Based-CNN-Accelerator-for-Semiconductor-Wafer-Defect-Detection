`timescale 1ns/1ps

module tb_image_formatter;

    localparam int IN_WIDTH    = 32;
    localparam int PIXEL_WIDTH = 8;
    localparam int IMG_WIDTH   = 48;
    localparam int IMG_HEIGHT  = 48;
    localparam int IN_CHANNELS = 1;

    logic                          clk;
    logic                          rst_n;
    logic                          start;
    logic                          busy;
    logic                          done;
    logic                          error;
    logic [IN_WIDTH-1:0]           data_in;
    logic                          data_valid;
    logic                          data_ready;
    logic                          frame_last;
    logic signed [PIXEL_WIDTH-1:0] pixel_out;
    logic                          pixel_valid;
    logic                          pixel_ready;
    logic                          pixel_last;

    image_formatter #(
        .IN_WIDTH    (IN_WIDTH),
        .PIXEL_WIDTH (PIXEL_WIDTH),
        .IMG_WIDTH   (IMG_WIDTH),
        .IMG_HEIGHT  (IMG_HEIGHT),
        .IN_CHANNELS (IN_CHANNELS)
    ) dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .start       (start),
        .busy        (busy),
        .done        (done),
        .error       (error),
        .data_in     (data_in),
        .data_valid  (data_valid),
        .data_ready  (data_ready),
        .frame_last  (frame_last),
        .pixel_out   (pixel_out),
        .pixel_valid (pixel_valid),
        .pixel_ready (pixel_ready),
        .pixel_last  (pixel_last)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        rst_n       = 1'b0;
        start       = 1'b0;
        data_in     = '0;
        data_valid  = 1'b0;
        frame_last  = 1'b0;
        pixel_ready = 1'b1;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // TODO: Add self-checking tensor unpacking and pixel order test vectors.
        $display("tb_image_formatter: skeleton ready");
        $finish;
    end

endmodule
