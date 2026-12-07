// Parallel independent-lane array built from the existing mac_unit primitive.
//
// All lanes share activation, reset, and clear. Each lane has its own weight,
// enable (global enable AND lane_mask), running sum, and valid output. An
// inactive lane receives enable=0, so the mac_unit holds its sum and clears
// valid_out for that cycle. Reset and clear priority and 32-bit wraparound are
// inherited directly from mac_unit.
//
// Packing: lane 0 occupies the lowest bits. Lane i's weight is
// weight_lanes[i*8 +: 8], and its result is lane_results[i*32 +: 32].
// LANES must be a positive value. Each lane accepts one MAC operation on a
// rising edge when enable and its lane_mask bit are both high; the registered
// lane_valid bit corresponds to the result updated on that edge.
module mac_array #(
    parameter int LANES = 4
) (
    input  logic                         clk,
    input  logic                         rst_n,
    input  logic                         clear,
    input  logic                         enable,
    input  logic signed [7:0]            activation,
    input  logic [LANES*8-1:0]           weight_lanes,
    input  logic [LANES-1:0]             lane_mask,

    output wire [LANES*32-1:0]           lane_results,
    output wire [LANES-1:0]              lane_valid
);

    genvar lane;
    generate
        for (lane = 0; lane < LANES; lane = lane + 1) begin : gen_lane
            wire lane_enable;
            wire signed [7:0] lane_weight;

            assign lane_enable = enable && lane_mask[lane];
            assign lane_weight = $signed(weight_lanes[lane*8 +: 8]);

            mac_unit lane_mac (
                .clk        (clk),
                .rst_n      (rst_n),
                .clear      (clear),
                .enable     (lane_enable),
                .activation (activation),
                .weight     (lane_weight),
                .result     (lane_results[lane*32 +: 32]),
                .valid_out  (lane_valid[lane])
            );
        end
    endgenerate

endmodule
