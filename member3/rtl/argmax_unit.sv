// Module: argmax_unit
`timescale 1ns/1ps

// Description: Streams signed class scores 0 .. num_classes-1 and selects the
//              index of the highest signed score (argmax).
//
// Tie-breaking: Strict signed '>' comparison. On exact ties, the lowest class
//               index is deterministically preserved.
//
// Latency: num_classes cycles to accept scores + 1 cycle to assert result_valid.

module argmax_unit #(
    parameter int SCORE_W     = 32,
    parameter int MAX_CLASSES = 16,
    parameter int CLASS_W     = (MAX_CLASSES <= 2) ? 1 : $clog2(MAX_CLASSES)
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Control & configuration
    input  logic                      start,
    input  logic [CLASS_W:0]          num_classes,

    // Streaming score input
    input  logic                      score_valid,
    output logic                      score_ready,
    input  logic signed [SCORE_W-1:0] score_in,

    // Output handshake & prediction
    output logic                      result_valid,
    input  logic                      result_ready,
    output logic [CLASS_W-1:0]        predicted_class,
    output logic signed [SCORE_W-1:0] max_score,

    // Status
    output logic                      busy,
    output logic                      done,
    output logic                      error
);

    typedef enum logic [1:0] {
        ST_IDLE    = 2'b00,
        ST_COLLECT = 2'b01,
        ST_RESULT  = 2'b10
    } state_t;

    state_t                    state_q;
    logic [CLASS_W:0]          target_classes_q;
    logic [CLASS_W:0]          idx_q;
    logic [CLASS_W-1:0]        best_idx_q;
    logic signed [SCORE_W-1:0] max_score_q;
    logic                      done_q;
    logic                      error_q;

    localparam logic [CLASS_W:0] MAX_CLS_VAL = MAX_CLASSES[CLASS_W:0];

    wire cfg_invalid = (num_classes == '0) || (num_classes > MAX_CLS_VAL);
    wire accept_score = (state_q == ST_COLLECT) && score_valid;

    assign score_ready     = (state_q == ST_COLLECT);
    assign result_valid    = (state_q == ST_RESULT);
    assign predicted_class = best_idx_q;
    assign max_score       = max_score_q;
    assign busy            = (state_q == ST_COLLECT);
    assign done            = done_q;
    assign error           = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q          <= ST_IDLE;
            target_classes_q <= '0;
            idx_q            <= '0;
            best_idx_q       <= '0;
            max_score_q      <= '0;
            done_q           <= 1'b0;
            error_q          <= 1'b0;
        end else begin
            done_q <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    if (start) begin
                        if (cfg_invalid) begin
                            error_q <= 1'b1;
                        end else begin
                            error_q          <= 1'b0;
                            target_classes_q <= num_classes;
                            idx_q            <= '0;
                            best_idx_q       <= '0;
                            max_score_q      <= '0;
                            state_q          <= ST_COLLECT;
                        end
                    end
                end

                ST_COLLECT: begin
                    if (start) begin
                        error_q <= 1'b1;
                    end else if (accept_score) begin
                        if (idx_q == '0) begin
                            max_score_q <= score_in;
                            best_idx_q  <= '0;
                        end else if (score_in > max_score_q) begin
                            max_score_q <= score_in;
                            best_idx_q  <= idx_q[CLASS_W-1:0];
                        end

                        if (idx_q == (target_classes_q - {{CLASS_W{1'b0}}, 1'b1})) begin
                            state_q <= ST_RESULT;
                        end else begin
                            idx_q <= idx_q + {{CLASS_W{1'b0}}, 1'b1};
                        end
                    end
                end

                ST_RESULT: begin
                    if (result_ready) begin
                        done_q  <= 1'b1;
                        state_q <= ST_IDLE;
                    end
                end

                default: begin
                    state_q <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
