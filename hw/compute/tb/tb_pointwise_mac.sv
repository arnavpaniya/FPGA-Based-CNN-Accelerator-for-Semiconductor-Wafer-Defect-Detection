`timescale 1ns/1ps

module pointwise_case #(
    parameter int LANES = 4,
    parameter int COUNT_WIDTH = 18,
    parameter logic [31:0] RNG_SEED = 32'h145a_89cd
) (
    output logic done_case
);

    localparam logic [LANES-1:0] ALL_LANES = {LANES{1'b1}};

    logic clk;
    logic rst_n;
    logic clear;
    logic start_valid;
    logic [COUNT_WIDTH-1:0] input_channels;
    logic activation_valid;
    wire activation_ready;
    logic signed [7:0] activation;
    logic [LANES*8-1:0] weights_lanes;
    logic [LANES-1:0] lane_mask;
    wire start_ready;
    wire done;
    wire [LANES*32-1:0] lane_results;
    wire [LANES-1:0] lane_valid;

    integer cycle_count;
    integer accepted_transactions;
    integer completed_transactions;
    integer aborted_transactions;
    integer accepted_contributions;
    integer busy_start_attempts;
    integer directed_transactions;
    integer random_transactions;

    logic model_busy;
    logic [COUNT_WIDTH-1:0] model_target_channels;
    logic [COUNT_WIDTH-1:0] model_accepted_channels;
    logic [LANES-1:0] model_lane_mask;
    integer completion_due_cycle;
    longint signed partial_sum [0:LANES-1];
    logic [LANES*32-1:0] expected_results;
    logic [LANES-1:0] expected_lane_valid;
    logic expected_done;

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

    initial clk = 1'b0;
    always #5 clk = ~clk;

    function automatic [LANES*8-1:0] pack_weights(
        input integer weight0,
        input integer weight1,
        input integer weight2,
        input integer weight3
    );
        integer index;
        reg [7:0] weight_byte;
        begin
            pack_weights = '0;
            for (index = 0; index < LANES; index = index + 1) begin
                case (index)
                    0: weight_byte = weight0;
                    1: weight_byte = weight1;
                    2: weight_byte = weight2;
                    3: weight_byte = weight3;
                    default: weight_byte = 8'h00;
                endcase
                pack_weights[index*8 +: 8] = weight_byte;
            end
        end
    endfunction

    function automatic [31:0] xorshift32(input logic [31:0] value);
        logic [31:0] shifted;
        begin
            shifted = value ^ (value << 13);
            shifted = shifted ^ (shifted >> 17);
            shifted = shifted ^ (shifted << 5);
            xorshift32 = shifted;
        end
    endfunction

    task automatic fail(input [8*140-1:0] message);
        begin
            $display("FAIL pointwise LANES=%0d cycle=%0d time=%0t: %0s",
                     LANES, cycle_count, $time, message);
            $fatal(1, "%0s", message);
        end
    endtask

    // This monitor models start capture, accepted contribution count, and
    // signed arithmetic independently of the DUT's partial or final outputs.
    always @(posedge clk) begin
        integer lane;
        integer signed activation_integer;
        integer signed weight_integer;
        integer signed product_integer;

        cycle_count = cycle_count + 1;

        if (!rst_n || clear) begin
            if (model_busy)
                aborted_transactions = aborted_transactions + 1;
            model_busy = 1'b0;
            model_target_channels = '0;
            model_accepted_channels = '0;
            model_lane_mask = '0;
            expected_results = '0;
            expected_lane_valid = '0;
            expected_done = 1'b0;
            for (lane = 0; lane < LANES; lane = lane + 1)
                partial_sum[lane] = 64'sd0;
        end else begin
            expected_done = 1'b0;
            expected_lane_valid = '0;

            if (model_busy && (cycle_count == completion_due_cycle)) begin
                if (model_accepted_channels != model_target_channels)
                    fail("completion was scheduled before the requested input count");
                model_busy = 1'b0;
                expected_done = 1'b1;
                expected_lane_valid = model_lane_mask;
                completed_transactions = completed_transactions + 1;
                for (lane = 0; lane < LANES; lane = lane + 1)
                    expected_results[lane*32 +: 32] = partial_sum[lane];
            end

            if (start_valid && start_ready) begin
                if (model_busy)
                    fail("start was accepted while another pointwise transaction was busy");
                model_busy = 1'b1;
                model_target_channels = input_channels;
                model_accepted_channels = '0;
                model_lane_mask = lane_mask;
                accepted_transactions = accepted_transactions + 1;
                for (lane = 0; lane < LANES; lane = lane + 1)
                    partial_sum[lane] = 64'sd0;
                if (input_channels == '0)
                    completion_due_cycle = cycle_count + 1;
            end

            if (activation_valid && activation_ready) begin
                if (!model_busy)
                    fail("activation was accepted without an active transaction");
                if (model_accepted_channels >= model_target_channels)
                    fail("too many activations were accepted for the transaction");

                activation_integer = $signed(activation);
                for (lane = 0; lane < LANES; lane = lane + 1) begin
                    if (model_lane_mask[lane]) begin
                        weight_integer = $signed(weights_lanes[lane*8 +: 8]);
                        product_integer = activation_integer * weight_integer;
                        partial_sum[lane] = partial_sum[lane] + product_integer;
                    end
                end

                model_accepted_channels = model_accepted_channels + 1'b1;
                accepted_contributions = accepted_contributions + 1;
                if (model_accepted_channels == model_target_channels)
                    completion_due_cycle = cycle_count + 1;
            end
        end

        #1;
        if (done !== expected_done)
            fail("done pulse was early, late, missing, or spurious");
        if (lane_results !== expected_results)
            fail("packed lane results differ from the independent reference");
        if (lane_valid !== expected_lane_valid)
            fail("lane_valid is not aligned with transaction completion");
        if (start_ready !== (rst_n && !clear && !model_busy))
            fail("start_ready does not match the idle/completion contract");
        if (activation_ready !== (rst_n && !clear && model_busy &&
                                  (model_accepted_channels < model_target_channels)))
            fail("activation_ready does not match the remaining contribution count");
        if ((^lane_results) === 1'bx || (^lane_valid) === 1'bx ||
            done === 1'bx || start_ready === 1'bx || activation_ready === 1'bx)
            fail("meaningful output contains X/Z");
    end

    task automatic begin_transaction(
        input integer channel_count,
        input logic [LANES-1:0] active_lanes
    );
        integer timeout;
        begin
            @(negedge clk);
            timeout = 0;
            while (start_ready !== 1'b1) begin
                @(negedge clk);
                timeout = timeout + 1;
                if (timeout > 20)
                    fail("timed out waiting for start_ready");
            end
            input_channels = channel_count;
            lane_mask = active_lanes;
            start_valid = 1'b1;
            @(posedge clk);
            if (start_ready !== 1'b1)
                fail("start_ready dropped on start acceptance edge");
            @(negedge clk);
            start_valid = 1'b0;
        end
    endtask

    task automatic send_contribution(
        input logic signed [7:0] value,
        input logic [LANES*8-1:0] weights,
        input integer valid_gap_cycles
    );
        integer gap;
        integer timeout;
        integer accepted;
        begin
            for (gap = 0; gap < valid_gap_cycles; gap = gap + 1) begin
                @(negedge clk);
                activation_valid = 1'b0;
            end
            @(negedge clk);
            activation = value;
            weights_lanes = weights;
            activation_valid = 1'b1;
            timeout = 0;
            accepted = 0;
            while (!accepted) begin
                @(posedge clk);
                if (activation_ready === 1'b1)
                    accepted = 1;
                else begin
                    timeout = timeout + 1;
                    if (timeout > 20)
                        fail("timed out waiting for activation_ready");
                end
            end
            @(negedge clk);
            activation_valid = 1'b0;
        end
    endtask

    task automatic wait_for_done;
        integer timeout;
        begin
            timeout = 0;
            while (done !== 1'b1) begin
                @(negedge clk);
                timeout = timeout + 1;
                if (timeout > 20)
                    fail("timed out waiting for done");
            end
        end
    endtask

    task automatic check_result_hold;
        logic [LANES*32-1:0] held_results;
        integer hold_cycle;
        begin
            held_results = lane_results;
            for (hold_cycle = 0; hold_cycle < 2; hold_cycle = hold_cycle + 1) begin
                @(negedge clk);
                if (done !== 1'b0 || lane_results !== held_results)
                    fail("completed result did not hold after its done pulse");
            end
        end
    endtask

    task automatic final_contribution_with_stall(
        input logic signed [7:0] value,
        input logic [LANES*8-1:0] weights
    );
        integer timeout;
        integer accepted;
        integer stall_cycle;
        begin
            @(negedge clk);
            activation = value;
            weights_lanes = weights;
            activation_valid = 1'b1;
            timeout = 0;
            accepted = 0;
            while (!accepted) begin
                @(posedge clk);
                if (activation_ready === 1'b1)
                    accepted = 1;
                else begin
                    timeout = timeout + 1;
                    if (timeout > 20)
                        fail("timed out on final contribution handshake");
                end
            end

            // Keep valid/data asserted after the final handshake. Ready must
            // go low, so the held value cannot be counted a second time.
            @(negedge clk);
            #1;
            if (activation_ready !== 1'b0)
                fail("activation_ready did not deassert after the requested count");
            for (stall_cycle = 0; stall_cycle < 2; stall_cycle = stall_cycle + 1) begin
                @(posedge clk);
                if (activation_ready !== 1'b0)
                    fail("extra activation was accepted while awaiting completion");
            end
            @(negedge clk);
            activation_valid = 1'b0;
        end
    endtask

    task automatic run_random_tests(
        input integer transaction_count,
        input logic [31:0] seed
    );
        integer transaction_index;
        integer channel_index;
        integer count;
        integer gap;
        integer lane;
        logic [31:0] random_state;
        logic [LANES-1:0] random_mask;
        logic signed [7:0] random_activation;
        logic [LANES*8-1:0] random_weights;
        begin
            random_state = seed;
            for (transaction_index = 0; transaction_index < transaction_count;
                 transaction_index = transaction_index + 1) begin
                random_state = xorshift32(random_state);
                count = random_state % 7;
                random_state = xorshift32(random_state);
                random_mask = random_state[LANES-1:0];
                begin_transaction(count, random_mask);

                for (channel_index = 0; channel_index < count; channel_index = channel_index + 1) begin
                    random_state = xorshift32(random_state);
                    random_activation = random_state[7:0];
                    random_weights = '0;
                    for (lane = 0; lane < LANES; lane = lane + 1) begin
                        random_state = xorshift32(random_state);
                        random_weights[lane*8 +: 8] = random_state[7:0];
                    end
                    random_state = xorshift32(random_state);
                    gap = random_state % 3;
                    send_contribution(random_activation, random_weights, gap);
                end
                wait_for_done();
            end
            random_transactions = transaction_count;
        end
    endtask

    task automatic run_long_wrap_test;
        integer contribution;
        integer stall_cycle;
        begin
            // 131072 * (-128 * -128) = 2^31. This exercises wraparound in
            // the actual pointwise result, not just in a separate primitive.
            begin_transaction(131072, ALL_LANES);
            activation = -8'sd128;
            weights_lanes = pack_weights(-128, -128, -128, -128);
            activation_valid = 1'b1;

            for (contribution = 0; contribution < 131072; contribution = contribution + 1) begin
                @(posedge clk);
                if (activation_ready !== 1'b1)
                    fail("long accumulation stalled before accepting the requested count");
            end

            // The producer keeps valid asserted after the final transfer. The
            // module must not count it again while the final sum is settling.
            @(negedge clk);
            #1;
            if (activation_ready !== 1'b0)
                fail("long transaction did not stop accepting at its exact count");
            for (stall_cycle = 0; stall_cycle < 2; stall_cycle = stall_cycle + 1) begin
                @(posedge clk);
                if (activation_ready !== 1'b0)
                    fail("long transaction accepted an extra contribution");
            end
            @(negedge clk);
            activation_valid = 1'b0;

            if (done !== 1'b0 && done !== 1'b1)
                fail("invalid done value after long accumulation");
            if (lane_results !== {LANES{32'h8000_0000}})
                fail("long pointwise accumulation did not wrap at 2^31");
            if (lane_valid !== '0)
                fail("lane_valid should have returned low after the completion pulse");
        end
    endtask

    task automatic start_busy_rejection_test;
        integer accepted_before;
        begin
            accepted_before = accepted_transactions;
            begin_transaction(3, ALL_LANES);
            if (start_ready !== 1'b0)
                fail("start_ready remained high while pointwise operation was busy");

            input_channels = 1;
            lane_mask = '0;
            start_valid = 1'b1;
            @(posedge clk);
            if (start_ready !== 1'b0)
                fail("busy start attempt was not backpressured");
            @(negedge clk);
            start_valid = 1'b0;
            busy_start_attempts = busy_start_attempts + 1;

            send_contribution(8'sd3, pack_weights(1,2,3,4), 0);
            send_contribution(-8'sd2, pack_weights(4,3,2,1), 1);
            send_contribution(8'sd5, pack_weights(-1,-2,-3,-4), 0);
            wait_for_done();
            if (accepted_transactions != accepted_before + 1)
                fail("start attempt while busy was incorrectly accepted");
        end
    endtask

    task automatic abort_with_clear;
        integer idle_cycle;
        begin
            begin_transaction(5, ALL_LANES);
            send_contribution(8'sd7, pack_weights(1,2,3,4), 0);
            send_contribution(-8'sd6, pack_weights(4,3,2,1), 0);
            @(negedge clk);
            clear = 1'b1;
            #1;
            if (start_ready !== 1'b0 || activation_ready !== 1'b0)
                fail("clear did not gate both ready signals");
            @(posedge clk);
            #2;
            if (done !== 1'b0 || lane_results !== '0 || lane_valid !== '0)
                fail("clear did not abort partial accumulation and clear outputs");
            @(negedge clk);
            clear = 1'b0;
            for (idle_cycle = 0; idle_cycle < 5; idle_cycle = idle_cycle + 1) begin
                @(negedge clk);
                if (done !== 1'b0)
                    fail("clear-aborted transaction generated a delayed done pulse");
            end
        end
    endtask

    task automatic abort_with_reset;
        integer idle_cycle;
        logic [LANES*32-1:0] held_result;
        begin
            begin_transaction(4, ALL_LANES);
            send_contribution(-8'sd9, pack_weights(2,3,4,5), 0);
            held_result = lane_results;
            @(negedge clk);
            rst_n = 1'b0;
            #1;
            if (start_ready !== 1'b0 || activation_ready !== 1'b0)
                fail("reset did not gate both ready signals during processing");
            if (lane_results !== held_result)
                fail("synchronous reset changed the output before a rising edge");
            @(posedge clk);
            #2;
            if (done !== 1'b0 || lane_results !== '0 || lane_valid !== '0)
                fail("reset did not abort partial accumulation");
            @(negedge clk);
            rst_n = 1'b1;
            for (idle_cycle = 0; idle_cycle < 5; idle_cycle = idle_cycle + 1) begin
                @(negedge clk);
                if (done !== 1'b0)
                    fail("reset-aborted transaction generated a delayed done pulse");
            end
        end
    endtask

    integer init_lane;
    integer tap;
    integer random_seed;
    logic [LANES-1:0] alternate_mask;
    logic [LANES-1:0] zero_mask;
    logic [LANES*8-1:0] one_input_weights;
    logic [LANES*8-1:0] two_input_weights;
    logic [LANES*8-1:0] five_input_weights;
    logic [71:0] one_hot_vector;
    logic [LANES-1:0] one_lane_mask;
    logic [31:0] old_accept_count;

    initial begin
        rst_n = 1'b0;
        clear = 1'b0;
        start_valid = 1'b0;
        input_channels = '0;
        activation_valid = 1'b0;
        activation = 8'sd0;
        weights_lanes = '0;
        lane_mask = '0;
        done_case = 1'b0;

        cycle_count = 0;
        accepted_transactions = 0;
        completed_transactions = 0;
        aborted_transactions = 0;
        accepted_contributions = 0;
        busy_start_attempts = 0;
        directed_transactions = 0;
        random_transactions = 0;
        model_busy = 1'b0;
        model_target_channels = '0;
        model_accepted_channels = '0;
        model_lane_mask = '0;
        completion_due_cycle = 0;
        expected_results = '0;
        expected_lane_valid = '0;
        expected_done = 1'b0;
        random_seed = RNG_SEED;
        alternate_mask = '0;
        zero_mask = '0;
        one_input_weights = '0;
        two_input_weights = '0;
        five_input_weights = '0;
        one_hot_vector = '0;
        one_lane_mask = '0;
        old_accept_count = 0;

        for (init_lane = 0; init_lane < LANES; init_lane = init_lane + 1) begin
            partial_sum[init_lane] = 64'sd0;
            alternate_mask[init_lane] = (init_lane % 2) == 0;
        end

        repeat (2) begin
            @(posedge clk);
            #2;
            if (start_ready !== 1'b0 || activation_ready !== 1'b0 ||
                done !== 1'b0 || lane_results !== '0 || lane_valid !== '0)
                fail("initial reset outputs mismatch");
        end
        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        #2;
        if (start_ready !== 1'b1 || activation_ready !== 1'b0)
            fail("interface did not become idle/ready after reset");

        // Zero-channel transaction: no activation can be accepted, and the
        // active lanes report a valid zero result on completion.
        begin_transaction(0, ALL_LANES);
        activation_valid = 1'b1;
        activation = 8'sd9;
        weights_lanes = pack_weights(1,2,3,4);
        #1;
        if (activation_ready !== 1'b0)
            fail("zero-channel transaction accepted an activation");
        wait_for_done();
        if (lane_results !== '0 || lane_valid !== ALL_LANES)
            fail("zero-channel transaction did not produce valid zeros");
        @(negedge clk);
        activation_valid = 1'b0;
        check_result_hold();

        // Count capture: mutate count and lane mask after start acceptance.
        begin_transaction(1, ALL_LANES);
        input_channels = 5;
        lane_mask = '0;
        one_input_weights = pack_weights(2, -3, 0, 5);
        send_contribution(8'sd7, one_input_weights, 0);
        wait_for_done();
        check_result_hold();

        begin_transaction(2, alternate_mask);
        send_contribution(8'sd4, pack_weights(2,3,4,5), 1);
        send_contribution(-8'sd3, pack_weights(-1,2,-3,4), 2);
        wait_for_done();
        check_result_hold();

        // Several channels with differing lane weights and signed activations.
        begin_transaction(5, ALL_LANES);
        five_input_weights = pack_weights(1,2,3,4);
        send_contribution(8'sd1, five_input_weights, 0);
        send_contribution(-8'sd2, pack_weights(2,-1,4,-3), 1);
        send_contribution(8'sd3, pack_weights(-2,3,1,5), 0);
        send_contribution(-8'sd4, pack_weights(4,2,-1,3), 2);
        send_contribution(8'sd5, pack_weights(-1,-2,3,1), 0);
        wait_for_done();
        check_result_hold();

        // Empty lane mask still consumes the requested activation count but
        // leaves all lanes zero and produces no lane-valid bits.
        zero_mask = '0;
        begin_transaction(3, zero_mask);
        send_contribution(8'sd12, pack_weights(127,-128,1,2), 0);
        send_contribution(-8'sd8, pack_weights(-128,127,3,4), 1);
        send_contribution(8'sd4, pack_weights(1,2,-3,-4), 0);
        wait_for_done();
        if (lane_results !== '0 || lane_valid !== '0)
            fail("all-masked transaction changed results or lane_valid");
        check_result_hold();

        // Hold activation_valid after the final transfer. Ready falls and the
        // last activation must not be counted twice.
        begin_transaction(2, ALL_LANES);
        send_contribution(8'sd5, pack_weights(1,2,3,4), 0);
        final_contribution_with_stall(-8'sd7, pack_weights(4,3,2,1));
        check_result_hold();

        start_busy_rejection_test();
        check_result_hold();

        // Immediate next transaction: start_valid is asserted during the
        // completion cycle and accepted on the next rising edge from DONE.
        begin_transaction(2, ALL_LANES);
        send_contribution(8'sd6, pack_weights(1,1,1,1), 0);
        send_contribution(8'sd7, pack_weights(2,2,2,2), 0);
        wait_for_done();
        if (start_ready !== 1'b1)
            fail("start_ready was not high during completion");
        input_channels = 1;
        lane_mask = alternate_mask;
        start_valid = 1'b1;
        @(posedge clk);
        if (start_ready !== 1'b1)
            fail("immediate subsequent transaction was not accepted");
        @(negedge clk);
        start_valid = 1'b0;
        input_channels = 99;
        lane_mask = '0;
        send_contribution(-8'sd128, pack_weights(-8,-7,-6,-5), 0);
        wait_for_done();
        check_result_hold();

        // Clear while idle must clear the completed result synchronously.
        @(negedge clk);
        clear = 1'b1;
        #1;
        if (start_ready !== 1'b0 || activation_ready !== 1'b0)
            fail("idle clear did not gate ready signals");
        @(posedge clk);
        #2;
        if (lane_results !== '0 || lane_valid !== '0 || done !== 1'b0)
            fail("idle clear did not clear completed outputs");
        @(negedge clk);
        clear = 1'b0;

        abort_with_clear();
        begin_transaction(1, ALL_LANES);
        send_contribution(8'sd3, pack_weights(1,2,3,4), 0);
        wait_for_done();
        check_result_hold();

        abort_with_reset();

        // One-hot lane masks verify that each lane owns its own accumulator.
        for (tap = 0; tap < LANES; tap = tap + 1) begin
            one_lane_mask = '0;
            one_lane_mask[tap] = 1'b1;
            begin_transaction(2, one_lane_mask);
            send_contribution(8'sd11, pack_weights(1,2,3,4), 0);
            send_contribution(-8'sd5, pack_weights(4,3,2,1), 0);
            wait_for_done();
            check_result_hold();
        end

        directed_transactions = accepted_transactions;
        $display("Random pointwise transactions seed=0x%08h count=64",
                 RNG_SEED);
        run_random_tests(64, RNG_SEED);

        run_long_wrap_test();
        repeat (3) @(negedge clk);
        if (model_busy || done !== 1'b0)
            fail("test ended with pending operation or spurious done");
        if (accepted_transactions != completed_transactions + aborted_transactions)
            fail("accepted transactions do not equal completed plus aborted transactions");
        if (busy_start_attempts != 1)
            fail("busy start rejection case did not run exactly once");

        $display("PASS pointwise LANES=%0d: directed=%0d random=%0d seed=0x%08h contributions=%0d completed=%0d aborted=%0d",
                 LANES, directed_transactions, random_transactions, RNG_SEED,
                 accepted_contributions, completed_transactions, aborted_transactions);
        done_case = 1'b1;
    end

endmodule

module tb_pointwise_mac;

    wire done_four_lanes;
    wire done_two_lanes;

    pointwise_case #(
        .LANES(4),
        .COUNT_WIDTH(18),
        .RNG_SEED(32'h1357_9bdf)
    ) case_lanes_4 (
        .done_case(done_four_lanes)
    );

    pointwise_case #(
        .LANES(2),
        .COUNT_WIDTH(18),
        .RNG_SEED(32'h2468_ace1)
    ) case_lanes_2 (
        .done_case(done_two_lanes)
    );

    initial begin
        wait (done_four_lanes && done_two_lanes);
        $display("PASS tb_pointwise_mac: LANES=4 and LANES=2 regressions completed");
        $finish;
    end

    initial begin
        #20_000_000;
        $display("FAIL tb_pointwise_mac: watchdog timeout");
        $fatal(1, "watchdog timeout");
    end

endmodule
