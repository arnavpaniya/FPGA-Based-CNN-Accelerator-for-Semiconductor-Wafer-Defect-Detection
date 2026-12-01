`timescale 1ns/1ps

module tb_axi_stream_input;

    localparam int DATA_WIDTH = 32;

    logic                  clk;
    logic                  rst_n;
    logic                  start;
    logic                  busy;
    logic                  done;
    logic                  error;
    logic [DATA_WIDTH-1:0] s_axis_tdata;
    logic                  s_axis_tvalid;
    logic                  s_axis_tready;
    logic                  s_axis_tlast;
    logic [DATA_WIDTH-1:0] data_out;
    logic                  data_valid;
    logic                  data_ready;
    logic                  frame_last;

    axi_stream_input #(
        .DATA_WIDTH(DATA_WIDTH)
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .start         (start),
        .busy          (busy),
        .done          (done),
        .error         (error),
        .s_axis_tdata  (s_axis_tdata),
        .s_axis_tvalid (s_axis_tvalid),
        .s_axis_tready (s_axis_tready),
        .s_axis_tlast  (s_axis_tlast),
        .data_out      (data_out),
        .data_valid    (data_valid),
        .data_ready    (data_ready),
        .frame_last    (frame_last)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        rst_n         = 1'b0;
        start         = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tvalid = 1'b0;
        s_axis_tlast  = 1'b0;
        data_ready    = 1'b1;

        repeat (5) @(posedge clk);
        rst_n = 1'b1;

        // TODO: Add self-checking AXI4-Stream test vectors and backpressure checks.
        $display("tb_axi_stream_input: skeleton ready");
        $finish;
    end

endmodule
