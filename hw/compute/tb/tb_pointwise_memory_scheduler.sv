`timescale 1ns/1ps

// Contract-level Member 4 scheduler model around actual Member 1 registered
// memories and the actual Member 2 pointwise/mac-array datapath.
//
// The candidate pointwise layout exercised here is [input_channel][output_lane]
// within one four-output-channel tile. It is a verification proposal only;
// the project has not frozen an authoritative tensor layout.
module tb_pointwise_memory_scheduler;
    localparam integer LANES = 4;
    localparam integer INPUT_CHANNELS = 5;
    localparam integer FEATURE_DEPTH = 64;
    localparam integer FEATURE_ADDR_WIDTH = 6;
    localparam integer WEIGHT_DEPTH = 256;
    localparam integer WEIGHT_ADDR_WIDTH = 8;
    localparam integer FEATURE_BASE = 0;
    localparam integer TILE0_WEIGHT_BASE = 32;
    localparam integer TILE1_WEIGHT_BASE = 96;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic rst_n = 1'b0;
    logic clear = 1'b0;

    logic feature_bank_sel = 1'b1;
    logic feature_wr_en = 1'b0;
    logic [FEATURE_ADDR_WIDTH-1:0] feature_wr_addr = '0;
    logic signed [7:0] feature_wr_data = '0;
    logic feature_rd_en;
    logic [FEATURE_ADDR_WIDTH-1:0] feature_rd_addr;
    wire signed [7:0] feature_rd_data;
    wire feature_rd_valid;

    logic weight_wr_en = 1'b0;
    logic [WEIGHT_ADDR_WIDTH-1:0] weight_wr_addr = '0;
    logic signed [7:0] weight_wr_data = '0;
    logic weight_rd_en;
    logic [WEIGHT_ADDR_WIDTH-1:0] weight_rd_addr;
    wire [LANES*8-1:0] weight_rd_data;
    wire weight_rd_valid;

    logic request_valid = 1'b0;
    wire request_ready;
    logic [FEATURE_ADDR_WIDTH-1:0] request_feature_addr = '0;
    logic [WEIGHT_ADDR_WIDTH-1:0] request_weight_addr = '0;
    wire request_fire = request_valid && request_ready;

    logic response_pending = 1'b0;
    logic pair_valid_q = 1'b0;
    logic signed [7:0] pair_activation_q = '0;
    logic [LANES*8-1:0] pair_weights_q = '0;

    logic pointwise_start_valid = 1'b0;
    logic [17:0] pointwise_input_channels = INPUT_CHANNELS;
    logic pointwise_activation_valid;
    wire pointwise_activation_ready;
    logic signed [7:0] pointwise_activation;
    logic [LANES*8-1:0] pointwise_weights;
    logic [LANES-1:0] pointwise_lane_mask = '0;
    wire pointwise_start_ready;
    wire pointwise_done;
    wire [LANES*32-1:0] pointwise_lane_results;
    wire [LANES-1:0] pointwise_lane_valid;

    logic signed [7:0] feature_model [0:FEATURE_DEPTH-1];
    logic signed [7:0] weight_model [0:WEIGHT_DEPTH-1];
    logic signed [7:0] expected_activation_q [0:63];
    logic [LANES*8-1:0] expected_weights_q [0:63];
    longint signed expected_sum [0:1][0:LANES-1];

    integer queue_head = 0;
    integer queue_tail = 0;
    integer clock_count = 0;
    integer last_request_cycle = -1;
    integer request_count = 0;
    integer response_count = 0;
    integer accepted_contribution_count = 0;
    integer clear_aborted_count = 0;
    integer reset_aborted_count = 0;
    integer consecutive_request_count = 0;
    integer maximum_consecutive_requests = 0;
    integer last_cycle_had_request = 0;
    integer done_count = 0;
    integer active_tile = -1;
    integer i;
    integer channel;
    integer lane;
    integer tile;
    integer timeout_count;
    integer accepted;
    integer write_address;
    integer signed reference_activation;
    integer signed reference_weight;
    integer signed signed_result;
    logic [LANES*32-1:0] retained_results;

    wire paired_memory_response = feature_rd_valid && weight_rd_valid;
    wire any_memory_response = feature_rd_valid || weight_rd_valid;
    wire pair_will_be_consumed = pair_valid_q && pointwise_activation_ready;
    wire response_will_be_captured = response_pending && paired_memory_response;
    wire pair_slot_available = !pair_valid_q || pair_will_be_consumed;
    wire request_slot_available = !response_pending || response_will_be_captured;

    // A request is accepted only when the single outstanding read slot and
    // the one-entry response holding register can both accept it. Requests to
    // both actual memories are asserted together and carry the same channel.
    assign request_ready = rst_n && !clear &&
                           request_slot_available && pair_slot_available;
    assign feature_rd_en = request_fire;
    assign feature_rd_addr = request_feature_addr;
    assign weight_rd_en = request_fire;
    assign weight_rd_addr = request_weight_addr;

    assign pointwise_activation_valid = pair_valid_q;
    assign pointwise_activation = pair_activation_q;
    assign pointwise_weights = pair_weights_q;

    feature_map_buffer #(
        .DATA_WIDTH(8),
        .DEPTH(FEATURE_DEPTH),
        .ADDR_WIDTH(FEATURE_ADDR_WIDTH)
    ) u_feature_map_buffer (
        .clk(clk),
        .rst_n(rst_n),
        .bank_sel(feature_bank_sel),
        .wr_en(feature_wr_en),
        .wr_addr(feature_wr_addr),
        .wr_data(feature_wr_data),
        .rd_en(feature_rd_en),
        .rd_addr(feature_rd_addr),
        .rd_data(feature_rd_data),
        .rd_valid(feature_rd_valid)
    );

    weight_buffer #(
        .DATA_WIDTH(8),
        .DEPTH(WEIGHT_DEPTH),
        .ADDR_WIDTH(WEIGHT_ADDR_WIDTH),
        .NUM_LANES(LANES)
    ) u_weight_buffer (
        .clk(clk),
        .rst_n(rst_n),
        .wr_en(weight_wr_en),
        .wr_addr(weight_wr_addr),
        .wr_data(weight_wr_data),
        .rd_en(weight_rd_en),
        .rd_addr(weight_rd_addr),
        .rd_data(weight_rd_data),
        .rd_valid(weight_rd_valid)
    );

    pointwise_mac #(
        .LANES(LANES),
        .CHANNEL_COUNT_WIDTH(18)
    ) u_pointwise_mac (
        .clk(clk),
        .rst_n(rst_n),
        .clear(clear),
        .start_valid(pointwise_start_valid),
        .input_channels(pointwise_input_channels),
        .activation_valid(pointwise_activation_valid),
        .activation_ready(pointwise_activation_ready),
        .activation(pointwise_activation),
        .weights_lanes(pointwise_weights),
        .lane_mask(pointwise_lane_mask),
        .start_ready(pointwise_start_ready),
        .done(pointwise_done),
        .lane_results(pointwise_lane_results),
        .lane_valid(pointwise_lane_valid)
    );

    function automatic signed [7:0] activation_value(input integer channel_index);
        begin
            case (channel_index)
                0: activation_value = -8'sd128;
                1: activation_value =  8'sd127;
                2: activation_value = -8'sd3;
                3: activation_value =  8'sd0;
                default: activation_value = 8'sd5;
            endcase
        end
    endfunction

    function automatic signed [7:0] pointwise_weight_value(
        input integer tile_index,
        input integer channel_index,
        input integer lane_index
    );
        integer value;
        begin
            if (tile_index == 0 && channel_index == 0 && lane_index == 0)
                value = -128;
            else if (tile_index == 0 && channel_index == 1 && lane_index == 1)
                value = 127;
            else
                value = (((tile_index + 1) * 29) + (channel_index * 17) +
                         (lane_index * 11)) % 255 - 127;
            pointwise_weight_value = value[7:0];
        end
    endfunction

    function automatic integer tile_weight_base(input integer tile_index);
        begin
            if (tile_index == 0)
                tile_weight_base = TILE0_WEIGHT_BASE;
            else
                tile_weight_base = TILE1_WEIGHT_BASE;
        end
    endfunction

    task automatic fail(input string message);
        begin
            $display("FAIL: %s at time %0t", message, $time);
            $fatal(1);
        end
    endtask

    task automatic write_feature(
        input integer address,
        input logic signed [7:0] value
    );
        begin
            @(negedge clk);
            feature_bank_sel = 1'b1; // write bank 1; reads select ~bank_sel
            feature_wr_en = 1'b1;
            feature_wr_addr = address[FEATURE_ADDR_WIDTH-1:0];
            feature_wr_data = value;
            feature_model[address] = value;
            @(posedge clk);
            @(negedge clk);
            feature_wr_en = 1'b0;
        end
    endtask

    task automatic write_weight(
        input integer address,
        input logic signed [7:0] value
    );
        begin
            @(negedge clk);
            weight_wr_en = 1'b1;
            weight_wr_addr = address[WEIGHT_ADDR_WIDTH-1:0];
            weight_wr_data = value;
            weight_model[address] = value;
            @(posedge clk);
            @(negedge clk);
            weight_wr_en = 1'b0;
        end
    endtask

    task automatic offer_request(input integer tile_index, input integer channel_index);
        integer did_accept;
        begin
            @(negedge clk);
            request_valid = 1'b1;
            request_feature_addr = (FEATURE_BASE + channel_index);
            request_weight_addr = tile_weight_base(tile_index) + (LANES * channel_index);
            did_accept = 0;
            while (did_accept == 0) begin
                @(posedge clk);
                if (request_ready)
                    did_accept = 1;
            end
            @(negedge clk);
            request_valid = 1'b0;
        end
    endtask

    task automatic offer_remaining_requests(
        input integer tile_index,
        input integer first_channel,
        input integer channel_count
    );
        integer next_channel;
        begin
            next_channel = first_channel;
            if (next_channel < channel_count) begin
                @(negedge clk);
                request_valid = 1'b1;
                request_feature_addr = FEATURE_BASE + next_channel;
                request_weight_addr = tile_weight_base(tile_index) +
                                      (LANES * next_channel);
                while (next_channel < channel_count) begin
                    @(posedge clk);
                    if (request_ready) begin
                        next_channel = next_channel + 1;
                        if (next_channel < channel_count) begin
                            @(negedge clk);
                            request_feature_addr = FEATURE_BASE + next_channel;
                            request_weight_addr = tile_weight_base(tile_index) +
                                                  (LANES * next_channel);
                        end
                    end
                end
                @(negedge clk);
                request_valid = 1'b0;
            end
        end
    endtask

    task automatic start_pointwise(input integer tile_index, input logic [LANES-1:0] mask);
        integer did_accept;
        begin
            active_tile = tile_index;
            pointwise_input_channels = INPUT_CHANNELS;
            pointwise_lane_mask = mask;
            @(negedge clk);
            pointwise_start_valid = 1'b1;
            did_accept = 0;
            while (did_accept == 0) begin
                @(posedge clk);
                if (pointwise_start_ready)
                    did_accept = 1;
            end
            @(negedge clk);
            pointwise_start_valid = 1'b0;
        end
    endtask

    task automatic calculate_expected_sums(input integer tile_index);
        integer c_index;
        integer lane_index;
        integer signed activation_int;
        integer signed weight_int;
        begin
            for (lane_index = 0; lane_index < LANES; lane_index = lane_index + 1)
                expected_sum[tile_index][lane_index] = 0;
            for (c_index = 0; c_index < INPUT_CHANNELS; c_index = c_index + 1) begin
                activation_int = activation_value(c_index);
                for (lane_index = 0; lane_index < LANES; lane_index = lane_index + 1) begin
                    weight_int = pointwise_weight_value(tile_index, c_index, lane_index);
                    expected_sum[tile_index][lane_index] =
                        expected_sum[tile_index][lane_index] +
                        (activation_int * weight_int);
                end
            end
        end
    endtask

    task automatic wait_for_and_check_completion(
        input integer tile_index,
        input logic [LANES-1:0] expected_mask
    );
        integer wait_cycles;
        integer result_lane;
        begin
            wait_cycles = 0;
            while (pointwise_done !== 1'b1 && wait_cycles < 500) begin
                @(negedge clk);
                wait_cycles = wait_cycles + 1;
            end
            if (pointwise_done !== 1'b1)
                fail("watchdog: pointwise transaction did not complete");
            if (pointwise_lane_valid !== expected_mask)
                fail("pointwise lane_valid did not match the accepted lane mask");
            for (result_lane = 0; result_lane < LANES; result_lane = result_lane + 1) begin
                signed_result = $signed(pointwise_lane_results[result_lane*32 +: 32]);
                if ((expected_mask[result_lane] &&
                     (signed_result !== expected_sum[tile_index][result_lane][31:0])) ||
                    (!expected_mask[result_lane] && (signed_result !== 0)))
                    fail("pointwise lane result differs from the independent reference");
            end
            done_count = done_count + 1;
        end
    endtask

    // Elastic scheduler response buffer. One request can be in flight while a
    // prior response waits for pointwise activation_ready. On simultaneous
    // consume/refill, the new pair replaces the accepted pair without a bubble.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            response_pending <= 1'b0;
            pair_valid_q <= 1'b0;
            pair_activation_q <= '0;
            pair_weights_q <= '0;
        end else if (clear) begin
            response_pending <= 1'b0;
            pair_valid_q <= 1'b0;
            pair_activation_q <= '0;
            pair_weights_q <= '0;
        end else begin
            if (pair_will_be_consumed)
                pair_valid_q <= 1'b0;

            if (response_will_be_captured) begin
                pair_activation_q <= feature_rd_data;
                pair_weights_q <= weight_rd_data;
                pair_valid_q <= 1'b1;
                response_pending <= 1'b0;
            end

            if (request_fire)
                response_pending <= 1'b1;
        end
    end

    // Independent address-indexed reference queue. It checks that every
    // accepted memory request returns the matching activation/weight pair,
    // and that each pair is accepted by pointwise exactly once.
    always @(posedge clk) begin
        clock_count = clock_count + 1;

        if (feature_rd_valid !== weight_rd_valid)
            fail("registered feature and weight responses lost cycle alignment");

        if (any_memory_response) begin
            if (last_request_cycle < 0 || (clock_count - last_request_cycle) != 1)
                fail("memory response was not one cycle after its request");
            response_count = response_count + 1;
            last_request_cycle = -1;
        end

        if (!rst_n || clear) begin
            queue_head = 0;
            queue_tail = 0;
            last_request_cycle = -1;
            last_cycle_had_request = 0;
            consecutive_request_count = 0;
        end else begin
            if (request_fire) begin
                if (last_request_cycle >= 0)
                    fail("scheduler issued a second request before the prior response");
                if (queue_tail >= 64)
                    fail("reference request queue overflow");
                expected_activation_q[queue_tail] =
                    feature_model[request_feature_addr];
                expected_weights_q[queue_tail] = '0;
                for (integer qlane = 0; qlane < LANES; qlane = qlane + 1) begin
                    write_address = request_weight_addr + qlane;
                    if (write_address < WEIGHT_DEPTH)
                        expected_weights_q[queue_tail][qlane*8 +: 8] =
                            weight_model[write_address];
                    else
                        expected_weights_q[queue_tail][qlane*8 +: 8] = 8'h00;
                end
                queue_tail = queue_tail + 1;
                request_count = request_count + 1;
                if (last_cycle_had_request != 0) begin
                    consecutive_request_count = consecutive_request_count + 1;
                    if (consecutive_request_count > maximum_consecutive_requests)
                        maximum_consecutive_requests = consecutive_request_count;
                end else begin
                    consecutive_request_count = 1;
                end
                last_cycle_had_request = 1;
                last_request_cycle = clock_count;
            end else begin
                last_cycle_had_request = 0;
                consecutive_request_count = 0;
            end

            if (pointwise_activation_valid && pointwise_activation_ready) begin
                if (queue_head >= queue_tail)
                    fail("pointwise accepted an activation without a paired memory request");
                if (pointwise_activation !== expected_activation_q[queue_head])
                    fail("pointwise activation did not match its feature-map response");
                if (pointwise_weights !== expected_weights_q[queue_head])
                    fail("pointwise weights did not match the same channel response");
                queue_head = queue_head + 1;
                accepted_contribution_count = accepted_contribution_count + 1;
            end
        end
    end

    // Response-pair stability under backpressure and no unexpected completion.
    always @(negedge clk) begin
        if (rst_n && !clear) begin
            if ((^request_ready) === 1'bx ||
                (^pointwise_activation_ready) === 1'bx ||
                (^pointwise_start_ready) === 1'bx)
                fail("unknown ready value on an active scheduler/compute interface");
            if (any_memory_response &&
                (((^feature_rd_data) === 1'bx) || ((^weight_rd_data) === 1'bx)))
                fail("unknown data value on a valid registered memory response");
            if (pointwise_activation_valid &&
                (((^pointwise_activation) === 1'bx) || ((^pointwise_weights) === 1'bx)))
                fail("unknown value in a valid activation/weight pair");
            if (pointwise_done &&
                (((^pointwise_lane_results) === 1'bx) ||
                 ((^pointwise_lane_valid) === 1'bx)))
                fail("unknown value in a completed pointwise result");
        end
        if (rst_n && pair_valid_q && !pointwise_activation_ready) begin
            if (pair_activation_q !== feature_model[FEATURE_BASE] &&
                queue_head == 0)
                fail("held activation changed while pointwise was not ready");
            if (queue_head == 0 && pair_weights_q !== expected_weights_q[0])
                fail("held weight vector changed while pointwise was not ready");
        end
        if (rst_n && pointwise_done && active_tile < 0)
            fail("unexpected pointwise completion while no transaction was active");
        if (rst_n && pointwise_done && pointwise_lane_valid === 'x)
            fail("lane_valid contains X during completion");
    end

    initial begin
        for (i = 0; i < FEATURE_DEPTH; i = i + 1)
            feature_model[i] = 8'sd0;
        for (i = 0; i < WEIGHT_DEPTH; i = i + 1)
            weight_model[i] = 8'sd0;

        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        for (channel = 0; channel < INPUT_CHANNELS; channel = channel + 1)
            write_feature(FEATURE_BASE + channel, activation_value(channel));
        @(negedge clk);
        feature_bank_sel = 1'b0; // select bank 1 as the read/source bank

        for (tile = 0; tile < 2; tile = tile + 1) begin
            for (channel = 0; channel < INPUT_CHANNELS; channel = channel + 1) begin
                for (lane = 0; lane < LANES; lane = lane + 1) begin
                    write_address = tile_weight_base(tile) +
                                    (LANES * channel) + lane;
                    write_weight(write_address,
                                 pointwise_weight_value(tile, channel, lane));
                end
            end
            calculate_expected_sums(tile);
        end

        // First flush a clear-aborted registered response before it can reach
        // the MAC, then flush a second outstanding response with synchronous
        // reset. Neither aborted request may become a compute contribution.
        offer_request(0, 0);
        wait (feature_rd_valid && weight_rd_valid);
        clear = 1'b1;
        @(posedge clk);
        #1;
        if (pair_valid_q !== 1'b0 || response_pending !== 1'b0)
            fail("clear did not flush the outstanding memory response");
        clear_aborted_count = clear_aborted_count + 1;
        @(negedge clk);
        clear = 1'b0;
        repeat (2) @(negedge clk);

        offer_request(0, 1);
        wait (feature_rd_valid && weight_rd_valid);
        rst_n = 1'b0;
        repeat (2) @(posedge clk);
        #1;
        if (pair_valid_q !== 1'b0 || response_pending !== 1'b0)
            fail("synchronous reset did not flush the outstanding memory response");
        reset_aborted_count = reset_aborted_count + 1;
        @(negedge clk);
        rst_n = 1'b1;

        // Prefetch one pair before start; pointwise must be not-ready and the
        // scheduler must retain both values until start is accepted.
        offer_request(0, 0);
        wait (pair_valid_q === 1'b1);
        repeat (3) begin
            @(negedge clk);
            if (pair_valid_q !== 1'b1 || pointwise_activation_ready !== 1'b0)
                fail("prefetched response did not remain buffered before start");
            if (pair_activation_q !== activation_value(0))
                fail("prefetched activation has wrong sign/value");
            for (lane = 0; lane < LANES; lane = lane + 1) begin
                if (pair_weights_q[lane*8 +: 8] !==
                    pointwise_weight_value(0, 0, lane))
                    fail("prefetched weight lane packing is incorrect");
            end
        end

        request_valid = 1'b0;
        start_pointwise(0, 4'b1111);
        offer_remaining_requests(0, 1, INPUT_CHANNELS);

        timeout_count = 0;
        while (pointwise_done !== 1'b1 && timeout_count < 500) begin
            @(negedge clk);
            timeout_count = timeout_count + 1;
        end
        if (pointwise_done !== 1'b1)
            fail("watchdog: first pointwise tile did not complete");
        if (pointwise_lane_valid !== 4'b1111)
            fail("first output tile did not validate all four lanes");
        for (lane = 0; lane < LANES; lane = lane + 1) begin
            signed_result = $signed(pointwise_lane_results[lane*32 +: 32]);
            if (signed_result !== expected_sum[0][lane][31:0])
                fail("first pointwise output tile differs from 64-bit reference");
        end
        done_count = done_count + 1;
        retained_results = pointwise_lane_results;

        // Start the next tile at the first available edge after observing the
        // one-cycle done pulse, while issuing that tile's first paired read.
        active_tile = 1;
        pointwise_input_channels = INPUT_CHANNELS;
        pointwise_lane_mask = 4'b0011;
        pointwise_start_valid = 1'b1;
        request_valid = 1'b1;
        request_feature_addr = FEATURE_BASE;
        request_weight_addr = TILE1_WEIGHT_BASE;
        @(posedge clk);
        if (pointwise_start_ready !== 1'b1 || request_ready !== 1'b1)
            fail("immediate restart or first tile request was not accepted");
        #1;
        if (pointwise_done !== 1'b0)
            fail("pointwise done pulse lasted longer than one cycle");
        if (pointwise_lane_results !== retained_results)
            fail("previous result changed before the new tile completed");
        @(negedge clk);
        pointwise_start_valid = 1'b0;
        request_valid = 1'b0;

        offer_remaining_requests(1, 1, INPUT_CHANNELS);

        timeout_count = 0;
        while (pointwise_done !== 1'b1 && timeout_count < 500) begin
            @(negedge clk);
            timeout_count = timeout_count + 1;
        end
        if (pointwise_done !== 1'b1)
            fail("watchdog: second pointwise output tile did not complete");
        if (pointwise_lane_valid !== 4'b0011)
            fail("partial output tile lane_valid did not match its mask");
        for (lane = 0; lane < LANES; lane = lane + 1) begin
            signed_result = $signed(pointwise_lane_results[lane*32 +: 32]);
            if (lane < 2) begin
                if (signed_result !== expected_sum[1][lane][31:0])
                    fail("second pointwise tile active lane differs from reference");
            end else if (signed_result !== 0) begin
                fail("unused output lane did not remain zero");
            end
        end
        done_count = done_count + 1;
        retained_results = pointwise_lane_results;
        @(negedge clk);
        if (pointwise_done !== 1'b0)
            fail("final pointwise done pulse lasted longer than one cycle");
        if (pointwise_lane_results !== retained_results)
            fail("pointwise result was not retained after completion");

        if (queue_head != queue_tail)
            fail("a requested memory contribution was lost before compute acceptance");
        if (request_count - 2 != (2 * INPUT_CHANNELS))
            fail("normal tile request accounting is incorrect");
        if (accepted_contribution_count != 2 * INPUT_CHANNELS)
            fail("compute did not accept exactly one activation per input channel");
        if (response_count < request_count - 2)
            fail("one or more non-aborted memory reads had no registered response");
        if (clear_aborted_count != 1 || reset_aborted_count != 1)
            fail("clear/reset abort coverage did not exercise one request each");
        if (done_count != 2)
            fail("pointwise output tile completion count mismatch");
        if (maximum_consecutive_requests < 3)
            fail("scheduler model did not exercise a back-to-back request burst");

        $display("PASS: actual feature_map_buffer + weight_buffer -> scheduler model -> pointwise_mac, requests=%0d responses=%0d contributions=%0d tiles=%0d max_back_to_back=%0d clear_abort=%0d reset_abort=%0d",
                 request_count, response_count, accepted_contribution_count,
                 done_count, maximum_consecutive_requests,
                 clear_aborted_count, reset_aborted_count);
        $finish;
    end

    initial begin
        #200000;
        fail("global watchdog expired");
    end
endmodule
