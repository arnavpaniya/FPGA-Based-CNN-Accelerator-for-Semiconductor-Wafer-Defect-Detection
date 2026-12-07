`timescale 1ns/1ps

module tb_window_generator;

    localparam int DATA_WIDTH = 8;
    localparam int MAX_WIDTH  = 48;

    logic clk;
    logic rst_n;
    logic clear;
    logic [$clog2(MAX_WIDTH+1)-1:0] img_width;
    logic [3*DATA_WIDTH-1:0] row_out;
    logic row_valid;
    logic row_ready;
    logic [9*DATA_WIDTH-1:0] window_out;
    logic window_valid;
    logic window_ready;

    logic [9*DATA_WIDTH-1:0] expected_windows [0:2047];
    integer expected_count;
    integer expected_index;
    integer simultaneous_count;
    integer scenario_tag;
    integer errors;

    logic stalled_previous_cycle;
    logic [9*DATA_WIDTH-1:0] stalled_data;

    window_generator #(
        .DATA_WIDTH(DATA_WIDTH),
        .MAX_WIDTH(MAX_WIDTH)
    ) dut (
        .clk(clk),
        .rst_n(rst_n),
        .clear(clear),
        .img_width(img_width),
        .row_out(row_out),
        .row_valid(row_valid),
        .row_ready(row_ready),
        .window_out(window_out),
        .window_valid(window_valid),
        .window_ready(window_ready)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task automatic fail(input [8*120-1:0] message);
        begin
            errors = errors + 1;
            $display("FAIL: %0s at time %0t", message, $time);
            $fatal(1, "%0s", message);
        end
    endtask

    // Deterministic byte pattern. The scoreboard treats the values as raw
    // bytes so all signed INT8 bit patterns, including 0x80 and 0xff, are valid.
    function automatic [7:0] pixel_value(
        input integer tag,
        input integer y,
        input integer x
    );
        integer value;
        begin
            value = tag*29 + y*53 + x*11;
            pixel_value = value[7:0];
        end
    endfunction

    task automatic prepare_expected(
        input integer width,
        input integer height,
        input integer tag
    );
        integer y;
        integer x;
        begin
            expected_count = 0;
            expected_index = 0;
            simultaneous_count = 0;

            // Each output row uses three adjacent source rows. The first
            // accepted line-buffer tap corresponds to source row 2.
            for (y = 0; y < height-2; y = y+1) begin
                for (x = 2; x < width; x = x+1) begin
                    expected_windows[expected_count][0*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y,   x-2);
                    expected_windows[expected_count][1*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y,   x-1);
                    expected_windows[expected_count][2*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y,   x);
                    expected_windows[expected_count][3*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y+1, x-2);
                    expected_windows[expected_count][4*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y+1, x-1);
                    expected_windows[expected_count][5*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y+1, x);
                    expected_windows[expected_count][6*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y+2, x-2);
                    expected_windows[expected_count][7*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y+2, x-1);
                    expected_windows[expected_count][8*DATA_WIDTH +: DATA_WIDTH] = pixel_value(tag, y+2, x);
                    expected_count = expected_count + 1;
                end
            end
        end
    endtask

    task automatic check_accepted_output;
        begin
            if (expected_index >= expected_count) begin
                fail("unexpected extra output window");
            end else if (window_out !== expected_windows[expected_index]) begin
                $display("  output index %0d expected=%h actual=%h",
                         expected_index, expected_windows[expected_index], window_out);
                fail("window data, ordering, or row boundary mismatch");
            end else begin
                expected_index = expected_index + 1;
            end
        end
    endtask

    // The monitor samples handshakes before the DUT's nonblocking updates.
    always @(posedge clk) begin
        if (rst_n && !clear) begin
            if (window_valid && window_ready)
                check_accepted_output();

            if (row_valid && row_ready && window_valid && window_ready)
                simultaneous_count = simultaneous_count + 1;

            if (stalled_previous_cycle) begin
                if (window_valid !== 1'b1 || window_out !== stalled_data)
                    fail("window output changed while stalled");
            end

            if (window_valid && !window_ready) begin
                if (row_ready !== 1'b0)
                    fail("row_ready must be low when output buffer is stalled");
                stalled_data = window_out;
                stalled_previous_cycle = 1'b1;
            end else begin
                stalled_previous_cycle = 1'b0;
            end
        end else begin
            stalled_previous_cycle = 1'b0;
        end
    end

    task automatic run_frame(
        input integer width,
        input integer height,
        input integer tag,
        input integer stall_first_output
    );
        integer y;
        integer x;
        integer accepted;
        integer stall_cycle;
        logic [9*DATA_WIDTH-1:0] held_window;
        begin
            if (width < 3 || width > MAX_WIDTH || height < 3)
                fail("testbench frame dimensions are outside the supported range");

            scenario_tag = tag;
            img_width = width;
            prepare_expected(width, height, tag);
            row_valid = 1'b0;
            window_ready = stall_first_output ? 1'b0 : 1'b1;

            for (y = 0; y < height-2; y = y+1) begin
                for (x = 0; x < width; x = x+1) begin
                    @(negedge clk);
                    row_out = {pixel_value(tag, y, x),
                               pixel_value(tag, y+1, x),
                               pixel_value(tag, y+2, x)};
                    row_valid = 1'b1;
                    accepted = 0;

                    // Hold the next tap while the first produced window is
                    // stalled, then release both sides on the same transfer.
                    if (stall_first_output && y == 0 && x == 3) begin
                        if (window_valid !== 1'b1)
                            fail("first window was not valid before the requested stall");
                        held_window = window_out;
                        if (row_ready !== 1'b0)
                            fail("row_ready did not deassert for a full stalled output");

                        for (stall_cycle = 0; stall_cycle < 3; stall_cycle = stall_cycle+1) begin
                            @(posedge clk);
                            #1;
                            if (row_ready !== 1'b0 || row_valid !== 1'b1)
                                fail("input was not held during output backpressure");
                            if (window_valid !== 1'b1 || window_out !== held_window)
                                fail("stalled output was not held stable");
                        end

                        @(negedge clk);
                        window_ready = 1'b1;
                        @(posedge clk);
                        if (row_ready !== 1'b1)
                            fail("row_ready did not permit simultaneous replacement");
                        accepted = 1;
                        #1;
                    end else begin
                        while (!accepted) begin
                            @(posedge clk);
                            if (row_ready) begin
                                accepted = 1;
                                #1;
                            end
                        end
                    end

                    if ((x >= 2) && (window_valid !== 1'b1))
                        fail("window_valid missing after an eligible input tap");
                    if ((x < 2) && (window_valid !== 1'b0))
                        fail("window_valid asserted in one of the first two columns");
                end
            end

            // Stop presenting taps before the next edge and stall the final
            // output so the test also checks stability at frame completion.
            @(negedge clk);
            row_valid = 1'b0;
            window_ready = 1'b0;
            if (window_valid !== 1'b1)
                fail("last horizontal position did not produce a window");
            held_window = window_out;
            for (stall_cycle = 0; stall_cycle < 3; stall_cycle = stall_cycle+1) begin
                @(posedge clk);
                #1;
                if (window_valid !== 1'b1 || window_out !== held_window)
                    fail("final window changed during backpressure");
                if (row_ready !== 1'b0)
                    fail("row_ready was high with a stalled final output");
            end

            @(negedge clk);
            window_ready = 1'b1;
            @(posedge clk);
            #1;
            if (expected_index != expected_count) begin
                $display("  expected %0d windows, observed %0d",
                         expected_count, expected_index);
                fail("frame output count mismatch (missing or duplicate windows)");
            end
            if ((width > 3) && (simultaneous_count == 0))
                fail("no simultaneous output-consume/input-accept case was observed");

            $display("  frame width=%0d height=%0d: PASS (%0d windows, %0d simultaneous transfers)",
                     width, height, expected_count, simultaneous_count);
        end
    endtask

    task automatic create_pending_window(input integer tag);
        integer x;
        integer accepted;
        begin
            img_width = 5;
            window_ready = 1'b0;
            row_valid = 1'b0;
            for (x = 0; x <= 2; x = x+1) begin
                @(negedge clk);
                row_out = {pixel_value(tag, 0, x),
                           pixel_value(tag, 1, x),
                           pixel_value(tag, 2, x)};
                row_valid = 1'b1;
                accepted = 0;
                while (!accepted) begin
                    @(posedge clk);
                    if (row_ready) begin
                        accepted = 1;
                        #1;
                    end
                end
            end
            @(negedge clk);
            row_valid = 1'b0;
            if (window_valid !== 1'b1)
                fail("failed to create pending window for clear/reset test");
        end
    endtask

    integer saved_count;
    integer saved_index;

    initial begin
        rst_n = 1'b0;
        clear = 1'b0;
        img_width = 6'd3;
        row_out = '0;
        row_valid = 1'b0;
        window_ready = 1'b0;
        expected_count = 0;
        expected_index = 0;
        simultaneous_count = 0;
        scenario_tag = 0;
        errors = 0;
        stalled_previous_cycle = 1'b0;
        stalled_data = '0;

        repeat (3) @(posedge clk);
        #1;
        if (window_valid !== 1'b0 || row_ready !== 1'b0)
            fail("synchronous reset did not initialize the interface");

        @(negedge clk);
        rst_n = 1'b1;

        $display("Testing minimum width (3)");
        run_frame(3, 4, 1, 0);

        $display("Testing typical width, row boundaries, and input backpressure");
        run_frame(7, 5, 2, 1);

        $display("Testing maximum width (48)");
        run_frame(48, 4, 3, 0);

        // Clear while a valid output is stalled. Clear must gate ready
        // immediately and discard the held output on the next rising edge.
        expected_count = 0;
        expected_index = 0;
        create_pending_window(4);
        saved_count = expected_count;
        saved_index = expected_index;
        clear = 1'b1;
        #1;
        if (row_ready !== 1'b0)
            fail("clear did not gate row_ready low");
        @(posedge clk);
        #1;
        if (window_valid !== 1'b0)
            fail("clear did not remove a pending output");
        @(negedge clk);
        clear = 1'b0;
        if (saved_count != 0 || saved_index != 0)
            fail("internal testbench scoreboard state was unexpectedly changed");

        $display("Testing frame restart after clear");
        run_frame(5, 4, 5, 0);

        // Assert reset with a pending output to verify reset gating and the
        // active-low synchronous clear timing, then run another clean frame.
        expected_count = 0;
        expected_index = 0;
        create_pending_window(6);
        @(negedge clk);
        rst_n = 1'b0;
        if (row_ready !== 1'b0)
            fail("reset did not gate row_ready low");
        if (window_valid !== 1'b1)
            fail("synchronous reset changed window_valid before a clock edge");
        @(posedge clk);
        #1;
        if (window_valid !== 1'b0)
            fail("synchronous reset did not clear pending output on clock edge");
        @(negedge clk);
        rst_n = 1'b1;

        $display("Testing frame restart after reset");
        run_frame(6, 4, 7, 0);

        if (expected_index != expected_count)
            fail("final scoreboard count mismatch");

        $display("PASS: tb_window_generator completed all checks");
        $finish;
    end

endmodule
