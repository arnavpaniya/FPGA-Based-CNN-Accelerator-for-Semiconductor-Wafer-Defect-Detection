`timescale 1ns/1ps

// Testbench: tb_member3_postprocess_top
// End-to-end integration verification of member3_postprocess_top.sv:
//   Phase A (Conv Post-Processing):
//     Streams 2 channels x 4x4 INT32 convolution accumulators + per-channel
//     biases -> bias_adder -> requantizer -> activation_unit(ReLU) ->
//     pooling_unit (2x2 MaxPool stride 2) -> writes 2x2x2 = 8 INT8 features
//     into an emulated Member 1 bram_controller (with realistic 1-cycle wait
//     states).
//   Phase B (FC Classification):
//     Reads those 8 pooled INT8 features from the emulated Member 1 BRAM +
//     8x9 weights & 9 biases from emulated Member 1 weight_buffer ->
//     fc_controller + fc_mac -> argmax_unit -> class_output -> checks
//     predicted_class and all 9 class scores against exact expected values!

module tb_member3_postprocess_top;

    localparam int DATA_W       = 8;
    localparam int ACC_W        = 32;
    localparam int MULT_W       = 32;
    localparam int SHIFT_W      = 6;
    localparam int MAX_H        = 48;
    localparam int MAX_W        = 48;
    localparam int MAX_K        = 4;
    localparam int MAX_C        = 16;
    localparam int MAX_FEATURES = 256;
    localparam int MAX_CLASSES  = 9;
    localparam int FEAT_ADDR_W  = 12;
    localparam int WT_ADDR_W    = 12;
    localparam int CLASS_W      = $clog2(MAX_CLASSES);

    logic                           clk, rst_n;
    logic                           start, mode_fc;
    logic [1:0]                     act_sel;
    logic                           pool_en, pool_mode, gap_en;
    logic [7:0]                     cfg_height, cfg_width;
    logic [9:0]                     cfg_channels;
    logic [3:0]                     cfg_kernel, cfg_stride;
    logic [2:0]                     cfg_pad;
    logic [FEAT_ADDR_W:0]           cfg_out_elems;
    logic [FEAT_ADDR_W-1:0]         cfg_pp_wr_base;

    logic signed [MULT_W-1:0]       quant_mult;
    logic [SHIFT_W-1:0]             quant_shift;
    logic signed [DATA_W-1:0]       quant_out_zp;
    logic [16:0]                    gap_inv_mult;
    logic [5:0]                     gap_inv_shift;

    logic [FEAT_ADDR_W-1:0]         cfg_fc_in_features;
    logic [CLASS_W:0]               cfg_fc_out_classes;
    logic [FEAT_ADDR_W-1:0]         cfg_fc_feat_base;
    logic [WT_ADDR_W-1:0]           cfg_fc_wt_base;
    logic [WT_ADDR_W-1:0]           cfg_fc_bias_base;

    logic                           conv_acc_valid, conv_acc_ready;
    logic signed [ACC_W-1:0]        conv_acc_in, conv_bias_in;

    logic                           pp_wr_en;
    logic [FEAT_ADDR_W-1:0]         pp_wr_addr;
    logic signed [DATA_W-1:0]       pp_wr_data;
    logic                           pp_wr_ready;

    logic                           feat_rd_en;
    logic [FEAT_ADDR_W-1:0]         feat_rd_addr;
    logic signed [DATA_W-1:0]       feat_rd_data;
    logic                           feat_rd_valid;

    logic                           wt_rd_en;
    logic [WT_ADDR_W-1:0]           wt_rd_addr;
    logic [31:0]                    wt_rd_data;
    logic                           wt_rd_valid;

    logic                           class_out_valid, class_out_ready;
    logic [CLASS_W-1:0]             predicted_class;
    logic [MAX_CLASSES*32-1:0]      class_scores;
    logic                           busy, done, error;

    member3_postprocess_top #(
        .DATA_W       (DATA_W),
        .ACC_W        (ACC_W),
        .MULT_W       (MULT_W),
        .SHIFT_W      (SHIFT_W),
        .ROUND_MODE   (0),
        .MAX_H        (MAX_H),
        .MAX_W        (MAX_W),
        .MAX_K        (MAX_K),
        .MAX_C        (MAX_C),
        .MAX_FEATURES (MAX_FEATURES),
        .MAX_CLASSES  (MAX_CLASSES),
        .FEAT_ADDR_W  (FEAT_ADDR_W),
        .WT_ADDR_W    (WT_ADDR_W),
        .ENABLE_POOL  (1'b1),
        .ENABLE_GAP   (1'b1)
    ) dut (
        .clk                (clk),
        .rst_n              (rst_n),
        .start              (start),
        .mode_fc            (mode_fc),
        .act_sel            (act_sel),
        .pool_en            (pool_en),
        .pool_mode          (pool_mode),
        .gap_en             (gap_en),
        .cfg_height         (cfg_height),
        .cfg_width          (cfg_width),
        .cfg_channels       (cfg_channels),
        .cfg_kernel         (cfg_kernel),
        .cfg_stride         (cfg_stride),
        .cfg_pad            (cfg_pad),
        .cfg_out_elems      (cfg_out_elems),
        .cfg_pp_wr_base     (cfg_pp_wr_base),
        .quant_mult         (quant_mult),
        .quant_shift        (quant_shift),
        .quant_out_zp       (quant_out_zp),
        .gap_inv_mult       (gap_inv_mult),
        .gap_inv_shift      (gap_inv_shift),
        .cfg_fc_in_features (cfg_fc_in_features),
        .cfg_fc_out_classes (cfg_fc_out_classes),
        .cfg_fc_feat_base   (cfg_fc_feat_base),
        .cfg_fc_wt_base     (cfg_fc_wt_base),
        .cfg_fc_bias_base   (cfg_fc_bias_base),
        .conv_acc_valid     (conv_acc_valid),
        .conv_acc_ready     (conv_acc_ready),
        .conv_acc_in        (conv_acc_in),
        .conv_bias_in       (conv_bias_in),
        .pp_wr_en           (pp_wr_en),
        .pp_wr_addr         (pp_wr_addr),
        .pp_wr_data         (pp_wr_data),
        .pp_wr_ready        (pp_wr_ready),
        .feat_rd_en         (feat_rd_en),
        .feat_rd_addr       (feat_rd_addr),
        .feat_rd_data       (feat_rd_data),
        .feat_rd_valid      (feat_rd_valid),
        .wt_rd_en           (wt_rd_en),
        .wt_rd_addr         (wt_rd_addr),
        .wt_rd_data         (wt_rd_data),
        .wt_rd_valid        (wt_rd_valid),
        .class_out_valid    (class_out_valid),
        .class_out_ready    (class_out_ready),
        .predicted_class    (predicted_class),
        .class_scores       (class_scores),
        .busy               (busy),
        .done               (done),
        .error              (error)
    );

    // Emulated Member 1 BRAMs (feature_map_buffer + weight_buffer)
    logic signed [7:0] fmap_bram [0:4095];
    logic signed [7:0] wt_bram   [0:4095];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            feat_rd_valid <= 1'b0;
            feat_rd_data  <= '0;
            wt_rd_valid   <= 1'b0;
            wt_rd_data    <= '0;
        end else begin
            if (pp_wr_en && pp_wr_ready)
                fmap_bram[pp_wr_addr] <= pp_wr_data;

            feat_rd_valid <= feat_rd_en;
            if (feat_rd_en)
                feat_rd_data <= fmap_bram[feat_rd_addr];

            wt_rd_valid <= wt_rd_en;
            if (wt_rd_en) begin
                wt_rd_data[7:0]   <= wt_bram[wt_rd_addr + 0];
                wt_rd_data[15:8]  <= wt_bram[wt_rd_addr + 1];
                wt_rd_data[23:16] <= wt_bram[wt_rd_addr + 2];
                wt_rd_data[31:24] <= wt_bram[wt_rd_addr + 3];
            end
        end
    end

    initial clk = 1'b0;
    always #5 clk = ~clk;

    int checks = 0;
    int errors = 0;

    task automatic check(input logic cond, input string msg);
        checks++;
        if (!cond) begin
            errors++;
            $display("  FAIL [%0t]: %s", $time, msg);
        end
    endtask

    task automatic do_reset();
        rst_n              = 1'b0;
        start              = 1'b0;
        mode_fc            = 1'b0;
        act_sel            = 2'b01;
        pool_en            = 1'b0;
        pool_mode          = 1'b0;
        gap_en             = 1'b0;
        cfg_height         = 8'd4;
        cfg_width          = 8'd4;
        cfg_channels       = 10'd2;
        cfg_kernel         = 4'd2;
        cfg_stride         = 4'd2;
        cfg_pad            = 3'd0;
        cfg_out_elems      = '0;
        cfg_pp_wr_base     = 12'd16;
        quant_mult         = 32'sd1;
        quant_shift        = 6'd2; // divide by 4
        quant_out_zp       = 8'sd0;
        gap_inv_mult       = 17'd1;
        gap_inv_shift      = 6'd0;
        cfg_fc_in_features = 12'd8;
        cfg_fc_out_classes = 5'd9;
        cfg_fc_feat_base   = 12'd16;
        cfg_fc_wt_base     = 12'd0;
        cfg_fc_bias_base   = 12'd256;
        conv_acc_valid     = 1'b0;
        conv_acc_in        = '0;
        conv_bias_in       = '0;
        pp_wr_ready        = 1'b1;
        class_out_ready    = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [31:0] conv_in  [0:31];
    logic signed [31:0] conv_bs  [0:31];
    logic signed [7:0]  exp_pool [0:7];
    logic signed [31:0] exp_fc_scores [0:8];
    int                 in_idx;
    logic               saw_done;

    initial begin
        $dumpfile("simulation/waveforms/tb_member3_postprocess_top.vcd");
        $dumpvars(0, tb_member3_postprocess_top);
        $display("=== tb_member3_postprocess_top ===");

        for (int i = 0; i < 4096; i++) begin
            fmap_bram[i] = 8'sd0;
            wt_bram[i]   = 8'sd0;
        end

        // Prepare 2 channels x 4x4 Conv outputs:
        // Ch0 bias = +4; raw accs after (+4) and (/4) + ReLU:
        //   Row0: [-12,  8,  16, 20] -> bias -> [-8, 12, 20, 24] -> /4 -> [-2, 3, 5, 6] -> ReLU -> [0, 3, 5, 6]
        //   Row1: [  0, 36,  -4,  4] -> bias -> [ 4, 40,  0,  8] -> /4 -> [ 1,10, 0, 2] -> ReLU -> [1,10, 0, 2]
        //   Row2: [ 40, 12,  80,  0] -> bias -> [44, 16, 84,  4] -> /4 -> [11, 4,21, 1] -> ReLU -> [11,4,21, 1]
        //   Row3: [-40,-20,  28, 12] -> bias -> [-36,-16,32, 16] -> /4 -> [-9,-4, 8, 4] -> ReLU -> [0, 0, 8, 4]
        // 2x2 MaxPool Ch0 => [10, 6, 11, 21]
        // Ch1 bias = -8; all chosen nicely divisible by 4:
        //   Row0: [20, 48, 12, 24] -> [-8] -> [12,40, 4,16] -> /4 -> [3,10, 1, 4]
        //   Row1: [ 4,  0, 60,  8] -> [-8] -> [-4,-8,52, 0] -> /4 -> [-1,-2,13,0] -> ReLU -> [0, 0, 13, 0]
        //   Row2: [ 8, 16, 100,12] -> [-8] -> [ 0, 8,92, 4] -> /4 -> [0, 2, 23, 1]
        //   Row3: [36, 12, 20,  8] -> [-8] -> [28, 4,12, 0] -> /4 -> [7, 1,  3, 0]
        // 2x2 MaxPool Ch1 => [10, 13, 7, 23]
        conv_in[0]  = -12; conv_in[1]  =  8; conv_in[2]  = 16; conv_in[3]  = 20;
        conv_in[4]  =   0; conv_in[5]  = 36; conv_in[6]  = -4; conv_in[7]  =  4;
        conv_in[8]  =  40; conv_in[9]  = 12; conv_in[10] = 80; conv_in[11] =  0;
        conv_in[12] = -40; conv_in[13] =-20; conv_in[14] = 28; conv_in[15] = 12;
        for (int i = 0; i < 16; i++) conv_bs[i] = 32'sd4;

        conv_in[16] =  20; conv_in[17] = 48; conv_in[18] =  12; conv_in[19] = 24;
        conv_in[20] =   4; conv_in[21] =  0; conv_in[22] =  60; conv_in[23] =  8;
        conv_in[24] =   8; conv_in[25] = 16; conv_in[26] = 100; conv_in[27] = 12;
        conv_in[28] =  36; conv_in[29] = 12; conv_in[30] =  20; conv_in[31] =  8;
        for (int i = 16; i < 32; i++) conv_bs[i] = -32'sd8;

        exp_pool[0] = 8'sd10; exp_pool[1] = 8'sd6;  exp_pool[2] = 8'sd11; exp_pool[3] = 8'sd21;
        exp_pool[4] = 8'sd10; exp_pool[5] = 8'sd13; exp_pool[6] = 8'sd7;  exp_pool[7] = 8'sd23;

        // Load FC weights (8 features x 9 classes):
        // Class c has all weights = (c - 3) and bias = c * 100 (except Class 6 has huge weight +10)
        for (int c = 0; c < 9; c++) begin
            int w_val;
            int b_val;
            int sum_feat;
            w_val = (c == 6) ? 10 : (c - 3);
            b_val = c * 100 - 500;
            sum_feat = 0;
            for (int f = 0; f < 8; f++) begin
                wt_bram[c*8 + f] = w_val[7:0];
                sum_feat += exp_pool[f];
            end
            wt_bram[256 + c*4 + 0] = b_val[7:0];
            wt_bram[256 + c*4 + 1] = b_val[15:8];
            wt_bram[256 + c*4 + 2] = b_val[23:16];
            wt_bram[256 + c*4 + 3] = b_val[31:24];
            exp_fc_scores[c] = sum_feat * w_val + b_val;
        end
        // sum_feat = 10+6+11+21 + 10+13+7+23 = 101; Class 6 = 101*10 + 100 = 1110 (highest!)

        do_reset();
        check(busy === 1'b0 && done === 1'b0 && error === 1'b0, "T1 reset state");

        // ---------------------------------------------------------------------
        // Phase A: Run Conv Post-Processing -> Pooling -> BRAM Writeback
        // ---------------------------------------------------------------------
        @(negedge clk);
        mode_fc        = 1'b0;
        act_sel        = 2'b01; // ReLU
        pool_en        = 1'b1;
        pool_mode      = 1'b0;  // MaxPool
        gap_en         = 1'b0;
        cfg_pp_wr_base = 12'd16;
        start          = 1'b1;
        @(posedge clk);
        #1;
        check(busy === 1'b1 && error === 1'b0, "Phase A started");

        @(negedge clk);
        start    = 1'b0;
        in_idx   = 0;
        saw_done = 1'b0;

        while (!saw_done) begin
            logic in_fire;
            @(negedge clk);
            if (in_idx < 32) begin
                conv_acc_valid = 1'b1;
                conv_acc_in    = conv_in[in_idx];
                conv_bias_in   = conv_bs[in_idx];
            end else begin
                conv_acc_valid = 1'b0;
                conv_acc_in    = '0;
                conv_bias_in   = '0;
            end
            #1;
            in_fire = conv_acc_valid && conv_acc_ready;
            @(posedge clk);
            #1;
            if (in_fire)
                in_idx++;
            if (done)
                saw_done = 1'b1;
        end

        conv_acc_valid = 1'b0;
        check(in_idx == 32, "Phase A consumed all 32 conv outputs");
        check(error === 1'b0, "Phase A no errors");
        for (int i = 0; i < 8; i++) begin
            check(fmap_bram[16 + i] === exp_pool[i],
                  $sformatf("Phase A BRAM[%0d]: got=%0d exp=%0d", 16+i, fmap_bram[16+i], exp_pool[i]));
        end

        // ---------------------------------------------------------------------
        // Phase B: Run FC Classification on the pooled features in BRAM
        // ---------------------------------------------------------------------
        @(negedge clk);
        mode_fc = 1'b1;
        start   = 1'b1;
        @(posedge clk);
        #1;
        check(busy === 1'b1 && error === 1'b0, "Phase B started");

        @(negedge clk);
        start    = 1'b0;
        saw_done = 1'b0;
        while (!saw_done) begin
            @(posedge clk);
            #1;
            if (done)
                saw_done = 1'b1;
        end

        check(class_out_valid === 1'b1, "Phase B class_out_valid=1");
        check(predicted_class === 4'd6, $sformatf("Phase B predicted_class got=%0d exp=6", predicted_class));
        check(error === 1'b0, "Phase B no errors");
        for (int c = 0; c < 9; c++) begin
            check($signed(class_scores[c*32 +: 32]) === exp_fc_scores[c],
                  $sformatf("Phase B score[%0d] got=%0d exp=%0d",
                            c, $signed(class_scores[c*32 +: 32]), exp_fc_scores[c]));
        end

        // Accept output via class_out_ready
        @(negedge clk);
        class_out_ready = 1'b1;
        @(posedge clk);
        #1;
        check(class_out_valid === 1'b0, "Phase B class_out_valid cleared on accept");

        if (errors == 0)
            $display("PASS: tb_member3_postprocess_top (%0d checks passed)", checks);
        else
            $display("FAIL: tb_member3_postprocess_top (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #100000;
        $display("FAIL: tb_member3_postprocess_top watchdog timeout");
        $finish;
    end

endmodule
