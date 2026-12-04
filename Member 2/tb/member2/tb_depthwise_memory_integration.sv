`timescale 1ns/1ps

// Contract-level integration test:
//   actual Member 1 line_buffer -> actual Member 2 window_generator
//   actual Member 1 weight_buffer -> testbench scheduler weight packer
//   actual Member 2 depthwise_mac
// Member 1 RTL is compiled as a read-only dependency and is not modified.
module tb_depthwise_memory_integration;
    localparam integer IMG_WIDTH = 5;
    localparam integer IMG_HEIGHT = 4;
    localparam integer MAX_WIDTH = 8;
    localparam integer WEIGHT_DEPTH = 256;
    localparam integer WEIGHT_ADDR_WIDTH = 8;
    localparam integer KERNEL_BASE = 247;
    localparam integer WINDOWS_PER_FRAME = (IMG_WIDTH - 2) * (IMG_HEIGHT - 2);
    localparam integer FRAME_COUNT = 2;

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic rst_n = 1'b0;
    logic clear = 1'b0;

    logic signed [7:0] pixel_data = '0;
    logic pixel_valid = 1'b0;
    wire pixel_ready;
    wire [23:0] row_taps;
    wire row_valid;
    wire row_ready;

    wire [71:0] window_data;
    wire window_valid;
    wire window_ready;

    logic weight_wr_en = 1'b0;
    logic [WEIGHT_ADDR_WIDTH-1:0] weight_wr_addr = '0;
    logic signed [7:0] weight_wr_data = '0;
    logic weight_rd_en = 1'b0;
    logic [WEIGHT_ADDR_WIDTH-1:0] weight_rd_addr = '0;
    wire [31:0] weight_rd_data;
    wire weight_rd_valid;

    logic [71:0] assembled_weights = '0;
    wire depthwise_start_ready;
    wire depthwise_done;
    wire signed [31:0] depthwise_result;

    integer active_frame = 0;
    integer window_start_count = 0;
    integer completion_count = 0;
    integer accepted_pixels = 0;
    integer input_stall_cycles = 0;
    integer window_stall_cycles = 0;
    integer weight_read_count = 0;
    integer frame_start_base = 0;
    integer frame_done_base = 0;
    integer i;
    integer r;
    integer c;
    integer timeout_count;
    integer reads_before_invalid;
    integer legal_base;
    integer g;
    integer lane;
    integer tap;
    integer out_row;
    integer out_col;
    integer source_row;
    integer source_col;
    integer sum_ref;
    integer act_ref;
    integer weight_ref;
    logic [31:0] read_word;

    logic signed [7:0] expected_kernel [0:8];
    logic signed [31:0] expected_sum [0:FRAME_COUNT*WINDOWS_PER_FRAME-1];

    line_buffer #(
        .DATA_WIDTH(8),
        .MAX_WIDTH(MAX_WIDTH),
        .KERNEL_SIZE(3)
    ) u_line_buffer (
        .clk(clk),
        .rst_n(rst_n),
        .img_width($clog2(MAX_WIDTH+1)'(IMG_WIDTH)),
        .clear(clear),
        .data_in(pixel_data),
        .data_valid(pixel_valid),
        .data_ready(pixel_ready),
        .row_out(row_taps),
        .row_valid(row_valid),
        .row_ready(row_ready)
    );

    window_generator #(
        .DATA_WIDTH(8),
        .MAX_WIDTH(MAX_WIDTH)
    ) u_window_generator (
        .clk(clk),
        .rst_n(rst_n),
        .clear(clear),
        .img_width($clog2(MAX_WIDTH+1)'(IMG_WIDTH)),
        .row_out(row_taps),
        .row_valid(row_valid),
        .row_ready(row_ready),
        .window_out(window_data),
        .window_valid(window_valid),
        .window_ready(window_ready)
    );

    depthwise_mac u_depthwise_mac (
        .clk(clk),
        .rst_n(rst_n),
        .clear(clear),
        .start_valid(window_valid),
        .window(window_data),
        .weights(assembled_weights),
        .start_ready(depthwise_start_ready),
        .done(depthwise_done),
        .result(depthwise_result)
    );

    assign window_ready = depthwise_start_ready;

    weight_buffer #(
        .DATA_WIDTH(8),
        .DEPTH(WEIGHT_DEPTH),
        .ADDR_WIDTH(WEIGHT_ADDR_WIDTH),
        .NUM_LANES(4)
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

    function automatic signed [7:0] pixel_value(
        input integer frame_index,
        input integer row_index,
        input integer column_index
    );
        integer value;
        begin
            value = (frame_index * 47) + (row_index * 53) + (column_index * 31) - 128;
            pixel_value = value[7:0];
        end
    endfunction

    function automatic signed [7:0] kernel_value(input integer index);
        begin
            case (index)
                0: kernel_value = -8'sd128;
                1: kernel_value =  8'sd127;
                2: kernel_value = -8'sd3;
                3: kernel_value =  8'sd0;
                4: kernel_value =  8'sd5;
                5: kernel_value = -8'sd7;
                6: kernel_value =  8'sd64;
                7: kernel_value = -8'sd1;
                default: kernel_value = 8'sd2;
            endcase
        end
    endfunction

    function automatic signed [31:0] reference_convolution(
        input integer frame_index,
        input integer output_index
    );
        integer base_row;
        integer base_column;
        integer local_tap;
        integer signed activation_int;
        integer signed weight_int;
        integer signed total;
        begin
            base_row = output_index / (IMG_WIDTH - 2);
            base_column = output_index % (IMG_WIDTH - 2);
            total = 0;
            for (local_tap = 0; local_tap < 9; local_tap = local_tap + 1) begin
                activation_int = pixel_value(
                    frame_index,
                    base_row + (local_tap / 3),
                    base_column + (local_tap % 3)
                );
                weight_int = kernel_value(local_tap);
                total = total + (activation_int * weight_int);
            end
            reference_convolution = total;
        end
    endfunction

    task automatic fail(input string message);
        begin
            $display("FAIL: %s at time %0t", message, $time);
            $fatal(1);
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
            @(posedge clk);
            @(negedge clk);
            weight_wr_en = 1'b0;
        end
    endtask

    task automatic read_weight_word(
        input integer address,
        output logic [31:0] data
    );
        begin
            @(negedge clk);
            weight_rd_en = 1'b1;
            weight_rd_addr = address[WEIGHT_ADDR_WIDTH-1:0];
            @(posedge clk);
            #1;
            if (weight_rd_valid !== 1'b1)
                fail("weight_buffer did not return a registered response");
            data = weight_rd_data;
            @(negedge clk);
            weight_rd_en = 1'b0;
        end
    endtask

    task automatic assemble_depthwise_kernel(
        input integer base_address,
        output logic [71:0] packed_weights,
        output integer base_is_legal
    );
        integer group_index;
        integer lane_index;
        integer tap_index;
        integer read_address;
        logic [31:0] lane_word;
        begin
            packed_weights = '0;
            base_is_legal = (base_address >= 0) &&
                            ((base_address + 8) < WEIGHT_DEPTH) &&
                            ((base_address + 8) < (1 << WEIGHT_ADDR_WIDTH));
            if (base_is_legal != 0) begin
                for (group_index = 0; group_index < 3; group_index = group_index + 1) begin
                    read_address = base_address + (4 * group_index);
                    read_weight_word(read_address, lane_word);
                    if ((group_index == 2) && (lane_word[31:8] !== 24'h000000))
                        fail("out-of-range lanes in final partial weight read were not zero");
                    for (lane_index = 0; lane_index < 4; lane_index = lane_index + 1) begin
                        tap_index = (group_index * 4) + lane_index;
                        if (tap_index < 9)
                            packed_weights[tap_index*8 +: 8] = lane_word[lane_index*8 +: 8];
                    end
                end
            end
        end
    endtask

    task automatic pulse_clear;
        begin
            @(negedge clk);
            clear = 1'b1;
            @(posedge clk);
            @(negedge clk);
            clear = 1'b0;
        end
    endtask

    task automatic send_frame(input integer frame_index);
        integer row_index;
        integer column_index;
        integer accepted;
        begin
            active_frame = frame_index;
            for (row_index = 0; row_index < IMG_HEIGHT; row_index = row_index + 1) begin
                for (column_index = 0; column_index < IMG_WIDTH; column_index = column_index + 1) begin
                    @(negedge clk);
                    pixel_valid = 1'b1;
                    pixel_data = pixel_value(frame_index, row_index, column_index);
                    accepted = 0;
                    while (accepted == 0) begin
                        @(posedge clk);
                        if (pixel_valid && pixel_ready)
                            accepted = 1;
                        else
                            input_stall_cycles = input_stall_cycles + 1;
                    end
                end
            end
            @(negedge clk);
            pixel_valid = 1'b0;
        end
    endtask

    // Independent scoreboard for line-buffer handshakes, row-major windows,
    // and one completion for each accepted depthwise window.
    always @(posedge clk) begin
        if (!rst_n) begin
            accepted_pixels = 0;
        end else begin
            if (pixel_valid && pixel_ready)
                accepted_pixels = accepted_pixels + 1;

            if (row_valid && !row_ready)
                window_stall_cycles = window_stall_cycles + 1;

            if (window_valid && window_ready) begin
                if (window_start_count >= FRAME_COUNT * WINDOWS_PER_FRAME)
                    fail("unexpected extra valid convolution window");
                if ((^window_data) === 1'bx)
                    fail("unknown value present in a valid spatial window");
                for (tap = 0; tap < 9; tap = tap + 1) begin
                    if (assembled_weights[tap*8 +: 8] !== expected_kernel[tap])
                        fail("depthwise weight vector changed before start acceptance");
                end

                out_row = (window_start_count % WINDOWS_PER_FRAME) / (IMG_WIDTH - 2);
                out_col = (window_start_count % WINDOWS_PER_FRAME) % (IMG_WIDTH - 2);
                for (tap = 0; tap < 9; tap = tap + 1) begin
                    source_row = out_row + (tap / 3);
                    source_col = out_col + (tap % 3);
                    if (window_data[tap*8 +: 8] !==
                        pixel_value(active_frame, source_row, source_col)) begin
                        fail("row-major window byte/order mismatch");
                    end
                end
                expected_sum[window_start_count] = reference_convolution(
                    active_frame,
                    window_start_count % WINDOWS_PER_FRAME
                );
                window_start_count = window_start_count + 1;
            end
        end
    end

    always @(posedge clk) begin
        if (rst_n && weight_rd_en)
            weight_read_count = weight_read_count + 1;
    end

    always @(negedge clk) begin
        if (rst_n && depthwise_done) begin
            if (completion_count >= window_start_count)
                fail("depthwise completion had no corresponding accepted window");
            if ($signed(depthwise_result) !== expected_sum[completion_count])
                fail("depthwise result differs from independent 32-bit reference");
            completion_count = completion_count + 1;
        end
    end

    initial begin
        expected_kernel[0] = kernel_value(0);
        expected_kernel[1] = kernel_value(1);
        expected_kernel[2] = kernel_value(2);
        expected_kernel[3] = kernel_value(3);
        expected_kernel[4] = kernel_value(4);
        expected_kernel[5] = kernel_value(5);
        expected_kernel[6] = kernel_value(6);
        expected_kernel[7] = kernel_value(7);
        expected_kernel[8] = kernel_value(8);

        repeat (3) @(posedge clk);
        @(negedge clk);
        rst_n = 1'b1;

        for (i = 0; i < 9; i = i + 1)
            write_weight(KERNEL_BASE + i, kernel_value(i));

        reads_before_invalid = weight_read_count;
        assemble_depthwise_kernel(WEIGHT_DEPTH - 8, assembled_weights, legal_base);
        if (legal_base !== 0)
            fail("kernel base crossing the buffer boundary was not rejected");
        if (weight_read_count != reads_before_invalid)
            fail("illegal depthwise base issued one or more memory reads");

        assemble_depthwise_kernel(KERNEL_BASE, assembled_weights, legal_base);
        if (legal_base !== 1)
            fail("valid depthwise kernel base was rejected");
        if (weight_read_count != 3)
            fail("depthwise kernel assembly did not perform exactly three reads");

        for (i = 0; i < 9; i = i + 1) begin
            if (assembled_weights[i*8 +: 8] !== expected_kernel[i])
                fail("assembled depthwise tap weight order is incorrect");
        end

        // The third read starts at the final legal address. Only lane zero
        // belongs to the kernel; the three addresses beyond DEPTH must be 0.
        if (assembled_weights[71:64] !== expected_kernel[8])
            fail("last partial depthwise weight read selected the wrong lane");

        for (r = 0; r < FRAME_COUNT; r = r + 1) begin
            frame_start_base = window_start_count;
            frame_done_base = completion_count;
            if (r != 0)
                pulse_clear();
            send_frame(r);

            timeout_count = 0;
            while ((completion_count - frame_done_base) < WINDOWS_PER_FRAME &&
                   timeout_count < 3000) begin
                @(negedge clk);
                timeout_count = timeout_count + 1;
            end
            if ((completion_count - frame_done_base) != WINDOWS_PER_FRAME)
                fail("watchdog: frame did not produce every depthwise completion");
            if ((window_start_count - frame_start_base) != WINDOWS_PER_FRAME)
                fail("frame produced an incorrect number of valid windows");
        end

        repeat (3) @(negedge clk);
        if (window_valid !== 1'b0 || row_valid !== 1'b0)
            fail("stale line-buffer/window valid remained after frame drain");
        if (accepted_pixels != FRAME_COUNT * IMG_WIDTH * IMG_HEIGHT)
            fail("not all input pixels were accepted exactly once");
        if (completion_count != FRAME_COUNT * WINDOWS_PER_FRAME)
            fail("accepted-window/completion accounting mismatch");

        $display("PASS: actual line_buffer -> window_generator -> depthwise_mac, frames=%0d windows=%0d weight_reads=%0d input_stalls=%0d tap_stalls=%0d",
                 FRAME_COUNT, completion_count, weight_read_count,
                 input_stall_cycles, window_stall_cycles);
        $finish;
    end

    initial begin
        #200000;
        fail("global watchdog expired");
    end
endmodule
