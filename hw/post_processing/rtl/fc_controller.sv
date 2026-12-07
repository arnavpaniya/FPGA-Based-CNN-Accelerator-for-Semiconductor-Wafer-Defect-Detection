// Module: fc_controller
`timescale 1ns/1ps

// Description: Minimal FSM controller for the final Fully Connected (FC) layer.
//              Coordinates 1-cycle synchronous reads from Member 1's
//              bram_controller (features) and weight_buffer (weights + biases),
//              sequences fc_mac, and streams class scores to argmax_unit and
//              class_output.
//
// Memory Mapping Assumption (aligned with Member 1 weight_buffer):
//   - Features: bram_controller[cfg_feat_base + i] -> 8-bit signed INT8
//   - Weights : weight_buffer[cfg_wt_base + c*N + i] -> lane 0 (bits [7:0])
//   - Biases  : weight_buffer[cfg_bias_base + c*4]   -> 32-bit packed [31:0]

module fc_controller #(
    parameter int MAX_FEATURES = 2048,
    parameter int MAX_CLASSES  = 16,
    parameter int FEAT_ADDR_W  = 12,
    parameter int WT_ADDR_W    = 12,
    parameter int CLASS_W      = (MAX_CLASSES <= 2) ? 1 : $clog2(MAX_CLASSES)
) (
    input  logic                          clk,
    input  logic                          rst_n,

    // Control & configuration
    input  logic                          start,
    input  logic [FEAT_ADDR_W-1:0]        cfg_in_features,
    input  logic [CLASS_W:0]              cfg_out_classes,
    input  logic [FEAT_ADDR_W-1:0]        cfg_feat_base,
    input  logic [WT_ADDR_W-1:0]          cfg_wt_base,
    input  logic [WT_ADDR_W-1:0]          cfg_bias_base,

    // Member 1 bram_controller read port (features)
    output logic                          feat_rd_en,
    output logic [FEAT_ADDR_W-1:0]        feat_rd_addr,
    input  logic signed [7:0]             feat_rd_data,
    input  logic                          feat_rd_valid,

    // Member 1 weight_buffer read port (weights & biases, 4x INT8 packed)
    output logic                          wt_rd_en,
    output logic [WT_ADDR_W-1:0]          wt_rd_addr,
    input  logic [31:0]                   wt_rd_data,
    input  logic                          wt_rd_valid,

    // fc_mac control & operand outputs
    output logic                          mac_clear,
    output logic                          mac_load_bias,
    output logic                          mac_valid,
    output logic                          mac_last,
    output logic signed [31:0]            mac_bias_out,
    output logic signed [7:0]             mac_feat_out,
    output logic signed [7:0]             mac_weight_out,

    // fc_mac result handshake
    input  logic                          score_valid,
    output logic                          score_ready,
    input  logic signed [31:0]            score_in,

    // Downstream score stream (to argmax_unit & class_output)
    output logic [CLASS_W-1:0]            class_idx_out,
    output logic                          class_score_valid,
    output logic                          class_score_last,
    input  logic                          class_score_ready,
    output logic signed [31:0]            class_score_out,

    // Status
    output logic                          busy,
    output logic                          done,
    output logic                          error
);

    typedef enum logic [2:0] {
        ST_IDLE       = 3'd0,
        ST_BIAS_REQ   = 3'd1,
        ST_BIAS_WAIT  = 3'd2,
        ST_MAC_REQ    = 3'd3,
        ST_MAC_WAIT   = 3'd4,
        ST_SCORE_WAIT = 3'd5,
        ST_SCORE_OUT  = 3'd6
    } state_t;

    state_t                   state_q;
    logic [FEAT_ADDR_W-1:0]   cfg_in_q;
    logic [CLASS_W:0]         cfg_cls_q;
    logic [FEAT_ADDR_W-1:0]   feat_base_q;
    logic [WT_ADDR_W-1:0]     wt_addr_q;
    logic [WT_ADDR_W-1:0]     bias_addr_q;
    logic [FEAT_ADDR_W-1:0]   feat_idx_q;
    logic [CLASS_W:0]         cls_idx_q;

    // Independent valid-latch registers for safe decoupled BRAM arrivals
    logic                     feat_seen_q;
    logic                     wt_seen_q;
    logic signed [7:0]        feat_hold_q;
    logic signed [7:0]        wt_hold_q;

    // Registered outputs
    logic                     feat_rd_en_q;
    logic [FEAT_ADDR_W-1:0]   feat_rd_addr_q;
    logic                     wt_rd_en_q;
    logic [WT_ADDR_W-1:0]     wt_rd_addr_q;

    logic                     mac_clear_q;
    logic                     mac_load_bias_q;
    logic                     mac_valid_q;
    logic                     mac_last_q;
    logic signed [31:0]       mac_bias_out_q;
    logic signed [7:0]        mac_feat_out_q;
    logic signed [7:0]        mac_weight_out_q;

    logic                     score_ready_q;
    logic                     cls_score_valid_q;
    logic                     cls_score_last_q;
    logic [CLASS_W-1:0]       cls_score_idx_q;
    logic signed [31:0]       cls_score_data_q;
    logic                     done_q;
    logic                     error_q;

    wire cfg_bad = (cfg_in_features == '0) || (cfg_in_features > MAX_FEATURES[FEAT_ADDR_W-1:0]) ||
                   (cfg_out_classes == '0) || (cfg_out_classes > MAX_CLASSES[CLASS_W:0]);

    wire               mac_both_ready = (feat_seen_q || feat_rd_valid) && (wt_seen_q || wt_rd_valid);
    wire signed [7:0]  mac_cur_feat   = feat_rd_valid ? feat_rd_data : feat_hold_q;
    wire signed [7:0]  mac_cur_wt     = wt_rd_valid   ? $signed(wt_rd_data[7:0]) : wt_hold_q;

    assign feat_rd_en        = feat_rd_en_q;
    assign feat_rd_addr      = feat_rd_addr_q;
    assign wt_rd_en          = wt_rd_en_q;
    assign wt_rd_addr        = wt_rd_addr_q;
    assign mac_clear         = mac_clear_q;
    assign mac_load_bias     = mac_load_bias_q;
    assign mac_valid         = mac_valid_q;
    assign mac_last          = mac_last_q;
    assign mac_bias_out      = mac_bias_out_q;
    assign mac_feat_out      = mac_feat_out_q;
    assign mac_weight_out    = mac_weight_out_q;
    assign score_ready       = score_ready_q;
    assign class_idx_out     = cls_score_idx_q;
    assign class_score_valid = cls_score_valid_q;
    assign class_score_last  = cls_score_last_q;
    assign class_score_out   = cls_score_data_q;
    assign busy              = (state_q != ST_IDLE);
    assign done              = done_q;
    assign error             = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q           <= ST_IDLE;
            cfg_in_q          <= '0;
            cfg_cls_q         <= '0;
            feat_base_q       <= '0;
            wt_addr_q         <= '0;
            bias_addr_q       <= '0;
            feat_idx_q        <= '0;
            cls_idx_q         <= '0;
            feat_seen_q       <= 1'b0;
            wt_seen_q         <= 1'b0;
            feat_hold_q       <= '0;
            wt_hold_q         <= '0;
            feat_rd_en_q      <= 1'b0;
            feat_rd_addr_q    <= '0;
            wt_rd_en_q        <= 1'b0;
            wt_rd_addr_q      <= '0;
            mac_clear_q       <= 1'b0;
            mac_load_bias_q   <= 1'b0;
            mac_valid_q       <= 1'b0;
            mac_last_q        <= 1'b0;
            mac_bias_out_q    <= '0;
            mac_feat_out_q    <= '0;
            mac_weight_out_q  <= '0;
            score_ready_q     <= 1'b0;
            cls_score_valid_q <= 1'b0;
            cls_score_last_q  <= 1'b0;
            cls_score_idx_q   <= '0;
            cls_score_data_q  <= '0;
            done_q            <= 1'b0;
            error_q           <= 1'b0;
        end else begin
            // Single-cycle pulse defaults
            feat_rd_en_q    <= 1'b0;
            wt_rd_en_q      <= 1'b0;
            mac_clear_q     <= 1'b0;
            mac_load_bias_q <= 1'b0;
            mac_valid_q     <= 1'b0;
            mac_last_q      <= 1'b0;
            score_ready_q   <= 1'b0;
            done_q          <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    cls_score_valid_q <= 1'b0;
                    if (start) begin
                        if (cfg_bad) begin
                            error_q <= 1'b1;
                        end else begin
                            error_q     <= 1'b0;
                            cfg_in_q    <= cfg_in_features;
                            cfg_cls_q   <= cfg_out_classes;
                            feat_base_q <= cfg_feat_base;
                            wt_addr_q   <= cfg_wt_base;
                            bias_addr_q <= cfg_bias_base;
                            feat_idx_q  <= '0;
                            cls_idx_q   <= '0;
                            state_q     <= ST_BIAS_REQ;
                        end
                    end
                end

                ST_BIAS_REQ: begin
                    wt_rd_en_q   <= 1'b1;
                    wt_rd_addr_q <= bias_addr_q;
                    state_q      <= ST_BIAS_WAIT;
                end

                ST_BIAS_WAIT: begin
                    if (wt_rd_valid) begin
                        mac_clear_q     <= 1'b1;
                        mac_load_bias_q <= 1'b1;
                        mac_bias_out_q  <= $signed(wt_rd_data);
                        bias_addr_q     <= bias_addr_q + {{(WT_ADDR_W-3){1'b0}}, 3'd4};
                        feat_idx_q      <= '0;
                        state_q         <= ST_MAC_REQ;
                    end
                end

                ST_MAC_REQ: begin
                    feat_rd_en_q   <= 1'b1;
                    feat_rd_addr_q <= feat_base_q + feat_idx_q;
                    wt_rd_en_q     <= 1'b1;
                    wt_rd_addr_q   <= wt_addr_q;
                    feat_seen_q    <= 1'b0;
                    wt_seen_q      <= 1'b0;
                    state_q        <= ST_MAC_WAIT;
                end

                ST_MAC_WAIT: begin
                    if (feat_rd_valid) begin
                        feat_seen_q <= 1'b1;
                        feat_hold_q <= feat_rd_data;
                    end
                    if (wt_rd_valid) begin
                        wt_seen_q <= 1'b1;
                        wt_hold_q <= $signed(wt_rd_data[7:0]);
                    end

                    if (mac_both_ready) begin
                        mac_valid_q      <= 1'b1;
                        mac_last_q       <= (feat_idx_q == (cfg_in_q - {{(FEAT_ADDR_W-1){1'b0}}, 1'b1}));
                        mac_feat_out_q   <= mac_cur_feat;
                        mac_weight_out_q <= mac_cur_wt;
                        wt_addr_q        <= wt_addr_q + {{(WT_ADDR_W-1){1'b0}}, 1'b1};

                        if (feat_idx_q == (cfg_in_q - {{(FEAT_ADDR_W-1){1'b0}}, 1'b1})) begin
                            state_q <= ST_SCORE_WAIT;
                        end else begin
                            feat_idx_q <= feat_idx_q + {{(FEAT_ADDR_W-1){1'b0}}, 1'b1};
                            state_q    <= ST_MAC_REQ;
                        end
                    end
                end

                ST_SCORE_WAIT: begin
                    if (score_valid) begin
                        score_ready_q     <= 1'b1;
                        cls_score_valid_q <= 1'b1;
                        cls_score_idx_q   <= cls_idx_q[CLASS_W-1:0];
                        cls_score_data_q  <= score_in;
                        cls_score_last_q  <= (cls_idx_q == (cfg_cls_q - {{CLASS_W{1'b0}}, 1'b1}));
                        state_q           <= ST_SCORE_OUT;
                    end
                end

                ST_SCORE_OUT: begin
                    if (class_score_ready) begin
                        cls_score_valid_q <= 1'b0;
                        cls_score_last_q  <= 1'b0;
                        if (cls_idx_q == (cfg_cls_q - {{CLASS_W{1'b0}}, 1'b1})) begin
                            done_q  <= 1'b1;
                            state_q <= ST_IDLE;
                        end else begin
                            cls_idx_q <= cls_idx_q + {{CLASS_W{1'b0}}, 1'b1};
                            state_q   <= ST_BIAS_REQ;
                        end
                    end
                end

                default: begin
                    state_q <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
