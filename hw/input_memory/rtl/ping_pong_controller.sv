// Module: ping_pong_controller
// Description: Sequences the feature-map buffer roles across the layers of one inference.
//
//   Sequence:
//     IDLE    --load_done-->  (pulse swap)  READY    The loaded image sits in the
//                                                     source bank after this swap.
//     READY   --start-->      (pulse layer_start)  RUN   layer 0 begins.
//     RUN     --layer_done--> (pulse swap)  LAUNCH   or FINISH on the last layer.
//     LAUNCH                  (pulse layer_start)  RUN   next layer.
//     FINISH                  (pulse inference_done)  IDLE
//
//   `swap` goes to bram_controller.ping_pong_swap and `layer_start` goes to
//   bram_controller.layer_start and the compute engine. `layer_done` from a layer
//   that is not running sets `error`. `src_bank` / `dst_bank` mirror the
//   bram_controller bank state, for monitoring and testing.

module ping_pong_controller #(
    parameter int NUM_LAYERS = 4
) (
    input  logic clk,
    input  logic rst_n,

    input  logic load_done,       // input image has been written to the buffer
    input  logic start,           // begin layer execution
    input  logic layer_done,      // current layer has finished writing its output

    output logic swap,            // pulse: toggle bram_controller bank roles
    output logic layer_start,     // pulse: start the next layer
    output logic [((NUM_LAYERS > 1) ? $clog2(NUM_LAYERS) : 1)-1:0] layer_idx,
    output logic src_bank,        // bank the current layer reads from
    output logic dst_bank,        // bank the current layer writes to
    output logic inference_done,  // pulse after the last layer
    output logic error            // layer_done received outside a running layer
);

    localparam int LW = (NUM_LAYERS > 1) ? $clog2(NUM_LAYERS) : 1;

    typedef enum logic [2:0] {IDLE, READY, LAUNCH, RUN, FINISH} state_t;

    state_t      state;
    logic        bank_mirror;   // equals bram_controller bank_q after each swap

    assign src_bank = ~bank_mirror;
    assign dst_bank =  bank_mirror;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state          <= IDLE;
            bank_mirror    <= 1'b0;
            layer_idx      <= '0;
            swap           <= 1'b0;
            layer_start    <= 1'b0;
            inference_done <= 1'b0;
            error          <= 1'b0;
        end else begin
            swap           <= 1'b0;
            layer_start    <= 1'b0;
            inference_done <= 1'b0;

            if (layer_done && state != RUN)
                error <= 1'b1;

            case (state)
                IDLE: begin
                    if (load_done) begin
                        swap        <= 1'b1;
                        bank_mirror <= ~bank_mirror;
                        state       <= READY;
                    end
                end

                READY: begin
                    if (start) begin
                        layer_idx   <= '0;
                        layer_start <= 1'b1;
                        state       <= RUN;
                    end
                end

                LAUNCH: begin
                    layer_start <= 1'b1;
                    state       <= RUN;
                end

                RUN: begin
                    if (layer_done) begin
                        swap        <= 1'b1;
                        bank_mirror <= ~bank_mirror;
                        if (layer_idx == LW'(NUM_LAYERS-1)) begin
                            state <= FINISH;
                        end else begin
                            layer_idx <= layer_idx + 1'b1;
                            state     <= LAUNCH;
                        end
                    end
                end

                FINISH: begin
                    inference_done <= 1'b1;
                    state          <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
