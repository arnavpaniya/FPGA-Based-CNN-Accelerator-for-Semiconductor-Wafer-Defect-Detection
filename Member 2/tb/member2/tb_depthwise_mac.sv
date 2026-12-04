`timescale 1ns/1ps

module tb_depthwise_mac;

    logic clk;
    logic rst_n;
    logic clear;
    logic start_valid;
    logic [71:0] window;
    logic [71:0] weights;
    wire start_ready;
    wire done;
    wire signed [31:0] result;

    integer cycle_count;
    integer accepted_count;
    integer completion_count;
    integer abort_count;
    integer busy_attempt_count;
    integer random_count;
    integer directed_transaction_count;

    wire primitive_wrap_done;

    logic pending_operation;
    integer completion_due_cycle;
    logic signed [31:0] pending_reference;
    logic signed [31:0] reference_result;
    logic expected_done;
    logic model_initialized;

    depthwise_mac dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .clear       (clear),
        .start_valid (start_valid),
        .window      (window),
        .weights     (weights),
        .start_ready (start_ready),
        .done        (done),
        .result      (result)
    );

    depthwise_mac_wrap_probe primitive_wrap_check (
        .done(primitive_wrap_done)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    function automatic [71:0] pack9(
        input integer tap0,
        input integer tap1,
        input integer tap2,
        input integer tap3,
        input integer tap4,
        input integer tap5,
        input integer tap6,
        input integer tap7,
        input integer tap8
    );
        begin
            pack9 = {tap8[7:0], tap7[7:0], tap6[7:0],
                     tap5[7:0], tap4[7:0], tap3[7:0],
                     tap2[7:0], tap1[7:0], tap0[7:0]};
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

    // Independent software-style reference. It sign-interprets each byte,
    // sums in 64 bits, and returns the low 32 bits.
    function automatic [31:0] reference_convolution(
        input logic [71:0] pixels,
        input logic [71:0] kernel_weights
    );
        integer tap;
        integer signed pixel_integer;
        integer signed weight_integer;
        integer signed product_integer;
        longint signed sum;
        begin
            sum = 64'sd0;
            for (tap = 0; tap < 9; tap = tap + 1) begin
                pixel_integer = $signed(pixels[tap*8 +: 8]);
                weight_integer = $signed(kernel_weights[tap*8 +: 8]);
                product_integer = pixel_integer * weight_integer;
                sum = sum + product_integer;
            end
            reference_convolution = sum[31:0];
        end
    endfunction

    task automatic fail(input [8*120-1:0] message);
        begin
            $display("FAIL tb_depthwise_mac at cycle %0d time %0t: %0s",
                     cycle_count, $time, message);
            $fatal(1, "%0s", message);
        end
    endtask

    // Track accepted transactions and require exactly one done pulse at the
    // known wrapper latency: ten sampled rising edges after start acceptance.
    // The model never uses DUT result/done to compute an expected value.
    always @(posedge clk) begin
        cycle_count = cycle_count + 1;

        if (!rst_n || clear) begin
            if (pending_operation)
                abort_count = abort_count + 1;
            pending_operation = 1'b0;
            expected_done = 1'b0;
            reference_result = 32'sd0;
        end else begin
            expected_done = 1'b0;

            if (pending_operation && (cycle_count == completion_due_cycle)) begin
                pending_operation = 1'b0;
                reference_result = pending_reference;
                expected_done = 1'b1;
                completion_count = completion_count + 1;
            end

            if (start_valid && start_ready) begin
                if (pending_operation)
                    fail("start was accepted while another operation was busy");
                pending_operation = 1'b1;
                completion_due_cycle = cycle_count + 10;
                pending_reference = reference_convolution(window, weights);
                accepted_count = accepted_count + 1;
            end
        end

        #1;
        if (done !== expected_done)
            fail("done pulse was early, late, missing, or spurious");
        if (result !== reference_result)
            fail("result differs from independent reference model");
        if (start_ready !== (rst_n && !clear && !pending_operation))
            fail("start_ready does not match idle/busy/completion contract");
        if ((^result) === 1'bx)
            fail("result contains X/Z after a sampled reset edge");
        model_initialized = 1'b1;
    end

    task automatic send_start(
        input logic [71:0] pixels,
        input logic [71:0] kernel_weights
    );
        integer wait_cycles;
        begin
            @(negedge clk);
            wait_cycles = 0;
            while (start_ready !== 1'b1) begin
                @(negedge clk);
                wait_cycles = wait_cycles + 1;
                if (wait_cycles > 20)
                    fail("timed out waiting for start_ready");
            end

            window = pixels;
            weights = kernel_weights;
            start_valid = 1'b1;
            @(posedge clk);
            if (start_ready !== 1'b1)
                fail("start_ready dropped on the transaction acceptance edge");
            @(negedge clk);
            start_valid = 1'b0;
        end
    endtask

    task automatic wait_for_done;
        integer wait_cycles;
        begin
            wait_cycles = 0;
            while (done !== 1'b1) begin
                @(negedge clk);
                wait_cycles = wait_cycles + 1;
                if (wait_cycles > 20)
                    fail("timed out waiting for done");
            end
        end
    endtask

    task automatic check_hold(input logic [31:0] expected_value);
        integer hold_cycle;
        begin
            for (hold_cycle = 0; hold_cycle < 2; hold_cycle = hold_cycle + 1) begin
                @(negedge clk);
                if (done !== 1'b0 || result !== expected_value)
                    fail("result did not hold after the done pulse");
            end
        end
    endtask

    task automatic transact_known(
        input logic [71:0] pixels,
        input logic [71:0] kernel_weights,
        input logic [31:0] expected_value
    );
        begin
            send_start(pixels, kernel_weights);
            wait_for_done();
            if (result !== expected_value) begin
                $display("  expected=0x%08h actual=0x%08h", expected_value, result);
                fail("known-answer convolution mismatch");
            end
            check_hold(expected_value);
        end
    endtask

    task automatic busy_rejection_test;
        integer accept_count_before;
        begin
            accept_count_before = accepted_count;
            send_start(pack9(1,2,3,4,5,6,7,8,9), pack9(1,1,1,1,1,1,1,1,1));

            // send_start returns at the negedge after the accepted edge. Offer
            // another transaction for one busy cycle, then withdraw it before
            // ready can rise so it must not be accepted later.
            if (start_ready !== 1'b0)
                fail("start_ready was not low while the MAC was busy");
            window = pack9(9,8,7,6,5,4,3,2,1);
            weights = pack9(8,7,6,5,4,3,2,1,0);
            start_valid = 1'b1;
            @(posedge clk);
            if (start_ready !== 1'b0)
                fail("busy operation incorrectly advertised ready");
            @(negedge clk);
            start_valid = 1'b0;
            busy_attempt_count = busy_attempt_count + 1;

            wait_for_done();
            if (accepted_count != accept_count_before + 1)
                fail("busy start attempt was accepted");
            check_hold(32'd45);
        end
    endtask

    task automatic immediate_restart_test;
        logic [31:0] second_expected;
        begin
            send_start(pack9(1,2,3,4,5,6,7,8,9), pack9(1,1,1,1,1,1,1,1,1));
            wait_for_done();
            if (done !== 1'b1 || start_ready !== 1'b1)
                fail("completion state did not permit an immediate new start");

            // wait_for_done returns on the negedge during the completion
            // cycle. Assert valid now; the following rising edge must accept
            // this transaction directly from ST_DONE.
            window = pack9(1,-2,3,-4,5,-6,7,-8,9);
            weights = pack9(-1,2,-3,4,-5,6,-7,8,-9);
            second_expected = reference_convolution(window, weights);
            start_valid = 1'b1;
            @(posedge clk);
            if (start_ready !== 1'b1)
                fail("immediate restart was not accepted in the completion state");
            @(negedge clk);
            start_valid = 1'b0;
            wait_for_done();
            if (result !== second_expected)
                fail("immediate transaction result mismatch");
            check_hold(second_expected);
        end
    endtask

    task automatic idle_clear_test;
        logic [31:0] held_value;
        begin
            held_value = result;
            @(negedge clk);
            clear = 1'b1;
            #1;
            if (start_ready !== 1'b0)
                fail("clear did not gate start_ready while idle");
            if (result !== held_value)
                fail("synchronous clear changed result before a rising edge");
            @(posedge clk);
            #2;
            if (result !== 32'sd0 || done !== 1'b0)
                fail("clear while idle did not clear result/done");
            @(negedge clk);
            clear = 1'b0;
        end
    endtask

    task automatic idle_reset_test;
        logic [31:0] held_value;
        begin
            held_value = result;
            @(negedge clk);
            rst_n = 1'b0;
            #1;
            if (start_ready !== 1'b0)
                fail("reset did not gate start_ready while idle");
            if (result !== held_value)
                fail("synchronous reset changed result before a rising edge");
            @(posedge clk);
            #2;
            if (result !== 32'sd0 || done !== 1'b0)
                fail("reset while idle did not clear result/done");
            @(negedge clk);
            rst_n = 1'b1;
            @(posedge clk);
            #2;
        end
    endtask

    task automatic abort_with_clear;
        integer idle_cycle;
        begin
            send_start(pack9(1,2,3,4,5,6,7,8,9), pack9(9,8,7,6,5,4,3,2,1));
            repeat (3) @(negedge clk);
            clear = 1'b1;
            start_valid = 1'b0;
            #1;
            if (start_ready !== 1'b0)
                fail("clear did not gate ready during an in-flight operation");
            @(posedge clk);
            #2;
            if (done !== 1'b0 || result !== 32'sd0)
                fail("clear did not abort processing and clear its result");
            @(negedge clk);
            clear = 1'b0;
            for (idle_cycle = 0; idle_cycle < 12; idle_cycle = idle_cycle + 1) begin
                @(negedge clk);
                if (done !== 1'b0)
                    fail("aborted operation generated a delayed done pulse");
            end
        end
    endtask

    task automatic abort_with_reset;
        logic [31:0] held_value;
        integer idle_cycle;
        begin
            send_start(pack9(9,8,7,6,5,4,3,2,1), pack9(1,2,3,4,5,6,7,8,9));
            repeat (3) @(negedge clk);
            held_value = result;
            rst_n = 1'b0;
            start_valid = 1'b0;
            #1;
            if (start_ready !== 1'b0)
                fail("reset did not gate ready during an in-flight operation");
            if (result !== held_value)
                fail("synchronous reset changed in-flight result before clock edge");
            @(posedge clk);
            #2;
            if (done !== 1'b0 || result !== 32'sd0)
                fail("reset did not abort processing and clear the result");
            @(negedge clk);
            rst_n = 1'b1;
            for (idle_cycle = 0; idle_cycle < 12; idle_cycle = idle_cycle + 1) begin
                @(negedge clk);
                if (done !== 1'b0)
                    fail("reset-aborted operation generated a delayed done pulse");
            end
        end
    endtask

    task automatic run_random_transactions(
        input integer transaction_count,
        input logic [31:0] seed
    );
        integer transaction_index;
        integer tap;
        logic [31:0] random_state;
        logic [71:0] random_window;
        logic [71:0] random_weights;
        begin
            random_state = seed;
            for (transaction_index = 0; transaction_index < transaction_count;
                 transaction_index = transaction_index + 1) begin
                random_window = 72'd0;
                random_weights = 72'd0;
                for (tap = 0; tap < 9; tap = tap + 1) begin
                    random_state = xorshift32(random_state);
                    random_window[tap*8 +: 8] = random_state[7:0];
                    random_state = xorshift32(random_state);
                    random_weights[tap*8 +: 8] = random_state[7:0];
                end
                send_start(random_window, random_weights);
                wait_for_done();
            end
            random_count = transaction_count;
        end
    endtask

    integer tap_index;
    logic [71:0] directed_window;
    logic [71:0] one_hot_weights;
    logic [31:0] random_seed;
    integer start_count_at_end;
    integer completion_count_at_end;

    initial begin
        rst_n = 1'b0;
        clear = 1'b0;
        start_valid = 1'b0;
        window = 72'd0;
        weights = 72'd0;
        cycle_count = 0;
        accepted_count = 0;
        completion_count = 0;
        abort_count = 0;
        busy_attempt_count = 0;
        random_count = 0;
        directed_transaction_count = 0;
        pending_operation = 1'b0;
        completion_due_cycle = 0;
        pending_reference = 32'sd0;
        reference_result = 32'sd0;
        expected_done = 1'b0;
        model_initialized = 1'b0;
        random_seed = 32'h51a7_c0de;

        // Reset while idle, then verify synchronous release.
        repeat (2) begin
            @(posedge clk);
            #2;
            if (start_ready !== 1'b0 || done !== 1'b0 || result !== 32'sd0)
                fail("initial reset state mismatch");
        end
        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        #2;
        if (start_ready !== 1'b1)
            fail("controller did not become ready after reset");

        $display("Directed known-answer and tap-order tests");
        transact_known(pack9(0,0,0,0,0,0,0,0,0),
                       pack9(0,0,0,0,0,0,0,0,0), 32'd0);
        transact_known(pack9(1,2,3,4,5,6,7,8,9),
                       pack9(1,1,1,1,1,1,1,1,1), 32'd45);
        transact_known(pack9(1,2,3,4,5,6,7,8,9),
                       pack9(1,2,3,4,5,6,7,8,9), 32'd285);
        transact_known(pack9(-1,-1,-1,-1,-1,-1,-1,-1,-1),
                       pack9(1,1,1,1,1,1,1,1,1), -32'sd9);
        transact_known(pack9(1,-2,3,-4,5,-6,7,-8,9),
                       pack9(-1,2,-3,4,-5,6,-7,8,-9), -32'sd285);
        transact_known(pack9(-128,-128,-128,-128,-128,-128,-128,-128,-128),
                       pack9(-128,-128,-128,-128,-128,-128,-128,-128,-128), 32'd147456);
        transact_known(pack9(127,127,127,127,127,127,127,127,127),
                       pack9(127,127,127,127,127,127,127,127,127), 32'd145161);
        transact_known(pack9(-128,-128,-128,-128,-128,-128,-128,-128,-128),
                       pack9(127,127,127,127,127,127,127,127,127), -32'sd146304);
        transact_known(pack9(-128,127,-1,0,1,-2,2,-127,64),
                       pack9(0,-128,127,1,-1,2,-2,127,-64),
                       reference_convolution(pack9(-128,127,-1,0,1,-2,2,-127,64),
                                             pack9(0,-128,127,1,-1,2,-2,127,-64)));

        // One-hot kernels prove all nine row-major tap positions are used in
        // the specified byte order, not merely summed as an unordered set.
        directed_window = pack9(1,2,3,4,5,6,7,8,9);
        for (tap_index = 0; tap_index < 9; tap_index = tap_index + 1) begin
            one_hot_weights = 72'd0;
            one_hot_weights[tap_index*8 +: 8] = 8'd1;
            transact_known(directed_window, one_hot_weights, tap_index + 1);
        end

        $display("Busy rejection, immediate restart, clear/reset abort tests");
        busy_rejection_test();
        immediate_restart_test();
        idle_clear_test();
        transact_known(pack9(2,2,2,2,2,2,2,2,2),
                       pack9(1,1,1,1,1,1,1,1,1), 32'd18);
        idle_reset_test();
        abort_with_clear();
        transact_known(pack9(3,3,3,3,3,3,3,3,3),
                       pack9(2,2,2,2,2,2,2,2,2), 32'd54);
        abort_with_reset();

        directed_transaction_count = accepted_count;

        $display("Randomized transactions seed=0x%08h count=128", random_seed);
        run_random_transactions(128, random_seed);

        repeat (3) @(negedge clk);
        if (pending_operation || done !== 1'b0)
            fail("test ended with a pending or spurious completion");

        start_count_at_end = accepted_count;
        completion_count_at_end = completion_count;
        if (start_count_at_end != completion_count_at_end + abort_count)
            fail("accepted operations do not equal completed plus aborted operations");
        if (busy_attempt_count != 1)
            fail("busy behavior test was not executed exactly once");

        $display("PASS depthwise_mac: directed accepted transactions=%0d randomized=%0d seed=0x%08h",
                 directed_transaction_count, random_count, random_seed);
        $display("PASS depthwise_mac: accepted=%0d completed=%0d aborted=%0d",
                 accepted_count, completion_count, abort_count);
        wait (primitive_wrap_done === 1'b1);
        $display("PASS tb_depthwise_mac: wrapper tests and primitive wrap regression completed");
        $finish;
    end

    initial begin
        #20_000_000;
        $display("FAIL tb_depthwise_mac: watchdog timeout");
        $fatal(1, "watchdog timeout");
    end

endmodule

// An INT8 nine-tap dot product cannot overflow signed 32-bit arithmetic:
// 9*16384 = 147456 and 9*(-16256) = -146304. This separate check exercises
// the existing primitive's modulo-2^32 accumulator behavior without changing
// the depthwise module's required clear-at-start transaction semantics.
module depthwise_mac_wrap_probe(output logic done);

    logic clk;
    logic rst_n;
    logic clear;
    logic enable;
    logic signed [7:0] activation;
    logic signed [7:0] weight;
    wire signed [31:0] result;
    wire valid_out;

    longint signed reference_sum;
    logic [31:0] expected_low_bits;
    integer operation;

    mac_unit primitive_under_test (
        .clk        (clk),
        .rst_n      (rst_n),
        .clear      (clear),
        .enable     (enable),
        .activation (activation),
        .weight     (weight),
        .result     (result),
        .valid_out  (valid_out)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    initial begin
        done = 1'b0;
        rst_n = 1'b0;
        clear = 1'b0;
        enable = 1'b0;
        activation = 8'sd0;
        weight = 8'sd0;
        reference_sum = 64'sd0;
        expected_low_bits = 32'd0;

        repeat (2) begin
            @(posedge clk);
            #1;
            if (result !== 32'sd0 || valid_out !== 1'b0)
                $fatal(1, "primitive reset regression failed");
        end

        @(negedge clk);
        rst_n = 1'b1;
        clear = 1'b1;
        enable = 1'b1;
        activation = -8'sd128;
        weight = -8'sd128;
        @(posedge clk);
        #1;
        if (result !== 32'sd0 || valid_out !== 1'b0)
            $fatal(1, "primitive clear priority regression failed");

        @(negedge clk);
        clear = 1'b0;
        enable = 1'b1;
        for (operation = 0; operation < 131072; operation = operation + 1) begin
            @(posedge clk);
            reference_sum = reference_sum + 64'sd16384;
            expected_low_bits = reference_sum[31:0];
            #1;
            if (result !== expected_low_bits || valid_out !== 1'b1) begin
                $display("primitive wrap check op=%0d result=%08h expected=%08h valid=%b",
                         operation, result, expected_low_bits, valid_out);
                $fatal(1, "primitive modulo-2^32 regression failed");
            end
        end

        if (result !== 32'h8000_0000)
            $fatal(1, "primitive did not wrap at 2^31 as expected");

        $display("PASS primitive wrap regression: 131072 products -> 0x80000000");
        done = 1'b1;
    end

endmodule

