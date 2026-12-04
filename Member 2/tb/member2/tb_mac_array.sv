`timescale 1ns/1ps

// One parameterized test case is run for LANES=4 and LANES=2. The reference
// model uses 64-bit software-style sums and compares only the low 32 bits,
// independently checking the array's two's-complement wraparound behavior.
module mac_array_case #(
    parameter int LANES = 4,
    parameter logic [31:0] RNG_SEED = 32'h1357_9bdf
) (
    output logic done
);

    localparam logic [LANES-1:0] ALL_LANES = {LANES{1'b1}};

    logic clk;
    logic rst_n;
    logic clear;
    logic enable;
    logic signed [7:0] activation;
    logic [LANES*8-1:0] weight_lanes;
    logic [LANES-1:0] lane_mask;
    wire [LANES*32-1:0] lane_results;
    wire [LANES-1:0] lane_valid;

    longint signed model_sum [0:LANES-1];
    logic signed [31:0] expected_result [0:LANES-1];
    logic [LANES-1:0] expected_valid;

    logic model_is_initialized;
    integer total_steps;
    integer total_checks;
    integer directed_steps;
    integer random_steps;
    integer overflow_steps;

    mac_array #(.LANES(LANES)) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .clear        (clear),
        .enable       (enable),
        .activation   (activation),
        .weight_lanes (weight_lanes),
        .lane_mask    (lane_mask),
        .lane_results (lane_results),
        .lane_valid   (lane_valid)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    function automatic [LANES*8-1:0] pack_weights(
        input integer lane0_weight,
        input integer lane1_weight,
        input integer lane2_weight,
        input integer lane3_weight
    );
        integer index;
        reg [7:0] weight_byte;
        begin
            pack_weights = '0;
            for (index = 0; index < LANES; index = index + 1) begin
                case (index)
                    0: weight_byte = lane0_weight;
                    1: weight_byte = lane1_weight;
                    2: weight_byte = lane2_weight;
                    3: weight_byte = lane3_weight;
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

    task automatic check_outputs;
        integer index;
        begin
            for (index = 0; index < LANES; index = index + 1) begin
                if (lane_results[index*32 +: 32] !== expected_result[index]) begin
                    $display("FAIL mac_array LANES=%0d lane=%0d result=%08h expected=%08h at %0t",
                             LANES, index, lane_results[index*32 +: 32],
                             expected_result[index], $time);
                    $fatal(1, "lane result mismatch");
                end
                if (lane_valid[index] !== expected_valid[index]) begin
                    $display("FAIL mac_array LANES=%0d lane=%0d valid=%b expected=%b at %0t",
                             LANES, index, lane_valid[index], expected_valid[index], $time);
                    $fatal(1, "lane valid timing mismatch");
                end
            end
            total_checks = total_checks + 1;
        end
    endtask

    // Apply one input cycle and update a reference model that is wider than
    // the DUT accumulator. Truncation to 32 bits models modulo-2^32 arithmetic.
    task automatic apply_cycle(
        input logic reset_n_in,
        input logic clear_in,
        input logic enable_in,
        input logic signed [7:0] activation_in,
        input logic [LANES*8-1:0] weights_in,
        input logic [LANES-1:0] mask_in
    );
        integer index;
        integer signed activation_value;
        integer signed weight_value;
        integer signed product_value;
        begin
            @(negedge clk);
            rst_n        = reset_n_in;
            clear        = clear_in;
            enable       = enable_in;
            activation   = activation_in;
            weight_lanes = weights_in;
            lane_mask    = mask_in;

            // Reset and clear are synchronous: changing the controls between
            // edges must not alter the currently registered outputs.
            if (model_is_initialized)
                check_outputs();

            if (!reset_n_in || clear_in) begin
                for (index = 0; index < LANES; index = index + 1) begin
                    model_sum[index] = 64'sd0;
                    expected_result[index] = 32'sd0;
                    expected_valid[index] = 1'b0;
                end
            end else begin
                for (index = 0; index < LANES; index = index + 1) begin
                    if (enable_in && mask_in[index]) begin
                        activation_value = $signed(activation_in);
                        weight_value = $signed(weights_in[index*8 +: 8]);
                        product_value = activation_value * weight_value;
                        model_sum[index] = model_sum[index] + product_value;
                        expected_result[index] = model_sum[index];
                        expected_valid[index] = 1'b1;
                    end else begin
                        // Disabled and masked lanes hold their sums but the
                        // primitive reports no result for this clock edge.
                        expected_valid[index] = 1'b0;
                    end
                end
            end

            @(posedge clk);
            #1;
            check_outputs();
            model_is_initialized = 1'b1;
            total_steps = total_steps + 1;
        end
    endtask

    task automatic run_directed_tests;
        integer index;
        integer prior_steps;
        logic [LANES-1:0] one_lane;
        begin
            prior_steps = total_steps;

            // Initialize with reset, then prove reset overrides clear and an
            // enabled non-zero operation. This is a synchronous reset check.
            apply_cycle(1'b0, 1'b0, 1'b0, 8'sd0, '0, '0);
            apply_cycle(1'b0, 1'b1, 1'b1, 8'sd127,
                        pack_weights(127, 127, 127, 127), ALL_LANES);
            apply_cycle(1'b1, 1'b0, 1'b1, 8'sd7,
                        pack_weights(3, -3, 0, 127), ALL_LANES);
            apply_cycle(1'b1, 1'b0, 1'b1, -8'sd7,
                        pack_weights(3, -3, -128, 127), ALL_LANES);
            apply_cycle(1'b1, 1'b0, 1'b1, 8'sd0,
                        pack_weights(127, -128, -1, 0), ALL_LANES);
            apply_cycle(1'b1, 1'b0, 1'b1, 8'sd127,
                        pack_weights(127, 127, 127, 127), ALL_LANES);
            apply_cycle(1'b1, 1'b0, 1'b1, -8'sd128,
                        pack_weights(127, -128, 0, -1), ALL_LANES);

            // A masked lane holds its own accumulated value. Exercise every
            // lane as the sole active lane to check lane isolation and packing.
            for (index = 0; index < LANES; index = index + 1) begin
                one_lane = '0;
                one_lane[index] = 1'b1;
                apply_cycle(1'b1, 1'b0, 1'b1, 8'sd9,
                            pack_weights(1, 2, 3, 4), one_lane);
            end

            // Global disable drops valid while preserving every lane sum.
            apply_cycle(1'b1, 1'b0, 1'b0, 8'sd11,
                        pack_weights(9, 8, 7, 6), ALL_LANES);

            // Clear wins over enable and clears every lane, even masked lanes.
            apply_cycle(1'b1, 1'b1, 1'b1, -8'sd128,
                        pack_weights(127, 127, 127, 127), '0);
            apply_cycle(1'b1, 1'b0, 1'b1, -8'sd128,
                        pack_weights(-128, -128, -128, -128), ALL_LANES);

            // Reset asserted with clear and enable also clears all sums and
            // valid bits; the pre-edge check above verifies synchronous timing.
            apply_cycle(1'b0, 1'b1, 1'b1, 8'sd5,
                        pack_weights(6, 6, 6, 6), ALL_LANES);
            apply_cycle(1'b1, 1'b0, 1'b0, 8'sd0, '0, ALL_LANES);

            directed_steps = total_steps - prior_steps;
        end
    endtask

    task automatic run_random_tests(input integer cycles, input logic [31:0] seed);
        integer cycle_index;
        integer lane_index;
        logic [31:0] random_state;
        logic signed [7:0] random_activation;
        logic [LANES*8-1:0] random_weights;
        logic [LANES-1:0] random_mask;
        logic random_enable;
        begin
            random_state = seed;
            for (cycle_index = 0; cycle_index < cycles; cycle_index = cycle_index + 1) begin
                random_state = xorshift32(random_state);
                random_activation = random_state[7:0];

                for (lane_index = 0; lane_index < LANES; lane_index = lane_index + 1) begin
                    random_state = xorshift32(random_state);
                    random_weights[lane_index*8 +: 8] = random_state[7:0];
                end

                random_state = xorshift32(random_state);
                random_mask = random_state[LANES-1:0];
                random_state = xorshift32(random_state);
                random_enable = random_state[0];

                apply_cycle(1'b1, 1'b0, random_enable, random_activation,
                            random_weights, random_mask);
            end
            random_steps = cycles;
        end
    endtask

    task automatic run_overflow_test;
        integer cycle_index;
        integer index;
        logic [LANES-1:0] one_lane;
        begin
            // Each product is +16384. 131072 operations sum to 2^31, which
            // must wrap to the signed 32-bit value 0x80000000 in every lane.
            apply_cycle(1'b1, 1'b1, 1'b0, 8'sd0, '0, ALL_LANES);
            for (cycle_index = 0; cycle_index < 131072; cycle_index = cycle_index + 1) begin
                apply_cycle(1'b1, 1'b0, 1'b1, -8'sd128,
                            pack_weights(-128, -128, -128, -128), ALL_LANES);
            end

            for (index = 0; index < LANES; index = index + 1) begin
                if (lane_results[index*32 +: 32] !== 32'h8000_0000)
                    $fatal(1, "LANES=%0d lane=%0d missed the 2^31 wraparound endpoint",
                           LANES, index);
            end

            // Add one more product to lane zero only. Other lanes must retain
            // 0x80000000 while lane zero advances modulo 2^32.
            one_lane = '0;
            one_lane[0] = 1'b1;
            apply_cycle(1'b1, 1'b0, 1'b1, -8'sd128,
                        pack_weights(-128, -128, -128, -128), one_lane);

            if (lane_results[0 +: 32] !== 32'h8000_4000)
                $fatal(1, "lane zero failed the post-overflow increment");
            for (index = 1; index < LANES; index = index + 1) begin
                if (lane_results[index*32 +: 32] !== 32'h8000_0000)
                    $fatal(1, "inactive lane changed after lane-zero overflow check");
            end
            overflow_steps = 131072;
        end
    endtask

    integer init_index;
    initial begin
        rst_n = 1'b0;
        clear = 1'b0;
        enable = 1'b0;
        activation = 8'sd0;
        weight_lanes = '0;
        lane_mask = '0;
        done = 1'b0;
        model_is_initialized = 1'b0;
        total_steps = 0;
        total_checks = 0;
        directed_steps = 0;
        random_steps = 0;
        overflow_steps = 0;

        for (init_index = 0; init_index < LANES; init_index = init_index + 1) begin
            model_sum[init_index] = 64'sd0;
            expected_result[init_index] = 32'sd0;
            expected_valid[init_index] = 1'b0;
        end

        run_directed_tests();
        run_random_tests(256, RNG_SEED);
        run_overflow_test();

        $display("PASS mac_array LANES=%0d: directed=%0d random=%0d seed=0x%08h overflow=%0d steps checks=%0d",
                 LANES, directed_steps, random_steps, RNG_SEED,
                 overflow_steps, total_checks);
        done = 1'b1;
    end

endmodule

module tb_mac_array;

    wire done_default;
    wire done_alternate;

    mac_array_case #(
        .LANES(4),
        .RNG_SEED(32'h1357_9bdf)
    ) default_case (
        .done(done_default)
    );

    mac_array_case #(
        .LANES(2),
        .RNG_SEED(32'h2468_ace1)
    ) alternate_case (
        .done(done_alternate)
    );

    initial begin
        wait (done_default && done_alternate);
        $display("PASS tb_mac_array: LANES=4 and LANES=2 cases completed");
        $finish;
    end

    // Twenty milliseconds is ample for the directed, randomized, and 131072-step
    // overflow tests, while still making a stuck test fail promptly.
    initial begin
        #20_000_000;
        $display("FAIL tb_mac_array: simulation timeout");
        $fatal(1, "simulation timeout");
    end

endmodule
