`timescale 1ns/1ps

// Testbench: tb_pooling_unit
// Verifies pooling_unit.sv against Python golden reference cases (Max & Avg,
// various K/S/P including padding P>0 and odd H/W row draining), backpressure
// stalls, invalid configs, and reset.

module tb_pooling_unit;

    localparam int DATA_W = 8;
    localparam int MAX_W  = 48;
    localparam int MAX_H  = 48;
    localparam int MAX_K  = 4;
    localparam int DIM_W  = 8;

    logic                     clk;
    logic                     rst_n;
    logic                     start;
    logic                     pool_mode;
    logic [DIM_W-1:0]         cfg_height;
    logic [DIM_W-1:0]         cfg_width;
    logic [3:0]               cfg_kernel;
    logic [3:0]               cfg_stride;
    logic [2:0]               cfg_pad;
    logic                     data_valid;
    logic                     data_ready;
    logic signed [DATA_W-1:0] data_in;
    logic                     out_valid;
    logic                     out_ready;
    logic signed [DATA_W-1:0] data_out;
    logic                     busy;
    logic                     done;
    logic                     error;

    pooling_unit #(
        .DATA_W    (DATA_W),
        .MAX_W     (MAX_W),
        .MAX_H     (MAX_H),
        .MAX_K     (MAX_K),
        .DIM_W     (DIM_W),
        .AVG_ROUND (1'b1)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .start      (start),
        .pool_mode  (pool_mode),
        .cfg_height (cfg_height),
        .cfg_width  (cfg_width),
        .cfg_kernel (cfg_kernel),
        .cfg_stride (cfg_stride),
        .cfg_pad    (cfg_pad),
        .data_valid (data_valid),
        .data_ready (data_ready),
        .data_in    (data_in),
        .out_valid  (out_valid),
        .out_ready  (out_ready),
        .data_out   (data_out),
        .busy       (busy),
        .done       (done),
        .error      (error)
    );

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
        rst_n      = 1'b0;
        start      = 1'b0;
        pool_mode  = 1'b0;
        cfg_height = '0;
        cfg_width  = '0;
        cfg_kernel = '0;
        cfg_stride = '0;
        cfg_pad    = '0;
        data_valid = 1'b0;
        data_in    = '0;
        out_ready  = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [7:0] in_arr  [0:255];
    logic signed [7:0] exp_arr [0:255];

    task automatic run_case(
        input int c_idx,
        input int mode_b,
        input int h,
        input int w,
        input int k,
        input int s,
        input int p,
        input int out_h,
        input int out_w,
        input bit stall_out
    );
        int in_idx;
        int out_idx;
        int total_in;
        int total_out;
        int stall_cnt;
        logic saw_done;

        total_in  = h * w;
        total_out = out_h * out_w;
        in_idx    = 0;
        out_idx   = 0;
        saw_done  = 1'b0;
        stall_cnt = 0;

        @(negedge clk);
        pool_mode  = mode_b[0];
        cfg_height = h[DIM_W-1:0];
        cfg_width  = w[DIM_W-1:0];
        cfg_kernel = k[3:0];
        cfg_stride = s[3:0];
        cfg_pad    = p[2:0];
        start      = 1'b1;
        @(posedge clk);
        #1;
        check(busy === 1'b1 && error === 1'b0,
              $sformatf("Case %0d: started without error", c_idx));

        @(negedge clk);
        start = 1'b0;

        while (!saw_done) begin
            logic in_fire;
            logic out_fire;
            logic signed [DATA_W-1:0] out_snap;

            @(negedge clk);
            if (in_idx < total_in) begin
                data_valid = 1'b1;
                data_in    = in_arr[in_idx];
            end else begin
                data_valid = 1'b0;
                data_in    = '0;
            end

            if (stall_out && out_valid && stall_cnt < 2) begin
                out_ready = 1'b0;
                stall_cnt++;
            end else begin
                out_ready = 1'b1;
            end

            #1;
            in_fire  = data_valid && data_ready;
            out_fire = out_valid && out_ready;
            out_snap = data_out;

            @(posedge clk);
            #1;
            if (in_fire)
                in_idx++;

            if (out_fire) begin
                check(out_idx < total_out,
                      $sformatf("Case %0d: unexpected extra output idx=%0d", c_idx, out_idx));
                if (out_idx < total_out) begin
                    check(out_snap === exp_arr[out_idx],
                          $sformatf("Case %0d out[%0d]: got=%0d exp=%0d",
                                    c_idx, out_idx, out_snap, exp_arr[out_idx]));
                end
                out_idx++;
                stall_cnt = 0;
            end

            if (done)
                saw_done = 1'b1;
        end

        data_valid = 1'b0;
        out_ready  = 1'b1;
        check(in_idx == total_in,
              $sformatf("Case %0d: consumed all %0d inputs (got %0d)", c_idx, total_in, in_idx));
        check(out_idx == total_out,
              $sformatf("Case %0d: emitted all %0d outputs (got %0d)", c_idx, total_out, out_idx));
    endtask

    int fd;
    int rc;
    int m_i, h_i, w_i, k_i, s_i, p_i, oh_i, ow_i;

    initial begin
        $dumpfile("simulation/waveforms/tb_pooling_unit.vcd");
        $dumpvars(0, tb_pooling_unit);
        $display("=== tb_pooling_unit ===");

        do_reset();
        check(busy === 1'b0 && out_valid === 1'b0 && done === 1'b0 && error === 1'b0,
              "T1 reset state");

        fd = $fopen("python_reference/pooling_vectors.hex", "r");
        if (fd == 0) begin
            $display("FAIL: Could not open python_reference/pooling_vectors.hex");
            $finish;
        end

        for (int c = 0; c < 6; c++) begin
            rc = $fscanf(fd, "%d %d %d %d %d %d %d %d\n",
                         m_i, h_i, w_i, k_i, s_i, p_i, oh_i, ow_i);
            if (rc != 8) begin
                $display("FAIL: Bad header at case %0d", c);
                $finish;
            end
            for (int i = 0; i < h_i * w_i; i++) begin
                rc = $fscanf(fd, "%h", in_arr[i]);
            end
            for (int i = 0; i < oh_i * ow_i; i++) begin
                rc = $fscanf(fd, "%h", exp_arr[i]);
            end
            run_case(c, m_i, h_i, w_i, k_i, s_i, p_i, oh_i, ow_i, (c == 1));
        end
        $fclose(fd);

        // T2: Invalid configurations assert error cleanly
        @(negedge clk);
        cfg_height = 8'd0; cfg_width = 8'd4; cfg_kernel = 4'd2; cfg_stride = 4'd2; cfg_pad = 3'd0;
        start = 1'b1;
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T2 H=0 sets error");

        @(negedge clk);
        cfg_height = 8'd4; cfg_kernel = 4'd5; // > MAX_K=4
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T2 K>MAX_K sets error");

        @(negedge clk);
        cfg_kernel = 4'd2; cfg_stride = 4'd0;
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T2 S=0 sets error");

        @(negedge clk);
        cfg_stride = 4'd2; cfg_pad = 3'd2; // P >= K
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T2 P>=K sets error");

        @(negedge clk);
        start = 1'b0;

        if (errors == 0)
            $display("PASS: tb_pooling_unit (%0d checks passed)", checks);
        else
            $display("FAIL: tb_pooling_unit (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #500000;
        $display("FAIL: tb_pooling_unit watchdog timeout");
        $finish;
    end

endmodule
