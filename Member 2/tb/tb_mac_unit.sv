`timescale 1ns/1ps

module tb_mac_unit;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic clear = 1'b0;
    logic enable = 1'b0;
    logic signed [7:0] activation = 8'sd0;
    logic signed [7:0] weight = 8'sd0;
    logic signed [31:0] result;
    logic valid_out;

    longint signed model_sum;
    logic signed [31:0] expected_result;
    logic expected_valid;
    integer checks = 0;
    integer i;

    mac_unit dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .clear      (clear),
        .enable     (enable),
        .activation (activation),
        .weight     (weight),
        .result     (result),
        .valid_out  (valid_out)
    );

    always #5 clk = ~clk;

    // Independent reference: calculate each product as a 32-bit integer,
    // accumulate in 64 bits, then retain only the low 32 result bits.
    task automatic model_product(
        input logic signed [7:0] a,
        input logic signed [7:0] b
    );
        integer signed a_integer;
        integer signed b_integer;
        integer signed product_integer;
        begin
            a_integer = a;
            b_integer = b;
            product_integer = a_integer * b_integer;
            model_sum = model_sum + product_integer;
            expected_result = model_sum[31:0];
            expected_valid = 1'b1;
        end
    endtask

    task automatic check_outputs;
        begin
            if ((result !== expected_result) || (valid_out !== expected_valid)) begin
                $display("FAIL tb_mac_unit: result=%0d (0x%08h), valid=%b; expected=%0d (0x%08h), valid=%b at %0t",
                         result, result, valid_out,
                         expected_result, expected_result, expected_valid, $time);
                $fatal(1);
            end
            checks = checks + 1;
        end
    endtask

    task automatic apply_product(
        input logic signed [7:0] a,
        input logic signed [7:0] b
    );
        begin
            @(negedge clk);
            activation = a;
            weight = b;
            clear = 1'b0;
            enable = 1'b1;
            model_product(a, b);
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

        // Directed signed and zero cases, including both INT8 extrema.
        apply_product(8'sd7, 8'sd3);          // positive product
        apply_product(-8'sd7, 8'sd3);          // negative product
        apply_product(8'sd0, 8'sh80);          // zero product with INT8_MIN
        apply_product(8'sd127, 8'sd127);      // largest positive product
        apply_product(8'sh80, 8'sd127);        // most negative product
        apply_product(8'sh80, 8'sh80);          // 16384
        apply_product(8'sd1, -8'sd1);         // -1
        apply_idle();                          // sum holds; valid clears

        // Clear and enable together: clear wins and the product is discarded.
        @(negedge clk);
        activation = 8'sd11;
        weight = 8'sd9;
        clear = 1'b1;
        enable = 1'b1;
        model_sum = 0;
        expected_result = 32'sd0;
        expected_valid = 1'b0;
        @(posedge clk);
        #1;
        check_outputs();

        // The first enabled edge after clear starts from zero.
        apply_product(8'sh80, 8'sh80);

        // Reset is synchronous: asserting it between edges does not change
        // the currently registered result until the next rising edge.
        @(negedge clk);
        rst_n = 1'b0;
        clear = 1'b1;
        enable = 1'b1;
        activation = 8'sd5;
        weight = 8'sd6;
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

        // Exercise 32-bit wraparound using the largest positive INT8 product.
        // 131072 * 16384 = 2^31, which wraps to INT32_MIN.
        for (i = 0; i < 131072; i = i + 1) begin
            @(negedge clk);
            activation = 8'sh80;
            weight = 8'sh80;
            clear = 1'b0;
            enable = 1'b1;
            model_product(8'sh80, 8'sh80);
            @(posedge clk);
            #1;
            check_outputs();
        end

        if (result !== 32'sh80000000) begin
            $display("FAIL tb_mac_unit: overflow endpoint was 0x%08h, expected 0x80000000", result);
            $fatal(1);
        end

        $display("PASS tb_mac_unit (%0d checks)", checks);
        $finish;
    end

endmodule
