// Runtime-length pointwise convolution for up to four output-channel lanes.
//
// One activation is broadcast to the lanes. Its matching weight vector is
// supplied on the same activation_valid/activation_ready handshake. The
// output-channel lane mask is captured with the transaction at start; masked
// lanes remain zero because the mac_array is cleared at every start.
//
// weights_lanes[i*8 +: 8] is the weight for output lane i for the CURRENT
// input-channel contribution. This local packing contract does not establish
// the upstream weight tensor's channel/output-channel address ordering. The
// scheduler or weight-address generator must provide the correct lane vector.
// Each lane_results[i*32 +: 32] slice is a signed two's-complement result;
// lane_valid pulses for the active output lanes alongside done.
//
// input_channels is captured at start. Its default width is 18 bits, so the
// default interface supports 0..262143 contributions; CHANNEL_COUNT_WIDTH can
// be changed to match the scheduler. LANES must be between 1 and 4.
//
// A completed result is captured one rising edge after the final activation
// handshake, allowing the mac_array's registered sum/valid to settle. done and
// active lane_valid bits pulse together for one cycle. start_ready is high in
// IDLE and DONE, permitting a new transaction on the edge after completion.
// activation_ready is high only while a transaction has remaining contributions.
module pointwise_mac #(
    parameter int LANES = 4,
    parameter int CHANNEL_COUNT_WIDTH = 18
) (
    input  logic                                      clk,
    input  logic                                      rst_n,
    input  logic                                      clear,
    input  logic                                      start_valid,
    input  logic [CHANNEL_COUNT_WIDTH-1:0]            input_channels,
    input  logic                                      activation_valid,
    output wire                                       activation_ready,
    input  logic signed [7:0]                         activation,
    input  logic [LANES*8-1:0]                        weights_lanes,
    input  logic [LANES-1:0]                          lane_mask,

    output wire                                       start_ready,
    output logic                                      done,
    output logic [LANES*32-1:0]                       lane_results,
    output logic [LANES-1:0]                          lane_valid
);

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_ACTIVE,
        ST_WAIT_FINAL,
        ST_ZERO_WAIT,
        ST_DONE
    } state_t;

    state_t state;
    logic [CHANNEL_COUNT_WIDTH-1:0] target_channels;
    logic [CHANNEL_COUNT_WIDTH-1:0] accepted_channels;
    logic [LANES-1:0] transaction_mask;

    wire start_accept;
    wire activation_accept;
    wire array_clear;
    wire array_enable;
    wire [LANES*32-1:0] array_results;
    wire [LANES-1:0] array_valid;

    assign start_ready = rst_n && !clear &&
                         ((state == ST_IDLE) || (state == ST_DONE));
    assign activation_ready = rst_n && !clear && (state == ST_ACTIVE) &&
                              (accepted_channels < target_channels);

    assign start_accept = start_valid && start_ready;
    assign activation_accept = activation_valid && activation_ready;

    // Clear every lane at transaction start. The start edge itself cannot
    // accept an activation because activation_ready is low outside ST_ACTIVE.
    assign array_clear = clear || start_accept;
    assign array_enable = activation_accept;

    mac_array #(.LANES(LANES)) pointwise_lanes (
        .clk          (clk),
        .rst_n        (rst_n),
        .clear        (array_clear),
        .enable       (array_enable),
        .activation   (activation),
        .weight_lanes (weights_lanes),
        .lane_mask    (transaction_mask),
        .lane_results (array_results),
        .lane_valid   (array_valid)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state             <= ST_IDLE;
            target_channels   <= '0;
            accepted_channels <= '0;
            transaction_mask  <= '0;
            done              <= 1'b0;
            lane_results      <= '0;
            lane_valid        <= '0;
        end else if (clear) begin
            state             <= ST_IDLE;
            target_channels   <= '0;
            accepted_channels <= '0;
            transaction_mask  <= '0;
            done              <= 1'b0;
            lane_results      <= '0;
            lane_valid        <= '0;
        end else begin
            done       <= 1'b0;
            lane_valid <= '0;

            case (state)
                ST_IDLE: begin
                    if (start_accept) begin
                        target_channels   <= input_channels;
                        accepted_channels <= '0;
                        transaction_mask  <= lane_mask;
                        if (input_channels == '0)
                            state <= ST_ZERO_WAIT;
                        else
                            state <= ST_ACTIVE;
                    end
                end

                ST_ACTIVE: begin
                    if (activation_accept) begin
                        accepted_channels <= accepted_channels + 1'b1;
                        if (accepted_channels == (target_channels - 1'b1))
                            state <= ST_WAIT_FINAL;
                    end
                end

                ST_WAIT_FINAL: begin
                    // On the first edge after the final activation, the
                    // mac_array's registered results and active lane valids
                    // are visible to this controller. A zero mask satisfies
                    // the subset test and still completes deterministically.
                    if ((array_valid & transaction_mask) == transaction_mask) begin
                        lane_results <= array_results;
                        lane_valid   <= transaction_mask;
                        done         <= 1'b1;
                        state        <= ST_DONE;
                    end
                end

                ST_ZERO_WAIT: begin
                    // The start edge cleared the array. Complete an empty dot
                    // product one cycle later with zero results.
                    lane_results <= '0;
                    lane_valid   <= transaction_mask;
                    done         <= 1'b1;
                    state        <= ST_DONE;
                end

                ST_DONE: begin
                    if (start_accept) begin
                        target_channels   <= input_channels;
                        accepted_channels <= '0;
                        transaction_mask  <= lane_mask;
                        if (input_channels == '0)
                            state <= ST_ZERO_WAIT;
                        else
                            state <= ST_ACTIVE;
                    end else begin
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    state             <= ST_IDLE;
                    target_channels   <= '0;
                    accepted_channels <= '0;
                    transaction_mask  <= '0;
                    lane_results      <= '0;
                    lane_valid        <= '0;
                    done              <= 1'b0;
                end
            endcase
        end
    end

endmodule
