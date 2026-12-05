// Module: class_output
`timescale 1ns/1ps

// Description: Registers all signed class scores and the predicted class index
//              from argmax_unit, exposing a packed score vector and stable
//              valid/ready output interface for Member 4's output_interface.sv.
//
// Packed Layout:
//   Class c score resides at class_scores[c*SCORE_W +: SCORE_W].
//
// Handshake & Status:
//   - `start` clears prior outputs/errors for a new classification transaction.
//   - `argmax_valid` latches `predicted_class`, asserts `out_valid` (held until
//     `out_ready` or next `start`), and emits a 1-cycle `done` pulse.
//   - `error` latches any `err_in` or out-of-range `score_wr_idx` until next `start`.

module class_output #(
    parameter int SCORE_W     = 32,
    parameter int MAX_CLASSES = 16,
    parameter int CLASS_W     = (MAX_CLASSES <= 2) ? 1 : $clog2(MAX_CLASSES)
) (
    input  logic                              clk,
    input  logic                              rst_n,

    // Transaction reset / start
    input  logic                              start,

    // Score write interface (from fc_controller / classifier)
    input  logic                              score_wr_valid,
    input  logic [CLASS_W-1:0]                score_wr_idx,
    input  logic signed [SCORE_W-1:0]         score_wr_data,

    // Argmax prediction capture
    input  logic                              argmax_valid,
    input  logic [CLASS_W-1:0]                argmax_class,
    input  logic                              err_in,

    // Downstream output interface (to Member 4 output_interface.sv)
    output logic                              out_valid,
    input  logic                              out_ready,
    output logic [CLASS_W-1:0]                predicted_class,
    output logic [MAX_CLASSES*SCORE_W-1:0]    class_scores,
    output logic                              done,
    output logic                              error
);

    logic [MAX_CLASSES*SCORE_W-1:0] scores_q;
    logic [CLASS_W-1:0]             predicted_class_q;
    logic                           out_valid_q;
    logic                           done_q;
    logic                           error_q;

    wire idx_oob = score_wr_valid && ({1'b0, score_wr_idx} >= MAX_CLASSES[CLASS_W:0]);

    assign out_valid       = out_valid_q;
    assign predicted_class = predicted_class_q;
    assign class_scores    = scores_q;
    assign done            = done_q;
    assign error           = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            scores_q          <= '0;
            predicted_class_q <= '0;
            out_valid_q       <= 1'b0;
            done_q            <= 1'b0;
            error_q           <= 1'b0;
        end else begin
            done_q <= 1'b0;

            if (start) begin
                scores_q          <= '0;
                predicted_class_q <= '0;
                out_valid_q       <= 1'b0;
                error_q           <= err_in;
            end else begin
                if (err_in || idx_oob)
                    error_q <= 1'b1;

                if (score_wr_valid && !idx_oob) begin
                    scores_q[score_wr_idx * SCORE_W +: SCORE_W] <= score_wr_data;
                end

                if (argmax_valid) begin
                    predicted_class_q <= argmax_class;
                    out_valid_q       <= 1'b1;
                    done_q            <= 1'b1;
                end else if (out_valid_q && out_ready) begin
                    out_valid_q <= 1'b0;
                end
            end
        end
    end

endmodule
