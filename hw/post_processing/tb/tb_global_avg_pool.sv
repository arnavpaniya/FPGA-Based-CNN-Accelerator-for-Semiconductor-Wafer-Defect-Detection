`timescale 1ns/1ps

// Testbench: tb_global_avg_pool
// Verifies global_avg_pool.sv against Python golden reference cases (1x1,
// 6x6, non-square 7x5, and full 48x48 extreme +/- accumulation), out_ready
// backpressure, invalid configurations, and reset.

module tb_global_avg_pool;

    localparam int DATA_W = 8;
    localparam int MAX_H  = 48;
    localparam int MAX_W  = 48;
    localparam int MAX_C  = 256;
    localparam int MULT_W = 17;

    logic                     clk;
    logic                     rst_n;
    logic                     start;
    logic [7:0]               cfg_height;
    logic [7:0]               cfg_width;
    logic [9:0]               cfg_channels;
    logic [MULT_W-1:0]        inv_hw_mult;
    logic [5:0]               inv_hw_shift;
    logic                     data_valid;
    logic                     data_ready;
    logic signed [DATA_W-1:0] data_in;
    logic                     out_valid;
    logic                     out_ready;
    logic signed [DATA_W-1:0] data_out;
    logic                     busy;
    logic                     done;
    logic                     error;

    global_avg_pool #(
        .DATA_W (DATA_W),
        .MAX_H  (MAX_H),
        .MAX_W  (MAX_W),
        .MAX_C  (MAX_C),
        .MULT_W (MULT_W)
    ) dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .start        (start),
        .cfg_height   (cfg_height),
        .cfg_width    (cfg_width),
        .cfg_channels (cfg_channels),
        .inv_hw_mult  (inv_hw_mult),
        .inv_hw_shift (inv_hw_shift),
        .data_valid   (data_valid),
        .data_ready   (data_ready),
        .data_in      (data_in),
        .out_valid    (out_valid),
        .out_ready    (out_ready),
        .data_out     (data_out),
        .busy         (busy),
        .done         (done),
        .error        (error)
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
        rst_n        = 1'b0;
        start        = 1'b0;
        cfg_height   = '0;
        cfg_width    = '0;
        cfg_channels = '0;
        inv_hw_mult  = '0;
        inv_hw_shift = '0;
        data_valid   = 1'b0;
        data_in      = '0;
        out_ready    = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
    endtask

    logic signed [7:0] in_arr  [0:48*48*4-1];
    logic signed [7:0] exp_arr [0:15];

    task automatic run_case(
        input int c_idx,
        input int h,
        input int w,
        input int c,
        input int mult_v,
        input int shift_v,
        input bit stall_out
    );
        int total_in;
        int in_idx;
        int out_idx;
        int stall_cnt;
        logic saw_done;

        total_in  = h * w * c;
        in_idx    = 0;
        out_idx   = 0;
        stall_cnt = 0;
        saw_done  = 1'b0;

        @(negedge clk);
        cfg_height   = h[7:0];
        cfg_width    = w[7:0];
        cfg_channels = c[9:0];
        inv_hw_mult  = mult_v[MULT_W-1:0];
        inv_hw_shift = shift_v[5:0];
        start        = 1'b1;
        @(posedge clk);
        #1;
        check(busy === 1'b1 && error === 1'b0,
              $sformatf("Case %0d: started", c_idx));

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

            if (stall_out && out_valid && stall_cnt < 3) begin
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
                check(out_idx < c,
                      $sformatf("Case %0d: extra output idx=%0d", c_idx, out_idx));
                if (out_idx < c) begin
                    check(out_snap === exp_arr[out_idx],
                          $sformatf("Case %0d ch[%0d]: got=%0d exp=%0d",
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
        check(in_idx == total_in && out_idx == c,
              $sformatf("Case %0d: counts in=%0d/%0d out=%0d/%0d",
                        c_idx, in_idx, total_in, out_idx, c));
    endtask

    int fd, rc;
    int h_i, w_i, c_i, m_i, s_i;

    initial begin
        $dumpfile("simulation/waveforms/tb_global_avg_pool.vcd");
        $dumpvars(0, tb_global_avg_pool);
        $display("=== tb_global_avg_pool ===");

        do_reset();
        check(busy === 1'b0 && out_valid === 1'b0 && done === 1'b0 && error === 1'b0,
              "T1 reset state");

        fd = $fopen("python_reference/gap_vectors.hex", "r");
        if (fd == 0) begin
            $display("FAIL: Could not open python_reference/gap_vectors.hex");
            $finish;
        end

        for (int c = 0; c < 4; c++) begin
            rc = $fscanf(fd, "%d %d %d %d %d\n", h_i, w_i, c_i, m_i, s_i);
            if (rc != 5) begin
                $display("FAIL: Bad GAP header at case %0d", c);
                $finish;
            end
            for (int i = 0; i < h_i * w_i * c_i; i++)
                rc = $fscanf(fd, "%h", in_arr[i]);
            for (int i = 0; i < c_i; i++)
                rc = $fscanf(fd, "%h", exp_arr[i]);
            run_case(c, h_i, w_i, c_i, m_i, s_i, (c == 1));
        end
        $fclose(fd);

        // T2: Invalid configs
        @(negedge clk);
        cfg_height = 8'd0; cfg_width = 8'd4; cfg_channels = 10'd2;
        inv_hw_mult = 17'd1024; inv_hw_shift = 6'd14;
        start = 1'b1;
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T2 H=0 sets error");

        @(negedge clk);
        cfg_height = 8'd4; inv_hw_mult = 17'd0;
        @(posedge clk); #1;
        check(error === 1'b1 && busy === 1'b0, "T2 mult=0 sets error");
        @(negedge clk);
        start = 1'b0;

        if (errors == 0)
            $display("PASS: tb_global_avg_pool (%0d checks passed)", checks);
        else
            $display("FAIL: tb_global_avg_pool (%0d errors in %0d checks)", errors, checks);
        $finish;
    end

    initial begin
        #500000;
        $display("FAIL: tb_global_avg_pool watchdog timeout");
        $finish;
    end

endmodule
