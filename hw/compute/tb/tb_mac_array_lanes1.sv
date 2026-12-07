`timescale 1ns/1ps

// Supplemental configuration test for the smallest supported MAC array.
module tb_mac_array_lanes1;

    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic clear = 1'b0;
    logic enable = 1'b0;
    logic signed [7:0] activation = 8'sd0;
    logic [7:0] weight_lanes = 8'd0;
    logic [0:0] lane_mask = 1'b0;
    wire [31:0] lane_results;
    wire [0:0] lane_valid;

    longint signed reference_sum = 0;
    logic signed [31:0] expected_result = 32'sd0;
    logic expected_valid = 1'b0;
    integer checks = 0;

    mac_array #(.LANES(1)) dut (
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

    always #5 clk = ~clk;

    task automatic check_outputs(input integer step_number);
        begin
            if (lane_results !== expected_result || lane_valid[0] !== expected_valid) begin
                $display("FAIL tb_mac_array_lanes1 step=%0d result=%0d (0x%08h) valid=%b expected=%0d (0x%08h) valid=%b at %0t",
                         step_number, lane_results, lane_results, lane_valid[0],
                         expected_result, expected_result, expected_valid, $time);
                $fatal(1);
            end
            checks = checks + 1;
        end
    endtask

    // Drive controls away from the active edge and predict from signed integer
    // operands using a wider mathematical sum, then compare the low 32 bits.
    task automatic apply_step(
        input logic reset_n_in,
        input logic clear_in,
        input logic enable_in,
        input logic mask_in,
        input logic signed [7:0] activation_in,
        input logic signed [7:0] weight_in
    );
        integer signed activation_integer;
        integer signed weight_integer;
        integer signed product_integer;
        begin
            @(negedge clk);
            rst_n = reset_n_in;
            clear = clear_in;
            enable = enable_in;
            lane_mask[0] = mask_in;
            activation = activation_in;
            weight_lanes = weight_in;

            if (!reset_n_in || clear_in) begin
                reference_sum = 64'sd0;
                expected_result = 32'sd0;
                expected_valid = 1'b0;
            end else if (enable_in && mask_in) begin
                activation_integer = $signed(activation_in);
                weight_integer = $signed(weight_in);
                product_integer = activation_integer * weight_integer;
                reference_sum = reference_sum + product_integer;
                expected_result = reference_sum[31:0];
                expected_valid = 1'b1;
            end else begin
                expected_valid = 1'b0;
            end

            @(posedge clk);
            #1;
            check_outputs(checks);
        end
    endtask

    initial begin
        apply_step(1'b0, 1'b1, 1'b1, 1'b1, 8'sd127, 8'sd127);
        apply_step(1'b1, 1'b0, 1'b1, 1'b1, -8'sd128, -8'sd128);
        apply_step(1'b1, 1'b0, 1'b1, 1'b1, 8'sd127, 8'sd127);
        apply_step(1'b1, 1'b0, 1'b0, 1'b1, 8'sd1, 8'sd1);
        apply_step(1'b1, 1'b0, 1'b1, 1'b0, 8'sd127, 8'sd127);
        apply_step(1'b1, 1'b1, 1'b1, 1'b0, -8'sd128, 8'sd127);
        apply_step(1'b1, 1'b0, 1'b1, 1'b1, -8'sd128, 8'sd127);
        apply_step(1'b0, 1'b1, 1'b1, 1'b1, 8'sd5, 8'sd6);

        $display("PASS tb_mac_array_lanes1 (%0d checks)", checks);
        $finish;
    end

endmodule
