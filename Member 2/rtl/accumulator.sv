// Signed 32-bit partial-sum accumulator.
//
// One partial sum is accepted on every rising edge where enable is high and
// clear is low. Addition wraps modulo 2^32. Reset and clear are synchronous;
// reset has priority over clear, and clear has priority over enable.
// valid_out is registered with the updated result and is high on each enabled
// result cycle (including consecutive enabled cycles).
module accumulator (
    input  logic                    clk,
    input  logic                    rst_n,
    input  logic                    clear,
    input  logic                    enable,
    input  logic signed [31:0]      partial_sum,
    output logic signed [31:0]      result,
    output logic                    valid_out
);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            result    <= 32'sd0;
            valid_out <= 1'b0;
        end else if (clear) begin
            // Clear wins over enable; the current partial sum is discarded.
            result    <= 32'sd0;
            valid_out <= 1'b0;
        end else if (enable) begin
            // Fixed-width two's-complement addition naturally wraps at 32 bits.
            result    <= result + partial_sum;
            valid_out <= 1'b1;
        end else begin
            // Keep the sum while marking this cycle as invalid.
            valid_out <= 1'b0;
        end
    end

endmodule
