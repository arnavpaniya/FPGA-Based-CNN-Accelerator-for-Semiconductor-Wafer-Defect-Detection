// Module: pooling_unit
`timescale 1ns/1ps

// Description: Minimal, resource-conscious configurable 2D spatial pooling unit
//              supporting Max Pool (pool_mode=0) and Avg Pool (pool_mode=1).
//
// Architecture (Minimal XC7Z020 footprint, 100 MHz pipelined):
//   - Stores only MAX_K rows of MAX_W INT8 elements in a synchronous-read 1D
//     array (`ram_style = "distributed"` LUTRAM), avoiding flip-flop mux trees.
//   - Reduces each KxK window sequentially (1 element/cycle, 1-cycle registered
//     RAM read) using a single signed comparator and a single signed adder.
//   - Avg Pool uses a 1-cycle ST_DIV_PREP stage + sequential sign-magnitude
//     restoring divider (0 DSPs) dividing by exact in-bounds element count.
//   - Drains any trailing unused input rows when (H + 2*P - K) % S != 0 so
//     upstream producers never deadlock.

module pooling_unit #(
    parameter int DATA_W    = 8,
    parameter int MAX_W     = 48,
    parameter int MAX_H     = 48,
    parameter int MAX_K     = 4,
    parameter int DIM_W     = 8,
    parameter bit AVG_ROUND = 1'b1
) (
    input  logic                      clk,
    input  logic                      rst_n,

    // Control & configuration
    input  logic                      start,
    input  logic                      pool_mode,   // 0: Max, 1: Avg
    input  logic [DIM_W-1:0]          cfg_height,
    input  logic [DIM_W-1:0]          cfg_width,
    input  logic [3:0]                cfg_kernel,
    input  logic [3:0]                cfg_stride,
    input  logic [2:0]                cfg_pad,

    // Upstream input pixel stream (raster order)
    input  logic                      data_valid,
    output logic                      data_ready,
    input  logic signed [DATA_W-1:0]  data_in,

    // Downstream pooled output stream (raster order)
    output logic                      out_valid,
    input  logic                      out_ready,
    output logic signed [DATA_W-1:0]  data_out,

    // Status
    output logic                      busy,
    output logic                      done,
    output logic                      error
);

    localparam int MEM_DEPTH = MAX_K * MAX_W;
    localparam int MEM_AW    = (MEM_DEPTH <= 2) ? 1 : $clog2(MEM_DEPTH);
    localparam int BANK_W    = (MAX_K <= 2) ? 1 : $clog2(MAX_K);
    localparam int COL_W     = (MAX_W <= 2) ? 1 : $clog2(MAX_W);
    localparam int SUM_W     = DATA_W + 9;
    localparam int CNT_W     = 5;

    typedef enum logic [2:0] {
        ST_IDLE     = 3'd0,
        ST_CHECK    = 3'd1,
        ST_RECV     = 3'd2,
        ST_SCAN     = 3'd3,
        ST_DIV_PREP = 3'd4,
        ST_DIV      = 3'd5,
        ST_OUT      = 3'd6,
        ST_DRAIN    = 3'd7
    } state_t;

    state_t state_q;

    // Latched config
    logic             mode_q;
    logic [DIM_W-1:0] h_q, w_q;
    logic [3:0]       k_q, s_q;
    logic [2:0]       p_q;

    // Rolling MAX_K-row buffer in distributed LUTRAM (sync read)
    (* ram_style = "distributed" *) logic signed [DATA_W-1:0] row_mem [0:MEM_DEPTH-1];

    // Row & column tracking
    logic [DIM_W:0] in_r_q, in_c_q;
    logic [DIM_W:0] win_top_r_q, win_left_c_q;
    logic [3:0]     dr_q, dc_q;

    // Registered 1-cycle LUTRAM read pipeline for ST_SCAN
    logic                     scan_issue_q;
    logic                     rd_pipe_valid_q;
    logic                     rd_pipe_inb_q;
    logic                     rd_pipe_last_q;
    logic signed [DATA_W-1:0] rd_pix_q;

    // Window accumulator / max state
    logic signed [DATA_W-1:0] max_q;
    logic signed [SUM_W-1:0]  sum_q;
    logic [CNT_W-1:0]         vcnt_q;

    // Sequential restoring divider state for Avg Pool
    logic                     div_neg_q;
    logic [SUM_W-1:0]         div_rem_q;
    logic [SUM_W-1:0]         div_quot_q;
    logic [CNT_W-1:0]         div_den_q;
    logic [4:0]               div_step_q;

    // Output & status registers
    logic                     out_valid_q;
    logic signed [DATA_W-1:0] data_out_q;
    logic                     done_q;
    logic                     error_q;

    wire [DIM_W:0] pad_ext   = {{(DIM_W-2){1'b0}}, p_q};
    wire [DIM_W:0] k_ext     = {{(DIM_W-3){1'b0}}, k_q};
    wire [DIM_W:0] s_ext     = {{(DIM_W-3){1'b0}}, s_q};
    wire [DIM_W:0] h_ext     = {1'b0, h_q};
    wire [DIM_W:0] w_ext     = {1'b0, w_q};
    wire [DIM_W:0] h_pad_lim = h_ext + {pad_ext[DIM_W-1:0], 1'b0};
    wire [DIM_W:0] w_pad_lim = w_ext + {pad_ext[DIM_W-1:0], 1'b0};

    wire cfg_bad = (cfg_height == '0) || (cfg_height > MAX_H[DIM_W-1:0]) ||
                   (cfg_width  == '0) || (cfg_width  > MAX_W[DIM_W-1:0]) ||
                   (cfg_kernel == 4'd0) || (cfg_kernel > MAX_K[3:0]) ||
                   (cfg_stride == 4'd0) ||
                   ({1'b0, cfg_pad} >= cfg_kernel) ||
                   (({1'b0, cfg_height} + {6'd0, cfg_pad, 1'b0}) < {5'd0, cfg_kernel}) ||
                   (({1'b0, cfg_width}  + {6'd0, cfg_pad, 1'b0}) < {5'd0, cfg_kernel});

    wire [DIM_W:0] pad_r = win_top_r_q + {{(DIM_W-3){1'b0}}, dr_q};
    wire [DIM_W:0] pad_c = win_left_c_q + {{(DIM_W-3){1'b0}}, dc_q};
    wire           in_bounds = (pad_r >= pad_ext) && (pad_r < (pad_ext + h_ext)) &&
                               (pad_c >= pad_ext) && (pad_c < (pad_ext + w_ext));
    wire [DIM_W:0] real_r = pad_r - pad_ext;
    wire [DIM_W:0] real_c = pad_c - pad_ext;

    function automatic [BANK_W-1:0] row_bank(input logic [DIM_W:0] r_idx);
        row_bank = r_idx % MAX_K;
    endfunction

    wire [BANK_W-1:0] wr_bank = row_bank(in_r_q);
    wire [BANK_W-1:0] rd_bank = row_bank(real_r);
    wire [COL_W-1:0]  wr_col  = in_c_q[COL_W-1:0];
    wire [COL_W-1:0]  rd_col  = real_c[COL_W-1:0];

    wire [MEM_AW-1:0] wr_addr = wr_bank * MAX_W[MEM_AW-1:0] + {{(MEM_AW-COL_W){1'b0}}, wr_col};
    wire [MEM_AW-1:0] rd_addr = rd_bank * MAX_W[MEM_AW-1:0] + {{(MEM_AW-COL_W){1'b0}}, rd_col};

    wire need_more_row = (in_r_q < h_ext) && ((win_top_r_q + k_ext - 1) >= (pad_ext + in_r_q));
    wire scan_is_last  = (dr_q == (k_q - 4'd1)) && (dc_q == (k_q - 4'd1));

    // Registered-read reduction stage
    wire signed [SUM_W-1:0]  rd_pix_ext    = {{(SUM_W-DATA_W){rd_pix_q[DATA_W-1]}}, rd_pix_q};
    wire signed [DATA_W-1:0] max_cand      = (rd_pipe_inb_q && ((vcnt_q == '0) || (rd_pix_q > max_q)))
                                             ? rd_pix_q : max_q;
    wire signed [SUM_W-1:0]  next_sum_pipe = rd_pipe_inb_q ? (sum_q + rd_pix_ext) : sum_q;
    wire [CNT_W-1:0]         next_cnt_pipe = rd_pipe_inb_q ? (vcnt_q + {{(CNT_W-1){1'b0}}, 1'b1}) : vcnt_q;

    // ST_DIV_PREP combinational (operates solely on registered sum_q & vcnt_q)
    wire [SUM_W-1:0] abs_sum_prep   = (sum_q < 0) ? (-sum_q) : sum_q;
    wire [SUM_W-1:0] round_sum_prep = AVG_ROUND
                                      ? (abs_sum_prep + {{(SUM_W-CNT_W+1){1'b0}}, vcnt_q[CNT_W-1:1]})
                                      : abs_sum_prep;

    // Divider step combinational wires
    wire [SUM_W-1:0] div_rem_shift = {div_rem_q[SUM_W-2:0], div_quot_q[SUM_W-1]};
    wire [SUM_W-1:0] div_den_ext   = {{(SUM_W-CNT_W){1'b0}}, div_den_q};
    wire             div_sub_ge    = (div_rem_shift >= div_den_ext);
    wire [SUM_W-1:0] div_rem_next  = div_sub_ge ? (div_rem_shift - div_den_ext) : div_rem_shift;
    wire [SUM_W-1:0] div_quot_next = {div_quot_q[SUM_W-2:0], div_sub_ge};

    assign data_ready = (state_q == ST_RECV) || (state_q == ST_DRAIN);
    assign out_valid  = out_valid_q;
    assign data_out   = data_out_q;
    assign busy       = (state_q != ST_IDLE);
    assign done       = done_q;
    assign error      = error_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state_q         <= ST_IDLE;
            mode_q          <= 1'b0;
            h_q             <= '0;
            w_q             <= '0;
            k_q             <= '0;
            s_q             <= '0;
            p_q             <= '0;
            in_r_q          <= '0;
            in_c_q          <= '0;
            win_top_r_q     <= '0;
            win_left_c_q    <= '0;
            dr_q            <= '0;
            dc_q            <= '0;
            scan_issue_q    <= 1'b0;
            rd_pipe_valid_q <= 1'b0;
            rd_pipe_inb_q   <= 1'b0;
            rd_pipe_last_q  <= 1'b0;
            rd_pix_q        <= '0;
            max_q           <= '0;
            sum_q           <= '0;
            vcnt_q          <= '0;
            div_neg_q       <= 1'b0;
            div_rem_q       <= '0;
            div_quot_q      <= '0;
            div_den_q       <= '0;
            div_step_q      <= '0;
            out_valid_q     <= 1'b0;
            data_out_q      <= '0;
            done_q          <= 1'b0;
            error_q         <= 1'b0;
        end else begin
            done_q <= 1'b0;

            case (state_q)
                ST_IDLE: begin
                    out_valid_q <= 1'b0;
                    if (start) begin
                        if (cfg_bad) begin
                            error_q <= 1'b1;
                        end else begin
                            error_q      <= 1'b0;
                            mode_q       <= pool_mode;
                            h_q          <= cfg_height;
                            w_q          <= cfg_width;
                            k_q          <= cfg_kernel;
                            s_q          <= cfg_stride;
                            p_q          <= cfg_pad;
                            in_r_q       <= '0;
                            in_c_q       <= '0;
                            win_top_r_q  <= '0;
                            win_left_c_q <= '0;
                            state_q      <= ST_CHECK;
                        end
                    end
                end

                ST_CHECK: begin
                    if ((win_top_r_q + k_ext) > h_pad_lim) begin
                        if (in_r_q < h_ext) begin
                            in_c_q  <= '0;
                            state_q <= ST_DRAIN;
                        end else begin
                            done_q  <= 1'b1;
                            state_q <= ST_IDLE;
                        end
                    end else if (need_more_row) begin
                        in_c_q  <= '0;
                        state_q <= ST_RECV;
                    end else begin
                        win_left_c_q    <= '0;
                        dr_q            <= '0;
                        dc_q            <= '0;
                        scan_issue_q    <= 1'b1;
                        rd_pipe_valid_q <= 1'b0;
                        max_q           <= '0;
                        sum_q           <= '0;
                        vcnt_q          <= '0;
                        state_q         <= ST_SCAN;
                    end
                end

                ST_RECV: begin
                    if (data_valid) begin
                        row_mem[wr_addr] <= data_in;
                        if (in_c_q == (w_ext - 1)) begin
                            in_c_q  <= '0;
                            in_r_q  <= in_r_q + 1;
                            state_q <= ST_CHECK;
                        end else begin
                            in_c_q <= in_c_q + 1;
                        end
                    end
                end

                ST_SCAN: begin
                    // Issue LUTRAM read (stage 0)
                    if (scan_issue_q) begin
                        rd_pix_q        <= row_mem[rd_addr];
                        rd_pipe_valid_q <= 1'b1;
                        rd_pipe_inb_q   <= in_bounds;
                        rd_pipe_last_q  <= scan_is_last;

                        if (scan_is_last) begin
                            scan_issue_q <= 1'b0;
                        end else if (dc_q == (k_q - 4'd1)) begin
                            dc_q <= '0;
                            dr_q <= dr_q + 4'd1;
                        end else begin
                            dc_q <= dc_q + 4'd1;
                        end
                    end else begin
                        rd_pipe_valid_q <= 1'b0;
                    end

                    // Reduce registered pixel (stage 1)
                    if (rd_pipe_valid_q) begin
                        max_q  <= max_cand;
                        sum_q  <= next_sum_pipe;
                        vcnt_q <= next_cnt_pipe;

                        if (rd_pipe_last_q) begin
                            rd_pipe_valid_q <= 1'b0;
                            if (!mode_q) begin
                                data_out_q  <= max_cand;
                                out_valid_q <= 1'b1;
                                state_q     <= ST_OUT;
                            end else begin
                                state_q <= ST_DIV_PREP;
                            end
                        end
                    end
                end

                ST_DIV_PREP: begin
                    div_neg_q  <= (sum_q < 0);
                    div_rem_q  <= '0;
                    div_quot_q <= round_sum_prep;
                    div_den_q  <= vcnt_q;
                    div_step_q <= SUM_W[4:0];
                    state_q    <= ST_DIV;
                end

                ST_DIV: begin
                    div_rem_q  <= div_rem_next;
                    div_quot_q <= div_quot_next;
                    if (div_step_q == 5'd1) begin
                        data_out_q  <= div_neg_q ? -$signed(div_quot_next[DATA_W-1:0])
                                                 :  $signed(div_quot_next[DATA_W-1:0]);
                        out_valid_q <= 1'b1;
                        state_q     <= ST_OUT;
                    end else begin
                        div_step_q <= div_step_q - 5'd1;
                    end
                end

                ST_OUT: begin
                    if (out_ready) begin
                        out_valid_q <= 1'b0;
                        if ((win_left_c_q + s_ext + k_ext) <= w_pad_lim) begin
                            win_left_c_q    <= win_left_c_q + s_ext;
                            dr_q            <= '0;
                            dc_q            <= '0;
                            scan_issue_q    <= 1'b1;
                            rd_pipe_valid_q <= 1'b0;
                            max_q           <= '0;
                            sum_q           <= '0;
                            vcnt_q          <= '0;
                            state_q         <= ST_SCAN;
                        end else begin
                            win_top_r_q <= win_top_r_q + s_ext;
                            state_q     <= ST_CHECK;
                        end
                    end
                end

                ST_DRAIN: begin
                    if (data_valid) begin
                        if (in_c_q == (w_ext - 1)) begin
                            in_c_q <= '0;
                            if (in_r_q == (h_ext - 1)) begin
                                done_q  <= 1'b1;
                                state_q <= ST_IDLE;
                            end else begin
                                in_r_q <= in_r_q + 1;
                            end
                        end else begin
                            in_c_q <= in_c_q + 1;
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
