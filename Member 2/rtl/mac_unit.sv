// Signed INT8 multiply-accumulate unit.
//
// One input pair is accepted on every rising edge where enable is high and
// clear is low. The signed 16-bit product is sign-extended before it is added
// to the signed 32-bit result. Overflow wraps modulo 2^32.
//
// Reset and clear are synchronous and have priority over enable. valid_out is
// registered with the result: it is high after an enabled edge and low after
// a disabled, clear, or reset edge. Consecutive enabled edges keep valid_out
// high for consecutive result cycles.
module mac_unit (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    clear,
    input  logic                    enable,
    input  logic signed [7:0]       activation,
    input  logic signed [7:0]       weight,
    output logic signed [31:0]       result,
    output logic                    valid_out
);

    logic signed [15:0] activation_extended;
    logic signed [15:0] weight_extended;
    logic signed [15:0] product;
    logic signed [31:0] product_extended;

    // Sign-extend the 8-bit operands before multiplying. The product of two
    // signed INT8 values is in [-16256, 16384], which fits in 16 signed bits.
    always_comb begin
        activation_extended = {{8{activation[7]}}, activation};
        weight_extended     = {{8{weight[7]}}, weight};
        product             = activation_extended * weight_extended;
        product_extended    = {{16{product[15]}}, product};
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            result    <= 32'sd0;
            valid_out <= 1'b0;
        end else if (clear) begin
            // Clear wins over enable; the current input pair is discarded.
            result    <= 32'sd0;
            valid_out <= 1'b0;
        end else if (enable) begin
            // Fixed-width two's-complement addition naturally wraps at 32 bits.
            result    <= result + product_extended;
            valid_out <= 1'b1;
        end else begin
            // Keep the accumulated value while marking this cycle as invalid.
            valid_out <= 1'b0;
        end
    end

endmodule
