`timescale 1ns/1ps

// Testbench: tb_fc_controller
// Verifies fc_controller.sv paired with fc_mac.sv and 1-cycle synchronous
// Member-1-compatible feature & weight/bias BRAM models against Python golden
// vectors (16 features x 9 classes), downstream backpressure stalls, invalid
// configuration errors, and reset.

module tb_fc_controller;

    localparam int MAX_FEATURES = 2048;
    localparam int MAX_CLASSES  = 16;
    localparam int FEAT_ADDR_W  = 12;
    localparam int WT_ADDR_W    = 12;
    localparam int CLASS_W      = $clog2(MAX_CLASSES);

    logic                    clk;
    logic                    rst_n;
    logic                    start;
    logic [FEAT_ADDR_W-1:0]  cfg_in_features;
    logic [CLASS_W:0]        cfg_out_classes;
    logic [FEAT_ADDR_W-1:0]  cfg_feat_base;
    logic [WT_ADDR_W-1:0]    cfg_wt_base;
    logic [WT_ADDR_W-1:0]    cfg_bias_base;

    logic                    feat_rd_en;
    logic [FEAT_ADDR_W-1:0]  feat_rd_addr;
    logic signed [7:0]       feat_rd_data;
    logic                    feat_rd_valid;

    logic                    wt_rd_en;
    logic [WT_ADDR_W-1:0]    wt_rd_addr;
    logic [31:0]             wt_rd_data;
    logic                    wt_rd_valid;

    logic                    mac_clear, mac_load_bias, mac_valid, mac_last;
    logic signed [31:0]      mac_bias_out;
    logic signed [7:0]       mac_feat_out, mac_weight_out;
    logic                    score_valid, score_ready;
    logic signed [31:0]      score_in;
    logic                    mac_overflow;

    logic [CLASS_W-1:0]      class_idx_out;
    logic                    class_score_valid;
    logic                    class_score_last;
    logic                    class_score_ready;
    logic signed [31:0]      class_score_out;
    logic                    busy, done, error;

    fc_controller #(
        .MAX_FEATURES (MAX_FEATURES),
        .MAX_CLASSES  (MAX_CLASSES),
        .FEAT_ADDR_W  (FEAT_ADDR_W),
        .WT_ADDR_W    (WT_ADDR_W)
    ) dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .start             (start),
        .cfg_in_features   (cfg_in_features),
        .cfg_out_classes   (cfg_out_classes),
        .cfg_feat_base     (cfg_feat_base),
        .cfg_wt_base       (cfg_wt_base),
        .cfg_bias_base     (cfg_bias_base),
        .feat_rd_en        (feat_rd_en),
        .feat_rd_addr      (feat_rd_addr),
        .feat_rd_data      (feat_rd_data),
        .feat_rd_valid     (feat_rd_valid),
        .wt_rd_en          (wt_rd_en),
        .wt_rd_addr        (wt_rd_addr),
        .wt_rd_data        (wt_rd_data),
        .wt_rd_valid       (wt_rd_valid),
        .mac_clear         (mac_clear),
        .mac_load_bias     (mac_load_bias),
        .mac_valid         (mac_valid),
        .mac_last          (mac_last),
        .mac_bias_out      (mac_bias_out),
        .mac_feat_out      (mac_feat_out),
        .mac_weight_out    (mac_weight_out),
        .score_valid       (score_valid),
        .score_ready       (score_ready),
        .score_in          (score_in),
        .class_idx_out     (class_idx_out),
        .class_score_valid (class_score_valid),
        .class_score_last  (class_score_last),
        .class_score_ready (class_score_ready),
        .class_score_out   (class_score_out),
        .busy              (busy),
        .done              (done),
        .error             (error)
    );

    fc_mac u_mac (
        .clk          (clk),
        .rst_n        (rst_n),
        .clear_acc    (mac_clear),
        .load_bias    (mac_load_bias),
        .bias_in      (mac_bias_out),
        .mac_valid    (mac_valid),
        .mac_last     (mac_last),
        .feat_in      (mac_feat_out),
        .weight_in    (mac_weight_out),
        .result_valid (score_valid),
        .result_ready (score_ready),
        .acc_out      (score_in),
        .overflow     (mac_overflow)
    );

    // Emulated Member 1 1-cycle synchronous feature_map_buffer & weight_buffer
    logic signed [7:0] feat_mem [0:4095];
    logic signed [7:0] wt_mem   [0:4095];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            feat_rd_valid <= 1'b0;
            feat_rd_data  <= '0;
            wt_rd_valid   <= 1'b0;
            wt_rd_data    <= '0;
        end else begin
            feat_rd_valid <= feat_rd_en;
            if (feat_rd_en)
                feat_rd_data <= feat_mem[feat_rd_addr];

            wt_rd_valid <= wt_rd_en;
            if (wt_rd_en) begin
                wt_rd_data[7:0]   <= (wt_rd_addr + 0 < 4096) ? wt_mem[wt_rd_addr + 0] : 8'd0;
                wt_rd_data[15:8]  <= (wt_rd_addr + 1 < 4096) ? wt_mem[wt_rd_addr + 1] : 8'd0;
                wt_rd_data[23:16] <= (wt_rd_addr + 2 < 4096) ? wt_mem[wt_rd_addr + 2] : 8'd0;
                wt_rd_data[31:24] <= (wt_rd_addr + 3 < 4096) ? wt_mem[wt_rd_addr + 3] : 8'd0;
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
        rst_n             = 1'b0;
        start             = 1'b0;
        cfg_in_features   = '0;
        cfg_out_classes   = '0;
        cfg_feat_base     = '0;
        cfg_wt_base       = '0;
        cfg_bias_base     = '0;
        class_score_ready = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    int                 fd, rc;
    int                 n_feat, n_cls, exp_best;
    logic signed [7:0]  tmp_b;
    logic signed [31:0] tmp_w32;
    logic signed [31:0] exp_scores [0:15];
    int                 seen_cls;
    int                 stall_cyc;
    logic               saw_done;

    initial begin
        $dumpfile("simulation/waveforms/tb_fc_controller.vcd");
        $dumpvars(0, tb_fc_controller);
        $display("=== tb_fc_controller ===");

        for (int i = 0; i < 4096; i++) begin
            feat_mem[i] = 8'sd0;
            wt_mem[i]   = 8'sd0;
        end

        fd = $fopen("python_reference/fc_vectors.hex", "r");
        if (fd == 0) begin
            $display("FAIL: Could not open python_reference/fc_vectors.hex");
            $finish;
        end
        rc = $fscanf(fd, "%d %d %d\n", n_feat, n_cls, exp_best);
        // Load features at base 100
        for (int i = 0; i < n_feat; i++) begin
            rc = $fscanf(fd, "%h", tmp_b);
            feat_mem[100 + i] = tmp_b;
        end
        // Load weights at base 200
        for (int i = 0; i < n_feat * n_cls; i++) begin
            rc = $fscanf(fd, "%h", tmp_b);
            wt_mem[200 + i] = tmp_b;
        end
        // Load 32-bit little-endian biases at base 600
        for (int c = 0; c < n_cls; c++) begin
            rc = $fscanf(fd, "%h", tmp_w32);
            wt_mem[600 + c*4 + 0] = tmp_w32[7:0];
            wt_mem[600 + c*4 + 1] = tmp_w32[15:8];
            wt_mem[600 + c*4 + 2] = tmp_w32[23:16];
            wt_mem[600 + c*4 + 3] = tmp_w32[31:24];
        end
        for (int c = 0; c < n_cls; c++) begin
            rc = $fscanf(fd, "%h", exp_scores[c]);
        end
        $fclose(fd);

        // T1: Reset checks
        do_reset();
        check(busy === 1'b0 && done === 1'b0 && error === 1'b0 && class_score_valid === 1'b0,
              "T1 reset state");

        // T2: Full 16x9 FC execution with non-zero base addresses + downstream stall
        @(negedge clk);
        cfg_in_features = n_feat[FEAT_ADDR_W-1:0];
        cfg_out_classes = n_cls[CLASS_W:0];
        cfg_feat_base   = 12'd100;
        cfg_wt_base     = 12'd200;
        cfg_bias_base   = 12'd600;
        start           = 1'b1;
        @(posedge clk);
        #1;
        check(busy === 1'b1 && error === 1'b0, "T2 started");

        @(negedge clk);
        start     = 1'b0;
        seen_cls  = 0;
        stall_cyc = 0;
        saw_done  = 1'b0;

        while (!saw_done) begin
            logic out_fire;
            logic [CLASS_W-1:0] snap_idx;
            logic signed [31:0] snap_score;
            logic snap_last;

            @(negedge clk);
            if (class_score_valid && seen_cls == 2 && stall_cyc < 3) begin
                class_score_ready = 1'b0;
                stall_cyc++;
            end else begin
                class_score_ready = 1'b1;
            end

            #1;
            out_fire   = class_score_valid && class_score_ready;
            snap_idx   = class_idx_out;
            snap_score = class_score_out;
            snap_last  = class_score_last;

            @(posedge clk);
            #1;
            if (out_fire) begin
                check(snap_idx === seen_cls[CLASS_W-1:0],
                      $sformatf("T2 class idx got=%0d exp=%0d", snap_idx, seen_cls));
                check(snap_score === exp_scores[seen_cls],
                      $sformatf("T2 score[%0d] got=%0d exp=%0d",
                                seen_cls, snap_score, exp_scores[seen_cls]));
                check(snap_last === (seen_cls == n_cls - 1),
                      $sformatf("T2 class_score_last at idx=%0d", seen_cls));
                seen_cls++;
            end
            if (done)
                saw_done = 1'b1;
        end

        check(seen_cls == n_cls, $sformatf("T2 received all %0d classes", n_cls));
        check(mac_overflow === 1'b0, "T2 no MAC overflow");

        // T3: Invalid config (0 features or > MAX_CLASSES) asserts error
        @(negedge clk);
        cfg_in_features = 12'd0;
        start           = 1'b1;
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T3 cfg_in_features=0 sets error");

        @(negedge clk);
        cfg_in_features = 12'd16;
        cfg_out_classes = 5'd17;
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T3 cfg_out_classes=17 sets error");
        @(negedge clk);
        start = 1'b0;

        if (errors == 0)
            $display("PASS: tb_fc_controller (%0d checks passed)", checks);
        else
            $display("FAIL: tb_fc_controller (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #100000;
        $display("FAIL: tb_fc_controller watchdog timeout");
        $finish;
    end

endmodule
