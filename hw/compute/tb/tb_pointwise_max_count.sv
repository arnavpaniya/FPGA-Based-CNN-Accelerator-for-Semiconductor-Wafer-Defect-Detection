`timescale 1ns/1ps

// Exercises the exact largest non-zero channel count of the default 18-bit
// pointwise interface: 2^18-1 = 262143 accepted activations.
module tb_pointwise_max_count;

    localparam integer LANES = 4;
    localparam integer COUNT_WIDTH = 18;
    localparam logic [COUNT_WIDTH-1:0] MAX_CHANNELS = {COUNT_WIDTH{1'b1}};

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic clear = 1'b0;
    logic start_valid = 1'b0;
    logic [COUNT_WIDTH-1:0] input_channels = '0;
    logic activation_valid = 1'b0;
    logic signed [7:0] activation = 8'sd0;
    logic [LANES*8-1:0] weights_lanes = '0;
    logic [LANES-1:0] lane_mask = '0;
    wire activation_ready;
    wire start_ready;
    wire done;
    wire [LANES*32-1:0] lane_results;
    wire [LANES-1:0] lane_valid;

    integer accepted_channels = 0;
    logic [31:0] expected_max_result;
    logic [LANES*32-1:0] captured_max_result;

    pointwise_mac #(
        .LANES(LANES),
        .CHANNEL_COUNT_WIDTH(COUNT_WIDTH)
    ) dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .clear             (clear),
        .start_valid       (start_valid),
        .input_channels    (input_channels),
        .activation_valid  (activation_valid),
        .activation_ready  (activation_ready),
        .activation        (activation),
        .weights_lanes     (weights_lanes),
        .lane_mask         (lane_mask),
        .start_ready       (start_ready),
        .done              (done),
        .lane_results      (lane_results),
        .lane_valid        (lane_valid)
    );

    always #5 clk = ~clk;

    initial begin
        expected_max_result = (64'sd262143 * 64'sd16384);
        captured_max_result = '0;

        // Synchronous reset, including the externally visible ready gating.
        repeat (2) begin
            @(posedge clk);
            #1;
            if (lane_results !== '0 || lane_valid !== '0 || done !== 1'b0)
                $fatal(1, "reset outputs were not zero");
            if (start_ready !== 1'b0 || activation_ready !== 1'b0)
                $fatal(1, "ready was asserted during reset");
        end

        @(negedge clk);
        rst_n = 1'b1;
        input_channels = MAX_CHANNELS;
        lane_mask = {LANES{1'b1}};
        start_valid = 1'b1;
        @(posedge clk);
        if (start_ready !== 1'b1)
            $fatal(1, "maximum-count start was not accepted");
        @(negedge clk);
        start_valid = 1'b0;

        if (activation_ready !== 1'b1)
            $fatal(1, "maximum-count transaction did not enter ACTIVE");
        activation = -8'sd128;
        weights_lanes = {LANES{8'h80}};
        activation_valid = 1'b1;

        // Every loop edge must accept one contribution. Holding valid high
        // checks that the counter does not stop early or wrap at 2^17.
        for (accepted_channels = 0;
             accepted_channels < 262143;
             accepted_channels = accepted_channels + 1) begin
            @(posedge clk);
            if (activation_ready !== 1'b1)
                $fatal(1, "ready dropped early at contribution %0d", accepted_channels);
            if (done !== 1'b0)
                $fatal(1, "done asserted before the maximum count was accepted");
        end

        // The last transfer takes the controller out of ACTIVE. Keep valid
        // asserted temporarily to check that it cannot be counted twice.
        @(negedge clk);
        #1;
        if (activation_ready !== 1'b0)
            $fatal(1, "ready stayed high after exactly 262143 contributions");
        @(posedge clk);
        #1;
        if (activation_ready !== 1'b0)
            $fatal(1, "an extra contribution was accepted while final sum settled");
        if (done !== 1'b1)
            $fatal(1, "maximum-count transaction failed to complete on the next edge");

        // (2^18-1) * 16384 = 2^32 - 16384, so each low-32-bit result is
        // 0xffffc000. Check every lane and the completion mask.
        if (lane_results !== {LANES{expected_max_result}})
            $fatal(1, "maximum-count result got %h expected %h",
                   lane_results, {LANES{expected_max_result}});
        if (lane_valid !== {LANES{1'b1}} || done !== 1'b1)
            $fatal(1, "maximum-count completion valid/done mismatch");
        captured_max_result = lane_results;

        // Start immediately in the DONE cycle. The old result must remain
        // visible until the new one completes.
        @(negedge clk);
        activation_valid = 1'b0;
        input_channels = 18'd1;
        lane_mask = 4'b0101;
        start_valid = 1'b1;
        @(posedge clk);
        if (start_ready !== 1'b1)
            $fatal(1, "restart was not accepted from DONE");
        #1;
        if (lane_results !== captured_max_result)
            $fatal(1, "old result changed before the restarted transaction completed");
        @(negedge clk);
        start_valid = 1'b0;
        lane_mask = '0; // mask was captured at start
        input_channels = '0;
        activation = 8'sd5;
        weights_lanes = {8'sd7, 8'sd6, -8'sd2, 8'sd3};
        activation_valid = 1'b1;
        @(posedge clk);
        if (activation_ready !== 1'b1)
            $fatal(1, "single-channel restart did not accept its activation");
        @(negedge clk);
        activation_valid = 1'b0;
        @(posedge clk);
        #1;
        if (done !== 1'b1 || lane_valid !== 4'b0101)
            $fatal(1, "restarted transaction completion/mask mismatch");
        if (lane_results !== {32'd0, 32'h0000_001e, 32'd0, 32'h0000_000f})
            $fatal(1, "restarted masked results mismatch: %h", lane_results);

        $display("PASS tb_pointwise_max_count (262143 accepted channels, max result=0x%08h)",
                 expected_max_result);
        $finish;
    end

endmodule
