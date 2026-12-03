// Module: member3_postprocess_top
`timescale 1ns/1ps

// Description: Top-level integration wrapper for Member 3 (Post-Processing &
//              Classification) designed for instantiation by Member 4 inside
//              wafer_cnn_top.sv.
//
// Operating Modes (configured by Member 4 layer_scheduler on `start`):
//   1. mode_fc == 0 (Conv Post-Processing):
//        conv_acc_in + conv_bias_in -> bias_adder -> requantizer ->
//        activation_unit -> [optional pooling_unit / global_avg_pool] ->
//        Member 1 bram_controller.pp_wr_* writeback.
//   2. mode_fc == 1 (Classifier):
//        Member 1 bram_controller.rd_* & weight_buffer.rd_* ->
//        fc_controller + fc_mac -> argmax_unit + class_output ->
//        Member 4 output_interface.sv.
//
// Resource-Conscious Parameterization:
//   - ENABLE_POOL (default 1) and ENABLE_GAP (default 1) allow Member 4 to
//     strip unused spatial operators at synthesis time if the final PyTorch
//     model omits them.

module member3_postprocess_top #(
    parameter int DATA_W       = 8,
    parameter int ACC_W        = 32,
    parameter int MULT_W       = 32,
    parameter int SHIFT_W      = 6,
    parameter int ROUND_MODE   = 0,
    parameter int MAX_H        = 48,
    parameter int MAX_W        = 48,
    parameter int MAX_K        = 4,
    parameter int MAX_C        = 256,
    parameter int MAX_FEATURES = 2048,
    parameter int MAX_CLASSES  = 16,
    parameter int FEAT_ADDR_W  = 12,
    parameter int WT_ADDR_W    = 12,
    parameter bit ENABLE_POOL  = 1'b1,
    parameter bit ENABLE_GAP   = 1'b1,
    parameter int CLASS_W      = (MAX_CLASSES <= 2) ? 1 : $clog2(MAX_CLASSES)
) (
    input  logic                              clk,
    input  logic                              rst_n,

    // Member 4 layer_scheduler control & configuration
    input  logic                              start,
    input  logic                              mode_fc,        // 0: post-process, 1: FC classify
    input  logic [1:0]                        act_sel,        // 00: bypass, 01: ReLU
    input  logic                              pool_en,        // 1: spatial pooling enabled
    input  logic                              pool_mode,      // 0: max, 1: avg
    input  logic                              gap_en,         // 1: global average pooling enabled
    input  logic [7:0]                        cfg_height,
    input  logic [7:0]                        cfg_width,
    input  logic [9:0]                        cfg_channels,
    input  logic [3:0]                        cfg_kernel,
    input  logic [3:0]                        cfg_stride,
    input  logic [2:0]                        cfg_pad,
    input  logic [FEAT_ADDR_W:0]              cfg_out_elems,  // total writeback elements when !pool_en && !gap_en
    input  logic [FEAT_ADDR_W-1:0]            cfg_pp_wr_base, // BRAM write base address

    // Quantization & GAP scaling configuration
    input  logic signed [MULT_W-1:0]          quant_mult,
    input  logic [SHIFT_W-1:0]                quant_shift,
    input  logic signed [DATA_W-1:0]          quant_out_zp,
    input  logic [16:0]                       gap_inv_mult,
    input  logic [5:0]                        gap_inv_shift,

    // FC layer configuration
    input  logic [FEAT_ADDR_W-1:0]            cfg_fc_in_features,
    input  logic [CLASS_W:0]                  cfg_fc_out_classes,
    input  logic [FEAT_ADDR_W-1:0]            cfg_fc_feat_base,
    input  logic [WT_ADDR_W-1:0]              cfg_fc_wt_base,
    input  logic [WT_ADDR_W-1:0]              cfg_fc_bias_base,

    // Member 2 convolution accumulator stream
    input  logic                              conv_acc_valid,
    output logic                              conv_acc_ready,
    input  logic signed [ACC_W-1:0]           conv_acc_in,
    input  logic signed [ACC_W-1:0]           conv_bias_in,

    // Member 1 bram_controller write port (post-processing writeback)
    output logic                              pp_wr_en,
    output logic [FEAT_ADDR_W-1:0]            pp_wr_addr,
    output logic signed [DATA_W-1:0]          pp_wr_data,
    input  logic                              pp_wr_ready,

    // Member 1 bram_controller read port (FC feature reads)
    output logic                              feat_rd_en,
    output logic [FEAT_ADDR_W-1:0]            feat_rd_addr,
    input  logic signed [DATA_W-1:0]          feat_rd_data,
    input  logic                              feat_rd_valid,

    // Member 1 weight_buffer read port (FC weights & biases)
    output logic                              wt_rd_en,
    output logic [WT_ADDR_W-1:0]              wt_rd_addr,
    input  logic [31:0]                       wt_rd_data,
    input  logic                              wt_rd_valid,

    // Member 4 output_interface.sv classification results
    output logic                              class_out_valid,
    input  logic                              class_out_ready,
    output logic [CLASS_W-1:0]                predicted_class,
    output logic [MAX_CLASSES*DATA_W*4-1:0]   class_scores, // MAX_CLASSES * 32b packed

    // Subsystem status
    output logic                              busy,
    output logic                              done,
    output logic                              error
);

    // -------------------------------------------------------------------------
    // Top-level operating mode state
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        TOP_IDLE = 2'd0,
        TOP_POST = 2'd1,
        TOP_FC   = 2'd2
    } top_state_t;

    top_state_t top_state_q;

    // Latched post-process config
    logic                     pp_pool_en_q;
    logic                     pp_gap_en_q;
    logic [9:0]               pp_ch_total_q;
    logic [9:0]               pp_ch_cnt_q;
    logic [FEAT_ADDR_W-1:0]   pp_wr_addr_q;
    logic [FEAT_ADDR_W:0]     pp_wr_rem_q;
    logic                     pp_pool_start_q;
    logic                     pp_done_q;
    logic                     pp_err_q;

    // -------------------------------------------------------------------------
    // Post-Processing Chain: bias_adder -> requantizer -> activation_unit
    // -------------------------------------------------------------------------
    logic                    ba_in_valid, ba_in_ready;
    logic                    ba_out_valid, ba_out_ready;
    logic signed [ACC_W-1:0] ba_out_data;
    logic                    ba_err;

    assign ba_in_valid    = (top_state_q == TOP_POST) && conv_acc_valid;
    assign conv_acc_ready = (top_state_q == TOP_POST) && ba_in_ready;

    bias_adder #(
        .ACC_W    (ACC_W),
        .BIAS_W   (ACC_W),
        .SATURATE (1'b1)
    ) u_bias_adder (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (ba_in_valid),
        .data_ready (ba_in_ready),
        .acc_in     (conv_acc_in),
        .bias_in    (conv_bias_in),
        .out_valid  (ba_out_valid),
        .out_ready  (ba_out_ready),
        .bias_out   (ba_out_data),
        .error      (ba_err)
    );

    logic                     rq_out_valid, rq_out_ready;
    logic signed [DATA_W-1:0] rq_out_data;
    logic                     rq_sat, rq_err;

    requantizer #(
        .IN_W       (ACC_W),
        .OUT_W      (DATA_W),
        .MULT_W     (MULT_W),
        .SHIFT_W    (SHIFT_W),
        .ROUND_MODE (ROUND_MODE)
    ) u_requantizer (
        .clk        (clk),
        .rst_n      (rst_n),
        .data_valid (ba_out_valid),
        .data_ready (ba_out_ready),
        .data_in    (ba_out_data),
        .mult_val   (quant_mult),
        .shift_amt  (quant_shift),
        .out_zp     (quant_out_zp),
        .out_valid  (rq_out_valid),
        .out_ready  (rq_out_ready),
        .data_out   (rq_out_data),
        .sat_flag   (rq_sat),
        .error      (rq_err)
    );

    logic                     act_out_valid, act_out_ready;
    logic signed [DATA_W-1:0] act_out_data;
    logic                     act_err;

    activation_unit #(
        .DATA_W (DATA_W),
        .USE_ZP (1'b0)
    ) u_activation (
        .clk        (clk),
        .rst_n      (rst_n),
        .act_sel    (act_sel),
        .data_valid (rq_out_valid),
        .data_ready (rq_out_ready),
        .data_in    (rq_out_data),
        .zero_point (quant_out_zp),
        .out_valid  (act_out_valid),
        .out_ready  (act_out_ready),
        .data_out   (act_out_data),
        .error      (act_err)
    );

    // -------------------------------------------------------------------------
    // Optional Spatial Reduction: pooling_unit & global_avg_pool
    // -------------------------------------------------------------------------
    logic                     pool_in_valid, pool_in_ready;
    logic                     pool_out_valid, pool_out_ready;
    logic signed [DATA_W-1:0] pool_out_data;
    logic                     pool_busy, pool_done, pool_err;

    generate
        if (ENABLE_POOL) begin : gen_pool
            pooling_unit #(
                .DATA_W (DATA_W),
                .MAX_W  (MAX_W),
                .MAX_H  (MAX_H),
                .MAX_K  (MAX_K),
                .DIM_W  (8)
            ) u_pooling (
                .clk        (clk),
                .rst_n      (rst_n),
                .start      (pp_pool_start_q),
                .pool_mode  (pool_mode),
                .cfg_height (cfg_height),
                .cfg_width  (cfg_width),
                .cfg_kernel (cfg_kernel),
                .cfg_stride (cfg_stride),
                .cfg_pad    (cfg_pad),
                .data_valid (pool_in_valid),
                .data_ready (pool_in_ready),
                .data_in    (act_out_data),
                .out_valid  (pool_out_valid),
                .out_ready  (pool_out_ready),
                .data_out   (pool_out_data),
                .busy       (pool_busy),
                .done       (pool_done),
                .error      (pool_err)
            );
        end else begin : gen_no_pool
            assign pool_in_ready  = 1'b0;
            assign pool_out_valid = 1'b0;
            assign pool_out_data  = '0;
            assign pool_busy      = 1'b0;
            assign pool_done      = 1'b0;
            assign pool_err       = (top_state_q == TOP_POST) && pp_pool_en_q;
        end
    endgenerate

    logic                     gap_start_q;
    logic                     gap_in_valid, gap_in_ready;
    logic                     gap_out_valid, gap_out_ready;
    logic signed [DATA_W-1:0] gap_out_data;
    logic                     gap_busy, gap_done, gap_err;

    generate
        if (ENABLE_GAP) begin : gen_gap
            global_avg_pool #(
                .DATA_W (DATA_W),
                .MAX_H  (MAX_H),
                .MAX_W  (MAX_W),
                .MAX_C  (MAX_C)
            ) u_gap (
                .clk          (clk),
                .rst_n        (rst_n),
                .start        (gap_start_q),
                .cfg_height   (cfg_height),
                .cfg_width    (cfg_width),
                .cfg_channels (cfg_channels),
                .inv_hw_mult  (gap_inv_mult),
                .inv_hw_shift (gap_inv_shift),
                .data_valid   (gap_in_valid),
                .data_ready   (gap_in_ready),
                .data_in      (act_out_data),
                .out_valid    (gap_out_valid),
                .out_ready    (gap_out_ready),
                .data_out     (gap_out_data),
                .busy         (gap_busy),
                .done         (gap_done),
                .error        (gap_err)
            );
        end else begin : gen_no_gap
            assign gap_in_ready  = 1'b0;
            assign gap_out_valid = 1'b0;
            assign gap_out_data  = '0;
            assign gap_busy      = 1'b0;
            assign gap_done      = 1'b0;
            assign gap_err       = (top_state_q == TOP_POST) && pp_gap_en_q;
        end
    endgenerate

    // Mux post-activation output to GAP, Pool, or direct BRAM writeback
    wire use_gap  = (top_state_q == TOP_POST) && pp_gap_en_q;
    wire use_pool = (top_state_q == TOP_POST) && !pp_gap_en_q && pp_pool_en_q;

    assign pool_in_valid  = use_pool && act_out_valid;
    assign gap_in_valid   = use_gap  && act_out_valid;
    assign act_out_ready  = use_gap  ? gap_in_ready  :
                            use_pool ? pool_in_ready :
                                       ((top_state_q == TOP_POST) && pp_wr_ready && (pp_wr_rem_q != '0));

    wire                      wb_valid = use_gap  ? gap_out_valid  :
                                         use_pool ? pool_out_valid :
                                                    ((top_state_q == TOP_POST) && act_out_valid && (pp_wr_rem_q != '0));
    wire signed [DATA_W-1:0]  wb_data  = use_gap  ? gap_out_data   :
                                         use_pool ? pool_out_data  :
                                                    act_out_data;

    assign pool_out_ready = use_pool && pp_wr_ready;
    assign gap_out_ready  = use_gap  && pp_wr_ready;

    assign pp_wr_en   = wb_valid;
    assign pp_wr_addr = pp_wr_addr_q;
    assign pp_wr_data = wb_data;

    // -------------------------------------------------------------------------
    // Classification Engine: fc_controller + fc_mac + argmax_unit + class_output
    // -------------------------------------------------------------------------
    logic                    fc_start_q;
    logic                    fc_mac_clear, fc_mac_load_bias, fc_mac_valid, fc_mac_last;
    logic signed [31:0]      fc_mac_bias;
    logic signed [7:0]       fc_mac_feat, fc_mac_wt;
    logic                    fc_score_valid, fc_score_ready;
    logic signed [31:0]      fc_score_in;
    logic                    fc_mac_ovf;

    logic [CLASS_W-1:0]      fc_cls_idx;
    logic                    fc_cls_valid, fc_cls_last, fc_cls_ready;
    logic signed [31:0]      fc_cls_score;
    logic                    fc_busy, fc_done, fc_err;

    fc_controller #(
        .MAX_FEATURES (MAX_FEATURES),
        .MAX_CLASSES  (MAX_CLASSES),
        .FEAT_ADDR_W  (FEAT_ADDR_W),
        .WT_ADDR_W    (WT_ADDR_W)
    ) u_fc_ctrl (
        .clk               (clk),
        .rst_n             (rst_n),
        .start             (fc_start_q),
        .cfg_in_features   (cfg_fc_in_features),
        .cfg_out_classes   (cfg_fc_out_classes),
        .cfg_feat_base     (cfg_fc_feat_base),
        .cfg_wt_base       (cfg_fc_wt_base),
        .cfg_bias_base     (cfg_fc_bias_base),
        .feat_rd_en        (feat_rd_en),
        .feat_rd_addr      (feat_rd_addr),
        .feat_rd_data      (feat_rd_data),
        .feat_rd_valid     (feat_rd_valid),
        .wt_rd_en          (wt_rd_en),
        .wt_rd_addr        (wt_rd_addr),
        .wt_rd_data        (wt_rd_data),
        .wt_rd_valid       (wt_rd_valid),
        .mac_clear         (fc_mac_clear),
        .mac_load_bias     (fc_mac_load_bias),
        .mac_valid         (fc_mac_valid),
        .mac_last          (fc_mac_last),
        .mac_bias_out      (fc_mac_bias),
        .mac_feat_out      (fc_mac_feat),
        .mac_weight_out    (fc_mac_wt),
        .score_valid       (fc_score_valid),
        .score_ready       (fc_score_ready),
        .score_in          (fc_score_in),
        .class_idx_out     (fc_cls_idx),
        .class_score_valid (fc_cls_valid),
        .class_score_last  (fc_cls_last),
        .class_score_ready (fc_cls_ready),
        .class_score_out   (fc_cls_score),
        .busy              (fc_busy),
        .done              (fc_done),
        .error             (fc_err)
    );

    fc_mac #(
        .DATA_W   (DATA_W),
        .WEIGHT_W (DATA_W),
        .BIAS_W   (32),
        .ACC_W    (32),
        .SATURATE (1'b1)
    ) u_fc_mac (
        .clk          (clk),
        .rst_n        (rst_n),
        .clear_acc    (fc_mac_clear),
        .load_bias    (fc_mac_load_bias),
        .bias_in      (fc_mac_bias),
        .mac_valid    (fc_mac_valid),
        .mac_last     (fc_mac_last),
        .feat_in      (fc_mac_feat),
        .weight_in    (fc_mac_wt),
        .result_valid (fc_score_valid),
        .result_ready (fc_score_ready),
        .acc_out      (fc_score_in),
        .overflow     (fc_mac_ovf)
    );

    logic               arg_res_valid, arg_res_ready;
    logic [CLASS_W-1:0] arg_pred_cls;
    logic signed [31:0] arg_max_score;
    logic               arg_busy, arg_done, arg_err;

    argmax_unit #(
        .SCORE_W     (32),
        .MAX_CLASSES (MAX_CLASSES)
    ) u_argmax (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (fc_start_q),
        .num_classes     (cfg_fc_out_classes),
        .score_valid     (fc_cls_valid),
        .score_ready     (fc_cls_ready),
        .score_in        (fc_cls_score),
        .result_valid    (arg_res_valid),
        .result_ready    (arg_res_ready),
        .predicted_class (arg_pred_cls),
        .max_score       (arg_max_score),
        .busy            (arg_busy),
        .done            (arg_done),
        .error           (arg_err)
    );

    assign arg_res_ready = 1'b1;

    logic co_done, co_err;
    wire  fc_any_err = fc_err || fc_mac_ovf || arg_err;

    class_output #(
        .SCORE_W     (32),
        .MAX_CLASSES (MAX_CLASSES)
    ) u_class_output (
        .clk             (clk),
        .rst_n           (rst_n),
        .start           (fc_start_q),
        .score_wr_valid  (fc_cls_valid && fc_cls_ready),
        .score_wr_idx    (fc_cls_idx),
        .score_wr_data   (fc_cls_score),
        .argmax_valid    (arg_res_valid),
        .argmax_class    (arg_pred_cls),
        .err_in          (fc_any_err),
        .out_valid       (class_out_valid),
        .out_ready       (class_out_ready),
        .predicted_class (predicted_class),
        .class_scores    (class_scores),
        .done            (co_done),
        .error           (co_err)
    );

    // -------------------------------------------------------------------------
    // Top-level sequencing & status aggregation
    // -------------------------------------------------------------------------
    wire pp_any_err = (ba_out_valid && ba_err) || (rq_out_valid && rq_err) ||
                      (act_out_valid && act_err) || pool_err || gap_err;

    assign busy  = (top_state_q != TOP_IDLE);
    assign done  = pp_done_q || co_done;
    assign error = pp_err_q || co_err;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            top_state_q     <= TOP_IDLE;
            pp_pool_en_q    <= 1'b0;
            pp_gap_en_q     <= 1'b0;
            pp_ch_total_q   <= '0;
            pp_ch_cnt_q     <= '0;
            pp_wr_addr_q    <= '0;
            pp_wr_rem_q     <= '0;
            pp_pool_start_q <= 1'b0;
            gap_start_q     <= 1'b0;
            fc_start_q      <= 1'b0;
            pp_done_q       <= 1'b0;
            pp_err_q        <= 1'b0;
        end else begin
            pp_pool_start_q <= 1'b0;
            gap_start_q     <= 1'b0;
            fc_start_q      <= 1'b0;
            pp_done_q       <= 1'b0;

            case (top_state_q)
                TOP_IDLE: begin
                    if (start) begin
                        pp_err_q <= 1'b0;
                        if (mode_fc) begin
                            fc_start_q  <= 1'b1;
                            top_state_q <= TOP_FC;
                        end else begin
                            pp_pool_en_q  <= pool_en;
                            pp_gap_en_q   <= gap_en;
                            pp_ch_total_q <= cfg_channels;
                            pp_ch_cnt_q   <= '0;
                            pp_wr_addr_q  <= cfg_pp_wr_base;
                            pp_wr_rem_q   <= cfg_out_elems;
                            top_state_q   <= TOP_POST;

                            if (gap_en) begin
                                gap_start_q <= 1'b1;
                            end else if (pool_en) begin
                                if (cfg_channels == 10'd0) begin
                                    pp_err_q    <= 1'b1;
                                    top_state_q <= TOP_IDLE;
                                end else begin
                                    pp_pool_start_q <= 1'b1;
                                end
                            end else if (cfg_out_elems == '0) begin
                                pp_err_q    <= 1'b1;
                                top_state_q <= TOP_IDLE;
                            end
                        end
                    end
                end

                TOP_POST: begin
                    if (pp_any_err)
                        pp_err_q <= 1'b1;

                    if (wb_valid && pp_wr_ready) begin
                        pp_wr_addr_q <= pp_wr_addr_q + {{(FEAT_ADDR_W-1){1'b0}}, 1'b1};
                        if (!pp_gap_en_q && !pp_pool_en_q) begin
                            if (pp_wr_rem_q == {{FEAT_ADDR_W{1'b0}}, 1'b1}) begin
                                pp_wr_rem_q <= '0;
                                pp_done_q   <= 1'b1;
                                top_state_q <= TOP_IDLE;
                            end else begin
                                pp_wr_rem_q <= pp_wr_rem_q - {{FEAT_ADDR_W{1'b0}}, 1'b1};
                            end
                        end
                    end

                    if (pp_gap_en_q) begin
                        if (gap_done) begin
                            pp_done_q   <= 1'b1;
                            top_state_q <= TOP_IDLE;
                        end else if (gap_err) begin
                            top_state_q <= TOP_IDLE;
                        end
                    end else if (pp_pool_en_q) begin
                        if (pool_done) begin
                            if (pp_ch_cnt_q == (pp_ch_total_q - 10'd1)) begin
                                pp_done_q   <= 1'b1;
                                top_state_q <= TOP_IDLE;
                            end else begin
                                pp_ch_cnt_q     <= pp_ch_cnt_q + 10'd1;
                                pp_pool_start_q <= 1'b1;
                            end
                        end else if (pool_err) begin
                            top_state_q <= TOP_IDLE;
                        end
                    end
                end

                TOP_FC: begin
                    if (co_done || (fc_err && !fc_start_q) || (arg_err && !fc_start_q)) begin
                        top_state_q <= TOP_IDLE;
                    end
                end

                default: begin
                    top_state_q <= TOP_IDLE;
                end
            endcase
        end
    end

endmodule
