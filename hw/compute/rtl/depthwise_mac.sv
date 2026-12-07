// Serial 3x3 depthwise convolution MAC.
//
// The input window and weights are row-major packed vectors. Tap 0 is in
// bits [7:0], tap 1 in [15:8], and tap 8 in [71:64]. Every byte is interpreted
// as signed INT8 and is sent to the existing mac_unit, one tap per clock.
//
// Timing after an accepted start:
//   acceptance edge: capture inputs and synchronously clear the primitive
//   next 9 edges:    accumulate taps 0 through 8
//   following edge:  capture the primitive's registered final sum and assert
//                   done. Thus done is visible 10 rising edges after accept.
//
// start_ready is high in IDLE and in the one-cycle DONE state. A new operation
// may therefore be accepted on the edge following a completion indication.
// It is low while the current operation is processing. done is a one-cycle
// pulse, not a ready/valid output handshake. result holds its last completed
// value until another operation completes or reset/clear is sampled.
//
// clear aborts an operation, clears the primitive and result, and returns the
// controller to IDLE. The 9-product INT8 sum is far inside signed 32-bit range;
// the primitive's modulo-2^32 behavior is nevertheless preserved.
module depthwise_mac (
    input  logic                  clk,
    input  logic                  rst_n,
    input  logic                  clear,
    input  logic                  start_valid,
    input  logic [71:0]           window,
    input  logic [71:0]           weights,

    output wire                   start_ready,
    output logic                  done,
    output logic signed [31:0]    result
);

    typedef enum logic [1:0] {
        ST_IDLE,
        ST_MAC,
        ST_WAIT_RESULT,
        ST_DONE
    } state_t;

    state_t state;
    logic [3:0] tap_index;
    logic [71:0] window_latched;
    logic [71:0] weights_latched;

    wire start_accept;
    wire mac_enable;
    wire mac_clear;
    wire signed [7:0] mac_activation;
    wire signed [7:0] mac_weight;
    wire signed [31:0] mac_result;
    wire mac_valid;

    assign start_ready = rst_n && !clear &&
                         ((state == ST_IDLE) || (state == ST_DONE));
    assign start_accept = start_valid && start_ready;

    // The primitive clears on the same edge that the wrapper accepts a new
    // operation. Tap 0 is not enabled until the following clock edge.
    assign mac_clear = clear || start_accept;
    assign mac_enable = (state == ST_MAC);

    assign mac_activation = $signed(window_latched[tap_index*8 +: 8]);
    assign mac_weight     = $signed(weights_latched[tap_index*8 +: 8]);

    mac_unit depthwise_accumulator (
        .clk        (clk),
        .rst_n      (rst_n),
        .clear      (mac_clear),
        .enable     (mac_enable),
        .activation (mac_activation),
        .weight     (mac_weight),
        .result     (mac_result),
        .valid_out  (mac_valid)
    );

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state           <= ST_IDLE;
            tap_index       <= 4'd0;
            window_latched  <= 72'd0;
            weights_latched <= 72'd0;
            result          <= 32'sd0;
            done            <= 1'b0;
        end else if (clear) begin
            state           <= ST_IDLE;
            tap_index       <= 4'd0;
            window_latched  <= 72'd0;
            weights_latched <= 72'd0;
            result          <= 32'sd0;
            done            <= 1'b0;
        end else begin
            // done is a one-cycle pulse. The result register is only changed
            // when the final primitive result has been captured.
            done <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (start_accept) begin
                        window_latched  <= window;
                        weights_latched <= weights;
                        tap_index       <= 4'd0;
                        state           <= ST_MAC;
                    end
                end

                ST_MAC: begin
                    if (tap_index == 4'd8) begin
                        // The primitive updates tap 8 on this same edge.
                        // Wait one more edge to observe its registered valid.
                        state <= ST_WAIT_RESULT;
                    end else begin
                        tap_index <= tap_index + 1'b1;
                    end
                end

                ST_WAIT_RESULT: begin
                    if (mac_valid) begin
                        result <= mac_result;
                        done   <= 1'b1;
                        state  <= ST_DONE;
                    end
                end

                ST_DONE: begin
                    if (start_accept) begin
                        // Ready is high during DONE, allowing a new start on
                        // this edge while the previous result remains stable.
                        window_latched  <= window;
                        weights_latched <= weights;
                        tap_index       <= 4'd0;
                        state           <= ST_MAC;
                    end else begin
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    state     <= ST_IDLE;
                    tap_index <= 4'd0;
                end
            endcase
        end
    end

endmodule
