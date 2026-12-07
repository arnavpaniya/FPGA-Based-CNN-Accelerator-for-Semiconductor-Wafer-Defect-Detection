`timescale 1ns/1ps

module tb_full_cnn_inference;
    localparam int FMAP_ADDR_W = 16;
    localparam int WT_ADDR_W   = 19;
    localparam int WT_BYTES    = 299081;
    localparam int BIAS_BYTES  = 298;
    localparam int IN_BYTES    = 2304;

    logic clk, rst_n;
    logic start, busy, done, error;
    logic in_wr_en;
    logic [FMAP_ADDR_W-1:0] in_wr_addr;
    logic signed [7:0] in_wr_data;
    logic wt_wr_en;
    logic [WT_ADDR_W-1:0] wt_wr_addr;
    logic signed [7:0] wt_wr_data;
    logic class_valid;
    logic [3:0] predicted_class;
    wire signed [63:0] class_scores [0:8];

    logic [7:0] wt_mem   [0:WT_BYTES-1];
    logic [7:0] bias_mem [0:BIAS_BYTES-1];
    logic [7:0] in_mem   [0:IN_BYTES-1];
    logic [63:0] exp_scores [0:8];
    logic [7:0] fc1_relu_mem [0:127];

    int mismatches = 0;
    int cycle_count = 0;

    cnn_accelerator_top #(
        .FMAP_ADDR_W(FMAP_ADDR_W),
        .WT_ADDR_W(WT_ADDR_W)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .start(start), .busy(busy), .done(done), .error(error),
        .in_wr_en(in_wr_en), .in_wr_addr(in_wr_addr), .in_wr_data(in_wr_data),
        .wt_wr_en(wt_wr_en), .wt_wr_addr(wt_wr_addr), .wt_wr_data(wt_wr_data),
        .class_valid(class_valid), .predicted_class(predicted_class), .class_scores(class_scores)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    always_ff @(posedge clk) begin
        if (!rst_n) cycle_count <= 0;
        else if (busy) cycle_count <= cycle_count + 1;
    end

    // Temporary FC2 unknown-input and final-score diagnostics.
    always @(posedge clk) begin
        if (rst_n) begin
            if (dut.u_ctrl.state_q == 5'd16 &&
                dut.u_ctrl.fc2_in_ready) begin

                if ((^dut.u_ctrl.fc2_feat_q) === 1'bx ||
                    (^dut.u_ctrl.fc2_wt_q) === 1'bx) begin
                    $display("FC2 UNKNOWN INPUT class=%0d idx=%0d feature=%h weight=%h",
                        dut.u_ctrl.fc2_cls_q,
                        dut.u_ctrl.fc2_feat_idx_q,
                        dut.u_ctrl.fc2_feat_q,
                        dut.u_ctrl.fc2_wt_q);
                end

                if (dut.u_ctrl.fc2_feat_idx_q == 8'd127) begin
                    $display("FC2 FINAL TERM class=%0d feat=%h wt=%h product=%h acc_before=%h acc_next=%h overflow=%b",
                        dut.u_ctrl.fc2_cls_q,
                        dut.u_ctrl.fc2_feat_q,
                        dut.u_ctrl.fc2_wt_q,
                        dut.u_fc2.product,
                        dut.u_fc2.accumulator_q,
                        dut.u_fc2.accumulator_next,
                        dut.u_fc2.accumulator_overflow);
                    $display("FC2 ARITH class=%0d bias=%h mac_mult=%h bias_mult=%h mac_product=%h bias_product=%h combined=%h",
                        dut.u_ctrl.fc2_cls_q,
                        dut.u_fc2.bias_q_reg,
                        dut.u_fc2.mac_multiplier_q,
                        dut.u_fc2.bias_multiplier_q,
                        dut.u_fc2.mac_product,
                        dut.u_fc2.bias_product,
                        dut.u_fc2.combined_score);
                end
            end

            if (dut.u_fc2.score_valid) begin
                $display("FC2 SCORE VALID score=%h error=%b",
                    dut.u_fc2.score, dut.u_fc2.error);
            end
        end
    end

    initial begin
        $readmemh("exports/wafer_dsc_fpga_hw_v1/weights_hw_tiled_int8.mem", wt_mem);
        $readmemh("exports/wafer_dsc_fpga_hw_v1/biases_int8.mem", bias_mem);
        $readmemh("exports/wafer_dsc_fpga_v1/golden_vectors/sample_00_none/input_int8.mem", in_mem);
        $readmemh("exports/wafer_dsc_fpga_v1/golden_vectors/sample_00_none/fc2_scores_q30.mem", exp_scores);
        $readmemh("exports/wafer_dsc_fpga_v1/golden_vectors/sample_00_none/fc1_relu_int8.mem", fc1_relu_mem);

        rst_n = 1'b0;
        start = 1'b0;
        in_wr_en = 1'b0;
        in_wr_addr = '0;
        in_wr_data = '0;
        wt_wr_en = 1'b0;
        wt_wr_addr = '0;
        wt_wr_data = '0;

        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        for (int i = 0; i < WT_BYTES; i++) begin
            @(negedge clk);
            wt_wr_en   = 1'b1;
            wt_wr_addr = i[WT_ADDR_W-1:0];
            wt_wr_data = $signed(wt_mem[i]);
        end
        for (int i = 0; i < BIAS_BYTES; i++) begin
            @(negedge clk);
            wt_wr_en   = 1'b1;
            wt_wr_addr = WT_BYTES + i;
            wt_wr_data = $signed(bias_mem[i]);
        end
        @(negedge clk);
        wt_wr_en = 1'b0;

        for (int i = 0; i < IN_BYTES; i++) begin
            @(negedge clk);
            in_wr_en   = 1'b1;
            in_wr_addr = i[FMAP_ADDR_W-1:0];
            in_wr_data = $signed(in_mem[i]);
        end
        @(negedge clk);
        in_wr_en = 1'b0;

        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;

        wait (done || error);
        @(negedge clk);

        $display("========== FC1 BANK 1 DIAGNOSTIC ==========");
        begin : check_fc1_bank
            integer bank_mismatches;
            bank_mismatches = 0;
            for (int i = 0; i < 128; i++) begin
                if (dut.u_fmap_buf.gen_segment[0].bank1_mem[i] !== $signed(fc1_relu_mem[i])) begin
                    if (bank_mismatches < 12)
                        $display("FC1 BANK MISMATCH addr=%0d actual=%0d (0x%02h) expected=%0d (0x%02h)",
                            i, dut.u_fmap_buf.gen_segment[0].bank1_mem[i], dut.u_fmap_buf.gen_segment[0].bank1_mem[i],
                            $signed(fc1_relu_mem[i]), fc1_relu_mem[i]);
                    bank_mismatches++;
                end
            end
            $display("FC1 bank 1 mismatches: %0d / 128", bank_mismatches);
        end
        $display("============================================");

        $display("=== FULL CNN INFERENCE REPORT (sample_00_none) ===");
        $display("Total active cycles : %0d", cycle_count);
        $display("Error flag          : %0b", error);
        $display("Class valid         : %0b", class_valid);
        $display("Predicted class     : %0d (expected 0 = none)", predicted_class);

        if (error) begin
            $display("FAIL: Accelerator reported error!");
            mismatches++;
        end
        if (!class_valid) begin
            $display("FAIL: class_valid not asserted!");
            mismatches++;
        end
        if (predicted_class !== 4'd0) begin
            $display("FAIL: predicted_class mismatch!");
            mismatches++;
        end

        $display("========== CONTROLLER INTERNAL SCORE ARRAY ==========");
        for (int c = 0; c < 9; c++) begin
            $display("class %0d: controller=%h top=%h testbench=%h",
                c, dut.u_ctrl.class_scores[c],
                dut.class_scores[c], class_scores[c]);
        end
        $display("======================================================");

        for (int c = 0; c < 9; c++) begin
            if (class_scores[c] !== $signed(exp_scores[c])) begin
                $display("FAIL class %0d: got %0d (0x%016h), expected %0d (0x%016h)",
                         c, class_scores[c], class_scores[c], $signed(exp_scores[c]), exp_scores[c]);
                mismatches++;
            end else begin
                $display("PASS class %0d: %0d", c, class_scores[c]);
            end
        end

        if (mismatches == 0)
            $display("PASS: Full CNN inference matched golden reference with 0 mismatches!");
        else
            $display("FAIL: %0d mismatches!", mismatches);
        $finish;
    end

    initial begin
        #500000000;
        $display("FAIL: Simulation timeout!");
        $finish;
    end
endmodule
