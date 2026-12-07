`timescale 1ns/1ps

// Contract-level Member 1 line-buffer model. It accepts raster-order signed
// pixels and, one clock later, presents the documented packed vertical taps:
// tap 2/top in [23:16], tap 1/middle in [15:8], tap 0/current in [7:0]. The
// output obeys ready/valid hold behavior. No Member 1 RTL is included here.
module line_buffer_contract_model #(
    parameter integer IMG_WIDTH = 5,
    parameter integer IMG_HEIGHT = 5
) (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    clear,
    input  logic signed [7:0]       pixel_in,
    input  logic                    pixel_valid,
    output wire                     pixel_ready,
    output logic [23:0]             row_out,
    output logic                    row_valid,
    input  logic                    row_ready
);

    logic signed [7:0] pixel_store [0:IMG_WIDTH*IMG_HEIGHT-1];
    integer row_index;
    integer column_index;

    assign pixel_ready = rst_n && !clear && (!row_valid || row_ready);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            row_index    <= 0;
            column_index <= 0;
            row_out      <= 24'd0;
            row_valid    <= 1'b0;
        end else if (clear) begin
            row_index    <= 0;
            column_index <= 0;
            row_out      <= 24'd0;
            row_valid    <= 1'b0;
        end else begin
            if (row_valid && row_ready)
                row_valid <= 1'b0;

            if (pixel_valid && pixel_ready) begin
                pixel_store[row_index*IMG_WIDTH + column_index] <= pixel_in;
                if (row_index >= 2) begin
                    row_out <= {
                        pixel_store[(row_index-2)*IMG_WIDTH + column_index],
                        pixel_store[(row_index-1)*IMG_WIDTH + column_index],
                        pixel_in
                    };
                    row_valid <= 1'b1;
                end

                if (column_index == IMG_WIDTH-1) begin
                    column_index <= 0;
                    row_index <= row_index + 1;
                end else begin
                    column_index <= column_index + 1;
                end
            end
        end
    end

endmodule

module tb_member2_integration;

    localparam integer IMG_WIDTH = 5;
    localparam integer IMG_HEIGHT = 5;
    localparam integer LANES = 2;
    localparam logic [71:0] DEPTHWISE_WEIGHTS = {
        8'sd9, -8'sd8, 8'sd7, -8'sd6, 8'sd5,
        -8'sd4, 8'sd3, -8'sd2, 8'sd1
    };

    logic clk = 1'b0;
    logic rst_n = 1'b0;

    // Contract-model pixel stream -> actual window_generator -> actual
    // depthwise_mac. window_valid/start_valid and ready are directly wired.
    logic clear_spatial = 1'b0;
    logic signed [7:0] pixel_in = 8'sd0;
    logic pixel_valid = 1'b0;
    wire pixel_ready;
    wire [23:0] row_out;
    wire row_valid;
    wire row_ready;
    logic [2:0] img_width = IMG_WIDTH;
    wire [71:0] window_out;
    wire window_valid;
    wire depth_start_ready;
    wire depth_done;
    wire signed [31:0] depth_result;
    integer frame_tag = 0;

    line_buffer_contract_model #(
        .IMG_WIDTH(IMG_WIDTH),
        .IMG_HEIGHT(IMG_HEIGHT)
    ) member1_line_buffer_contract (
        .clk         (clk),
        .rst_n       (rst_n),
        .clear       (clear_spatial),
        .pixel_in    (pixel_in),
        .pixel_valid (pixel_valid),
        .pixel_ready (pixel_ready),
        .row_out     (row_out),
        .row_valid   (row_valid),
        .row_ready   (row_ready)
    );

    window_generator #(
        .DATA_WIDTH(8),
        .MAX_WIDTH(IMG_WIDTH)
    ) actual_window_generator (
        .clk          (clk),
        .rst_n        (rst_n),
        .clear        (clear_spatial),
        .img_width    (img_width),
        .row_out      (row_out),
        .row_valid    (row_valid),
        .row_ready    (row_ready),
        .window_out   (window_out),
        .window_valid (window_valid),
        .window_ready (depth_start_ready)
    );

    depthwise_mac actual_depthwise_mac (
        .clk         (clk),
        .rst_n       (rst_n),
        .clear       (clear_spatial),
        .start_valid (window_valid),
        .window      (window_out),
        .weights     (DEPTHWISE_WEIGHTS),
        .start_ready (depth_start_ready),
        .done        (depth_done),
        .result      (depth_result)
    );

    // Actual pointwise wrapper (which instantiates the actual mac_array),
    // driven by a ready/valid source and observed by a sample-on-done sink.
    logic clear_pointwise = 1'b0;
    logic point_start_valid = 1'b0;
    logic [17:0] point_input_channels = '0;
    logic point_activation_valid = 1'b0;
    logic signed [7:0] point_activation = 8'sd0;
    logic [LANES*8-1:0] point_weights = '0;
    logic [LANES-1:0] point_mask = '0;
    wire point_activation_ready;
    wire point_start_ready;
    wire point_done;
    wire [LANES*32-1:0] point_results;
    wire [LANES-1:0] point_lane_valid;

    pointwise_mac #(
        .LANES(LANES),
        .CHANNEL_COUNT_WIDTH(18)
    ) actual_pointwise_mac (
        .clk               (clk),
        .rst_n             (rst_n),
        .clear             (clear_pointwise),
        .start_valid       (point_start_valid),
        .input_channels    (point_input_channels),
        .activation_valid  (point_activation_valid),
        .activation_ready  (point_activation_ready),
        .activation        (point_activation),
        .weights_lanes     (point_weights),
        .lane_mask         (point_mask),
        .start_ready       (point_start_ready),
        .done              (point_done),
        .lane_results      (point_results),
        .lane_valid        (point_lane_valid)
    );

    always #5 clk = ~clk;

    function automatic logic signed [7:0] image_pixel(
        input integer y,
        input integer x,
        input integer tag
    );
        integer signed value;
        begin
            value = tag + (y * 13) + (x * 7) - 20;
            image_pixel = value[7:0];
        end
    endfunction

    function automatic integer signed depthwise_weight(input integer tap);
        begin
            case (tap)
                0: depthwise_weight = 1;
                1: depthwise_weight = -2;
                2: depthwise_weight = 3;
                3: depthwise_weight = -4;
                4: depthwise_weight = 5;
                5: depthwise_weight = -6;
                6: depthwise_weight = 7;
                7: depthwise_weight = -8;
                default: depthwise_weight = 9;
            endcase
        end
    endfunction

    // Expected packed window is built from image coordinates, independently
    // of the DUT's horizontal-history implementation.
    function automatic logic [71:0] expected_window(
        input integer top_y,
        input integer left_x,
        input integer tag
    );
        integer ky;
        integer kx;
        begin
            expected_window = 72'd0;
            for (ky = 0; ky < 3; ky = ky + 1)
                for (kx = 0; kx < 3; kx = kx + 1)
                    expected_window[(ky*3+kx)*8 +: 8] =
                        image_pixel(top_y+ky, left_x+kx, tag);
        end
    endfunction

    function automatic logic signed [31:0] expected_depthwise_sum(
        input integer top_y,
        input integer left_x,
        input integer tag
    );
        integer ky;
        integer kx;
        integer signed activation_integer;
        integer signed weight_integer;
        longint signed sum;
        begin
            sum = 64'sd0;
            for (ky = 0; ky < 3; ky = ky + 1) begin
                for (kx = 0; kx < 3; kx = kx + 1) begin
                    activation_integer = $signed(image_pixel(top_y+ky, left_x+kx, tag));
                    weight_integer = depthwise_weight(ky*3+kx);
                    sum = sum + (activation_integer * weight_integer);
                end
            end
            expected_depthwise_sum = sum[31:0];
        end
    endfunction

    integer spatial_cycle = 0;
    integer spatial_next_window = 0;
    integer spatial_completed = 0;
    integer spatial_aborted = 0;
    integer spatial_due_cycle = 0;
    integer spatial_start_cycle = 0;
    integer last_depthwise_latency = 0;
    integer tap_stall_cycles = 0;
    integer window_stall_cycles = 0;
    integer simultaneous_consume_refill = 0;
    logic spatial_pending = 1'b0;
    logic expected_depth_done = 1'b0;
    logic signed [31:0] pending_depth_result = 32'sd0;
    logic signed [31:0] expected_depth_result = 32'sd0;
    logic previous_tap_stall = 1'b0;
    logic [23:0] held_taps = 24'd0;
    logic previous_window_stall = 1'b0;
    logic [71:0] held_window = 72'd0;

    // Check every accepted window against the image-coordinate model and every
    // depthwise completion against an independently computed wide sum.
    always @(posedge clk) begin : spatial_scoreboard
        integer win_y;
        integer win_x;
        logic [71:0] expected_packed_window;

        spatial_cycle = spatial_cycle + 1;

        if (!rst_n || clear_spatial) begin
            if (spatial_pending)
                spatial_aborted = spatial_aborted + 1;
            spatial_pending = 1'b0;
            spatial_next_window = 0;
            expected_depth_done = 1'b0;
            expected_depth_result = 32'sd0;
            previous_tap_stall = 1'b0;
            previous_window_stall = 1'b0;
        end else begin
            expected_depth_done = 1'b0;

            if (previous_tap_stall &&
                ((row_valid !== 1'b1) || (row_out !== held_taps)))
                $fatal(1, "contract line-buffer taps changed while stalled");
            if (previous_window_stall &&
                ((window_valid !== 1'b1) || (window_out !== held_window)))
                $fatal(1, "window output changed while depthwise MAC was busy");

            previous_tap_stall = row_valid && !row_ready;
            if (previous_tap_stall) begin
                tap_stall_cycles = tap_stall_cycles + 1;
                held_taps = row_out;
            end

            previous_window_stall = window_valid && !depth_start_ready;
            if (previous_window_stall) begin
                window_stall_cycles = window_stall_cycles + 1;
                held_window = window_out;
            end

            if (row_valid && row_ready && window_valid && depth_start_ready)
                simultaneous_consume_refill = simultaneous_consume_refill + 1;

            if (spatial_pending && (spatial_cycle == spatial_due_cycle)) begin
                last_depthwise_latency = spatial_cycle - spatial_start_cycle;
                if (last_depthwise_latency != 10)
                    $fatal(1, "measured depthwise latency was %0d edges, expected 10",
                           last_depthwise_latency);
                spatial_pending = 1'b0;
                expected_depth_done = 1'b1;
                expected_depth_result = pending_depth_result;
                spatial_completed = spatial_completed + 1;
            end

            if (window_valid && depth_start_ready) begin
                if (spatial_pending)
                    $fatal(1, "depthwise MAC accepted overlapping windows");
                if (spatial_next_window >= (IMG_HEIGHT-2)*(IMG_WIDTH-2))
                    $fatal(1, "window generator emitted too many windows");

                win_y = spatial_next_window / (IMG_WIDTH-2);
                win_x = spatial_next_window % (IMG_WIDTH-2);
                expected_packed_window = expected_window(win_y, win_x, frame_tag);
                if (window_out !== expected_packed_window)
                    $fatal(1, "window %0d packed mismatch got=%h expected=%h",
                           spatial_next_window, window_out, expected_packed_window);

                pending_depth_result = expected_depthwise_sum(win_y, win_x, frame_tag);
                spatial_start_cycle = spatial_cycle;
                spatial_due_cycle = spatial_cycle + 10;
                spatial_pending = 1'b1;
                spatial_next_window = spatial_next_window + 1;
            end
        end

        #1;
        if (depth_done !== expected_depth_done)
            $fatal(1, "depthwise completion early/late/missing at cycle %0d", spatial_cycle);
        if (depth_result !== expected_depth_result)
            $fatal(1, "depthwise result mismatch at cycle %0d got=%0d expected=%0d",
                   spatial_cycle, depth_result, expected_depth_result);
    end

    task automatic send_one_pixel(input integer y, input integer x, input integer tag);
        integer timeout;
        logic accepted;
        begin
            @(negedge clk);
            pixel_in = image_pixel(y, x, tag);
            pixel_valid = 1'b1;
            accepted = 1'b0;
            timeout = 0;
            while (!accepted) begin
                @(posedge clk);
                if (pixel_ready === 1'b1)
                    accepted = 1'b1;
                else begin
                    timeout = timeout + 1;
                    if (timeout > 1000)
                        $fatal(1, "pixel source timed out under line-buffer backpressure");
                end
            end
            @(negedge clk);
            pixel_valid = 1'b0;
        end
    endtask

    task automatic send_prefix_until_window_stalls(input integer tag);
        integer y;
        integer x;
        integer timeout;
        begin
            frame_tag = tag;
            // Three image rows create the first vertical taps; four columns
            // create a second window that must wait while depthwise is busy.
            for (y = 0; y < 3; y = y + 1)
                for (x = 0; x < ((y < 2) ? IMG_WIDTH : 4); x = x + 1)
                    send_one_pixel(y, x, tag);

            timeout = 0;
            while (!(window_valid && !depth_start_ready)) begin
                @(negedge clk);
                timeout = timeout + 1;
                if (timeout > 100) begin
                    $display("DEBUG reset-prefix: lb_row=%0d lb_col=%0d tap_valid=%b tap_ready=%b win_col=%0d win_valid=%b dw_ready=%b dw_done=%b pending=%b accepted_windows=%0d",
                             member1_line_buffer_contract.row_index,
                             member1_line_buffer_contract.column_index,
                             row_valid, row_ready, actual_window_generator.column_index,
                             window_valid, depth_start_ready, depth_done,
                             spatial_pending, spatial_next_window);
                    $fatal(1, "integration did not reach a stalled depthwise window");
                end
            end
        end
    endtask

    task automatic send_complete_frame(input integer tag);
        integer y;
        integer x;
        begin
            frame_tag = tag;
            for (y = 0; y < IMG_HEIGHT; y = y + 1)
                for (x = 0; x < IMG_WIDTH; x = x + 1)
                    send_one_pixel(y, x, tag);
        end
    endtask

    task automatic wait_for_spatial_frame(input integer completion_target);
        integer timeout;
        begin
            timeout = 0;
            while ((spatial_completed < completion_target) || spatial_pending ||
                   row_valid || window_valid) begin
                @(negedge clk);
                timeout = timeout + 1;
                if (timeout > 3000)
                    $fatal(1, "timed out draining integrated spatial frame");
            end
            if (spatial_next_window != (IMG_HEIGHT-2)*(IMG_WIDTH-2))
                $fatal(1, "wrong number of accepted spatial windows: %0d", spatial_next_window);
            repeat (2) begin
                @(negedge clk);
                if (depth_done !== 1'b0)
                    $fatal(1, "depthwise done was not a one-cycle pulse");
            end
        end
    endtask

    // Pointwise reference state is maintained from accepted input handshakes,
    // independent of the DUT output. The sink samples raw sums only on done,
    // then applies an illustrative ReLU as a downstream capture check.
    longint signed point_reference [0:LANES-1];
    logic [LANES-1:0] point_reference_mask = '0;
    integer point_target = 0;
    integer point_accepted = 0;
    integer point_completions = 0;
    integer signed point_activation_integer;
    integer signed point_weight_integer;
    integer signed point_product_integer;
    logic [LANES*32-1:0] sink_raw_results = '0;
    logic [LANES*32-1:0] sink_relu_results = '0;
    logic [LANES-1:0] sink_valid = '0;

    function automatic logic [LANES*8-1:0] pack_point_weights(
        input logic signed [7:0] lane0_weight,
        input logic signed [7:0] lane1_weight
    );
        begin
            pack_point_weights = {lane1_weight, lane0_weight};
        end
    endfunction

    task automatic begin_pointwise(
        input integer channel_count,
        input logic [LANES-1:0] active_mask,
        input logic immediate_from_done
    );
        integer lane;
        integer timeout;
        logic [LANES*32-1:0] previous_result;
        begin
            if (immediate_from_done) begin
                if (point_done !== 1'b1 || point_start_ready !== 1'b1)
                    $fatal(1, "pointwise immediate restart was not offered in DONE");
            end else begin
                @(negedge clk);
                timeout = 0;
                while (point_start_ready !== 1'b1) begin
                    @(negedge clk);
                    timeout = timeout + 1;
                    if (timeout > 100)
                        $fatal(1, "timed out waiting for pointwise start_ready");
                end
            end

            previous_result = point_results;
            point_input_channels = channel_count;
            point_mask = active_mask;
            point_start_valid = 1'b1;
            @(posedge clk);
            if (point_start_ready !== 1'b1)
                $fatal(1, "pointwise start was not accepted");
            #1;
            if (point_results !== previous_result)
                $fatal(1, "pointwise result changed at a new start before completion");
            @(negedge clk);
            point_start_valid = 1'b0;

            point_target = channel_count;
            point_accepted = 0;
            point_reference_mask = active_mask;
            for (lane = 0; lane < LANES; lane = lane + 1)
                point_reference[lane] = 64'sd0;
        end
    endtask

    task automatic send_pointwise_channel(
        input logic signed [7:0] activation_value,
        input logic [LANES*8-1:0] channel_weights,
        input integer valid_gap_cycles
    );
        integer gap_index;
        integer timeout;
        integer lane;
        logic accepted;
        begin
            if (point_accepted >= point_target)
                $fatal(1, "testbench attempted more pointwise inputs than the declared count");

            @(negedge clk);
            point_activation_valid = 1'b0;
            for (gap_index = 0; gap_index < valid_gap_cycles; gap_index = gap_index + 1)
                @(negedge clk);

            point_activation = activation_value;
            point_weights = channel_weights;
            point_activation_valid = 1'b1;
            timeout = 0;
            accepted = 1'b0;
            while (!accepted) begin
                @(posedge clk);
                if (point_activation_ready === 1'b1)
                    accepted = 1'b1;
                else begin
                    timeout = timeout + 1;
                    if (timeout > 100)
                        $fatal(1, "pointwise activation handshake timed out");
                end
            end

            point_activation_integer = $signed(activation_value);
            for (lane = 0; lane < LANES; lane = lane + 1) begin
                if (point_reference_mask[lane]) begin
                    point_weight_integer = $signed(channel_weights[lane*8 +: 8]);
                    point_product_integer = point_activation_integer * point_weight_integer;
                    point_reference[lane] = point_reference[lane] + point_product_integer;
                end
            end
            point_accepted = point_accepted + 1;

            @(negedge clk);
            if ((point_accepted == point_target) && (point_activation_ready !== 1'b0))
                $fatal(1, "pointwise accepted more than the requested channel count");
            point_activation_valid = 1'b0;
        end
    endtask

    task automatic wait_and_capture_pointwise;
        integer timeout;
        integer lane;
        logic signed [31:0] expected_lane;
        logic signed [31:0] relu_lane;
        begin
            timeout = 0;
            while (point_done !== 1'b1) begin
                @(negedge clk);
                timeout = timeout + 1;
                if (timeout > 100)
                    $fatal(1, "pointwise wrapper did not complete");
            end
            if (point_accepted != point_target)
                $fatal(1, "pointwise completed after %0d/%0d contributions",
                       point_accepted, point_target);
            if (point_lane_valid !== point_reference_mask)
                $fatal(1, "pointwise lane_valid mask mismatch");

            sink_raw_results = point_results;
            sink_valid = point_lane_valid;
            for (lane = 0; lane < LANES; lane = lane + 1) begin
                expected_lane = point_reference[lane][31:0];
                if (point_results[lane*32 +: 32] !== expected_lane)
                    $fatal(1, "pointwise lane %0d got=%h expected=%h",
                           lane, point_results[lane*32 +: 32], expected_lane);
                if (point_reference_mask[lane] && ($signed(expected_lane) > 0))
                    relu_lane = expected_lane;
                else
                    relu_lane = 32'sd0;
                sink_relu_results[lane*32 +: 32] = relu_lane;
            end
            point_completions = point_completions + 1;
        end
    endtask

    integer init_lane;
    integer spatial_before;
    integer wait_count;
    initial begin
        point_start_valid = 1'b0;
        point_input_channels = '0;
        point_activation_valid = 1'b0;
        point_activation = 8'sd0;
        point_weights = '0;
        point_mask = '0;
        for (init_lane = 0; init_lane < LANES; init_lane = init_lane + 1)
            point_reference[init_lane] = 64'sd0;

        repeat (2) begin
            @(posedge clk);
            #1;
            if (row_valid !== 1'b0 || window_valid !== 1'b0 || depth_done !== 1'b0 ||
                point_done !== 1'b0 || point_results !== '0)
                $fatal(1, "initial reset did not clear integrated datapath outputs");
        end
        @(negedge clk);
        rst_n = 1'b1;

        // Abort an in-flight depthwise operation while its next window is
        // stalled. Reset must clear the line-buffer contract model, window
        // buffer, and MAC controller together without a delayed done pulse.
        send_prefix_until_window_stalls(1);
        if (!spatial_pending || window_valid !== 1'b1 || depth_start_ready !== 1'b0)
            $fatal(1, "reset scenario did not reach the expected in-flight stall");
        @(negedge clk);
        rst_n = 1'b0;
        #1;
        if (pixel_ready !== 1'b0 || row_ready !== 1'b0 || depth_start_ready !== 1'b0)
            $fatal(1, "reset did not gate spatial ready signals");
        if (window_valid !== 1'b1)
            $fatal(1, "synchronous reset changed pending window before a rising edge");
        @(posedge clk);
        #1;
        if (row_valid !== 1'b0 || window_valid !== 1'b0 || depth_done !== 1'b0 ||
            depth_result !== 32'sd0)
            $fatal(1, "reset failed to abort and clear the spatial path");
        @(negedge clk);
        rst_n = 1'b1;
        repeat (12) begin
            @(negedge clk);
            if (depth_done !== 1'b0)
                $fatal(1, "reset-aborted depthwise operation produced delayed done");
        end
        if (spatial_aborted != 1)
            $fatal(1, "expected one reset-aborted depthwise operation, observed %0d", spatial_aborted);

        spatial_before = spatial_completed;
        send_complete_frame(2);
        wait_for_spatial_frame(spatial_before + 9);
        if (tap_stall_cycles == 0 || window_stall_cycles == 0)
            $fatal(1, "integration did not exercise both line-buffer and window backpressure");
        if (simultaneous_consume_refill == 0)
            $fatal(1, "integration did not exercise simultaneous consume/refill");

        // A synchronous frame clear resets horizontal and vertical state. A
        // new frame with different pixels must produce a fresh set of windows.
        @(negedge clk);
        clear_spatial = 1'b1;
        #1;
        if (pixel_ready !== 1'b0 || row_ready !== 1'b0 || depth_start_ready !== 1'b0)
            $fatal(1, "frame clear did not gate spatial ready signals");
        @(posedge clk);
        #1;
        if (row_valid !== 1'b0 || window_valid !== 1'b0 || depth_done !== 1'b0 ||
            depth_result !== 32'sd0)
            $fatal(1, "frame clear did not clear integrated spatial state");
        @(negedge clk);
        clear_spatial = 1'b0;
        spatial_before = spatial_completed;
        send_complete_frame(7);
        wait_for_spatial_frame(spatial_before + 9);
        if (spatial_completed != 18)
            $fatal(1, "expected 18 completed depthwise windows across two frames");

        // Pointwise flow: bubbles between channel activations, two active
        // lanes, result capture, immediate restart with a different mask, and
        // a sink that samples the one-cycle completion then applies ReLU.
        begin_pointwise(3, 2'b11, 1'b0);
        send_pointwise_channel(8'sd5, pack_point_weights(8'sd2, -8'sd3), 0);
        send_pointwise_channel(-8'sd4, pack_point_weights(8'sd7, 8'sd5), 2);
        send_pointwise_channel(8'sd7, pack_point_weights(-8'sd2, 8'sd4), 1);
        wait_and_capture_pointwise();

        begin_pointwise(2, 2'b01, 1'b1);
        // The wrapper must retain the start-time count and lane mask even as
        // the upstream source changes those controls after acceptance.
        point_input_channels = 18'd99;
        point_mask = '0;
        send_pointwise_channel(-8'sd8, pack_point_weights(8'sd3, 8'sd9), 1);
        send_pointwise_channel(8'sd6, pack_point_weights(-8'sd2, -8'sd5), 0);
        wait_and_capture_pointwise();
        if (point_lane_valid !== 2'b01 || sink_valid !== 2'b01)
            $fatal(1, "pointwise immediate restart did not preserve the captured mask");

        // Clear aborts one partial pointwise transaction; no completion may
        // leak out afterward.
        begin_pointwise(3, 2'b11, 1'b0);
        send_pointwise_channel(8'sd11, pack_point_weights(8'sd1, 8'sd2), 0);
        @(negedge clk);
        clear_pointwise = 1'b1;
        #1;
        if (point_start_ready !== 1'b0 || point_activation_ready !== 1'b0)
            $fatal(1, "pointwise clear did not gate ready signals");
        @(posedge clk);
        #1;
        if (point_done !== 1'b0 || point_results !== '0 || point_lane_valid !== '0)
            $fatal(1, "pointwise clear did not abort and clear outputs");
        @(negedge clk);
        clear_pointwise = 1'b0;
        repeat (12) begin
            @(negedge clk);
            if (point_done !== 1'b0)
                $fatal(1, "clear-aborted pointwise transaction produced delayed done");
        end

        // Reset aborts a second partial transaction, then a fresh operation
        // confirms recovery. The spatial side is idle and resets with it.
        begin_pointwise(2, 2'b11, 1'b0);
        send_pointwise_channel(-8'sd9, pack_point_weights(8'sd2, -8'sd4), 0);
        @(negedge clk);
        rst_n = 1'b0;
        #1;
        if (point_start_ready !== 1'b0 || point_activation_ready !== 1'b0)
            $fatal(1, "reset did not gate pointwise ready signals");
        @(posedge clk);
        #1;
        if (point_done !== 1'b0 || point_results !== '0 || point_lane_valid !== '0)
            $fatal(1, "reset did not abort and clear the pointwise path");
        @(negedge clk);
        rst_n = 1'b1;
        repeat (12) begin
            @(negedge clk);
            if (point_done !== 1'b0)
                $fatal(1, "reset-aborted pointwise transaction produced delayed done");
        end

        begin_pointwise(1, 2'b10, 1'b0);
        send_pointwise_channel(-8'sd128, pack_point_weights(8'sd127, -8'sd3), 0);
        wait_and_capture_pointwise();
        if (point_completions != 3)
            $fatal(1, "expected three successful pointwise results, observed %0d", point_completions);

        $display("PASS tb_member2_integration: spatial windows=%0d depthwise_latency_edges=%0d reset_aborts=%0d tap_stalls=%0d window_stalls=%0d simultaneous_refills=%0d pointwise_completions=%0d",
                 spatial_completed, last_depthwise_latency, spatial_aborted, tap_stall_cycles,
                 window_stall_cycles, simultaneous_consume_refill, point_completions);
        $finish;
    end

endmodule
