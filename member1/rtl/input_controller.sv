// Module: input_controller
// Description: Sequences one image load. On `load_start` it starts both the AXI-Stream
//              receiver and the image formatter, then waits for both to finish.
//
//   - `done` pulses once both axi_stream_input and image_formatter report completion.
//   - `error` is raised if either submodule reports an error, or if the load does
//     not finish within TIMEOUT_CYCLES. It stays set until the next load_start.
//   - A failed load is abandoned. Submodules that did not finish are not restarted.
//     The controller returns to idle and is ready for a new load_start.

module input_controller #(
    parameter int TIMEOUT_CYCLES = 100000
) (
    input  logic clk,
    input  logic rst_n,

    // Request from the top-level FSM
    input  logic load_start,
    output logic busy,
    output logic done,
    output logic error,

    // axi_stream_input
    output logic rx_start,
    input  logic rx_done,
    input  logic rx_error,

    // image_formatter
    output logic fmt_start,
    input  logic fmt_done,
    input  logic fmt_error
);

    typedef enum logic [0:0] {IDLE, LOADING} state_t;

    state_t state;
    logic   rx_seen;
    logic   fmt_seen;
    logic   done_q;
    logic   error_q;
    logic   rx_start_q;
    logic   fmt_start_q;
    int     timer;

    assign busy      = (state == LOADING);
    assign done      = done_q;
    assign error     = error_q;
    assign rx_start  = rx_start_q;
    assign fmt_start = fmt_start_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state       <= IDLE;
            rx_seen     <= 1'b0;
            fmt_seen    <= 1'b0;
            done_q      <= 1'b0;
            error_q     <= 1'b0;
            rx_start_q  <= 1'b0;
            fmt_start_q <= 1'b0;
            timer       <= 0;
        end else begin
            done_q      <= 1'b0;
            rx_start_q  <= 1'b0;
            fmt_start_q <= 1'b0;

            case (state)
                IDLE: begin
                    if (load_start) begin
                        state       <= LOADING;
                        rx_seen     <= 1'b0;
                        fmt_seen    <= 1'b0;
                        error_q     <= 1'b0;
                        timer       <= 0;
                        rx_start_q  <= 1'b1;
                        fmt_start_q <= 1'b1;
                    end
                end

                LOADING: begin
                    timer <= timer + 1;

                    if (rx_done)  rx_seen  <= 1'b1;
                    if (fmt_done) fmt_seen <= 1'b1;

                    // Errors take priority over completion. Completion flags are
                    // latched so that one-cycle done pulses are not missed.
                    if (rx_error || fmt_error || timer >= TIMEOUT_CYCLES-1) begin
                        state   <= IDLE;
                        error_q <= 1'b1;
                    end else if ((rx_seen || rx_done) && (fmt_seen || fmt_done)) begin
                        state  <= IDLE;
                        done_q <= 1'b1;
                    end
                end
            endcase
        end
    end

endmodule
