`timescale 1ns/1ps

module tb_accumulator;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic clear = 1'b0;
    logic enable = 1'b0;
    logic signed [31:0] partial_sum = 32'sd0;
    logic signed [31:0] result;
    logic valid_out;

    longint signed model_sum;
    logic signed [31:0] expected_result;
    logic expected_valid;
    integer checks = 0;

    accumulator dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .clear       (clear),
        .enable      (enable),
        .partial_sum (partial_sum),
        .result      (result),
        .valid_out   (valid_out)
    );

    always #5 clk = ~clk;

    // Independent reference: keep the mathematical sum in 64 bits and use
    // the low 32 bits as the expected two's-complement wrapped result.
    task automatic model_add(input logic signed [31:0] value);
        begin
            model_sum = model_sum + value;
            expected_result = model_sum[31:0];
            expected_valid = 1'b1;
        end
    endtask

    task automatic check_outputs;
        begin
            if ((result !== expected_result) || (valid_out !== expected_valid)) begin
                $display("FAIL tb_accumulator: result=%0d (0x%08h), valid=%b; expected=%0d (0x%08h), valid=%b at %0t",
                         result, result, valid_out,
                         expected_result, expected_result, expected_valid, $time);
                $fatal(1);
            end
            checks = checks + 1;
        end
    endtask

    task automatic apply_partial(input logic signed [31:0] value);
        begin
            @(negedge clk);
            partial_sum = value;
            clear = 1'b0;
            enable = 1'b1;
            model_add(value);
            @(posedge clk);
            #1;
            check_outputs();
        end
    endtask

    task automatic apply_idle;
        begin
            @(negedge clk);
            enable = 1'b0;
            clear = 1'b0;
            expected_valid = 1'b0;
            @(posedge clk);
            #1;
            check_outputs();
        end
    endtask

    initial begin
        model_sum = 0;
        expected_result = 32'sd0;
        expected_valid = 1'b0;

        // Synchronous reset initializes the result and valid flag.
        repeat (2) begin
            @(posedge clk);
            #1;
            check_outputs();
        end
        @(negedge clk);
        rst_n = 1'b1;

        // Positive, negative, zero, and boundary partial sums.
        apply_partial(32'sd1000);
        apply_partial(-32'sd400);
        apply_partial(32'sd0);
        apply_partial(32'sh7fffffff);
        apply_partial(-32'sh7fffffff);
        apply_partial(32'sh80000000);        // INT32_MIN as a partial-sum input
        apply_idle();

        // Clear and enable together: clear wins and the partial is discarded.
        @(negedge clk);
        partial_sum = 32'sd1234;
        clear = 1'b1;
        enable = 1'b1;
        model_sum = 0;
        expected_result = 32'sd0;
        expected_valid = 1'b0;
        @(posedge clk);
        #1;
        check_outputs();

        // Explicit wraparound in both directions: INT32_MAX + 1 = INT32_MIN,
        // then INT32_MIN - 1 = INT32_MAX in 32-bit two's-complement arithmetic.
        apply_partial(32'sh7fffffff);
        apply_partial(32'sd1);
        apply_partial(-32'sd1);

        // Reset is synchronous and has priority over both clear and enable.
        @(negedge clk);
        rst_n = 1'b0;
        clear = 1'b1;
        enable = 1'b1;
        partial_sum = 32'sd77;
        #1;
        expected_result = model_sum[31:0];
        expected_valid = 1'b1;
        check_outputs();
        @(posedge clk);
        #1;
        model_sum = 0;
        expected_result = 32'sd0;
        expected_valid = 1'b0;
        check_outputs();

        @(negedge clk);
        rst_n = 1'b1;
        clear = 1'b0;
        enable = 1'b0;
        @(posedge clk);
        #1;
        check_outputs();

        $display("PASS tb_accumulator (%0d checks)", checks);
        $finish;
    end

endmodule
