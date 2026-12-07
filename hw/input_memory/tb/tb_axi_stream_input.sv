`timescale 1ns/1ps
//
// Testbench: tb_axi_stream_input
// Covers spec test 1 (Input Reception) and part of test 10 (Reset and Error).
//
//   T1  Normal frame: every beat arrives once, in order; done pulses; no error.
//   T2  Backpressure: with data_ready low the receiver stalls and loses nothing.
//   T3  Early TLAST raises error and ends the frame.
//   T4  Missing TLAST on the final beat raises error.
//
// Driving and sampling are done on negedge so that values registered on posedge
// are stable when read.

module tb_axi_stream_input;

    localparam int DATA_WIDTH     = 32;
    localparam int EXPECTED_BEATS = 8;

    logic                  clk, rst_n;
    logic                  start, busy, done, error;
    logic [DATA_WIDTH-1:0] s_axis_tdata;
    logic                  s_axis_tvalid, s_axis_tready, s_axis_tlast;
    logic [DATA_WIDTH-1:0] data_out;
    logic                  data_valid, data_ready, frame_last;

    int errors = 0;
    int checks = 0;
    int done_count = 0;
    logic [DATA_WIDTH-1:0] rx_q [$];

    axi_stream_input #(
        .DATA_WIDTH     (DATA_WIDTH),
        .EXPECTED_BEATS (EXPECTED_BEATS)
    ) dut (
        .clk           (clk),
        .rst_n         (rst_n),
        .start         (start),
        .busy          (busy),
        .done          (done),
        .error         (error),
        .s_axis_tdata  (s_axis_tdata),
        .s_axis_tvalid (s_axis_tvalid),
        .s_axis_tready (s_axis_tready),
        .s_axis_tlast  (s_axis_tlast),
        .data_out      (data_out),
        .data_valid    (data_valid),
        .data_ready    (data_ready),
        .frame_last    (frame_last)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task automatic check(input logic cond, input string msg);
        checks++;
        if (!cond) begin
            errors++;
            $display("  FAIL [%0t]: %s", $time, msg);
        end
    endtask

    // Collect downstream beats and done pulses on posedge: the transfer happens on
    // this edge, and pre-edge values are read before the DUT's NBAs update them.
    // (Sampling on negedge races with stimulus that changes data_ready there.)
    always @(posedge clk) begin
        if (rst_n && data_valid && data_ready) rx_q.push_back(data_out);
        if (rst_n && done) done_count++;
    end

    task automatic do_reset();
        rst_n         = 1'b0;
        start         = 1'b0;
        s_axis_tdata  = '0;
        s_axis_tvalid = 1'b0;
        s_axis_tlast  = 1'b0;
        data_ready    = 1'b1;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        rx_q.delete();
        done_count = 0;
    endtask

    task automatic pulse_start();
        @(negedge clk); start = 1'b1;
        @(negedge clk); start = 1'b0;
    endtask

    // Presents one beat and waits until the DUT accepts it.
    task automatic send_beat(input logic [DATA_WIDTH-1:0] d, input logic l);
        @(negedge clk);
        s_axis_tdata  = d;
        s_axis_tvalid = 1'b1;
        s_axis_tlast  = l;
        // Sample the handshake on the same posedge the DUT does, so a tready that
        // rises mid-cycle (e.g. data_ready raised by another process) cannot make
        // the beat be accepted twice.
        do @(posedge clk); while (!s_axis_tready);
        @(negedge clk);
        s_axis_tvalid = 1'b0;
        s_axis_tlast  = 1'b0;
    endtask

    int i;
    logic ok;

    initial begin
        $display("=== tb_axi_stream_input ===");

        // ---- T1: normal frame -------------------------------------------
        do_reset();
        pulse_start();
        for (i = 0; i < EXPECTED_BEATS; i++)
            send_beat(32'hA000_0000 + i, (i == EXPECTED_BEATS-1));
        repeat (6) @(negedge clk);

        check(rx_q.size() == EXPECTED_BEATS, "T1: all beats forwarded downstream");
        ok = 1'b1;
        for (i = 0; i < rx_q.size(); i++)
            if (rx_q[i] !== 32'hA000_0000 + i) ok = 1'b0;
        check(ok,               "T1: beats arrive in order with correct data");
        check(done_count == 1,  "T1: done pulses exactly once");
        check(error === 1'b0,   "T1: no error on a well-formed frame");
        check(busy  === 1'b0,   "T1: receiver returns to idle");

        // ---- T2: backpressure -------------------------------------------
        do_reset();
        pulse_start();
        data_ready = 1'b0;
        fork
            begin
                for (i = 0; i < EXPECTED_BEATS; i++)
                    send_beat(32'h1000_0000 + i, (i == EXPECTED_BEATS-1));
            end
            begin
                repeat (12) @(negedge clk);
                check(rx_q.size() == 0, "T2: nothing forwarded while stalled");
                data_ready = 1'b1;
            end
        join
        repeat (8) @(negedge clk);

        check(rx_q.size() == EXPECTED_BEATS, "T2: no beats lost under backpressure");
        ok = 1'b1;
        for (i = 0; i < rx_q.size(); i++)
            if (rx_q[i] !== 32'h1000_0000 + i) ok = 1'b0;
        check(ok,             "T2: order preserved through the stall");
        check(error === 1'b0, "T2: backpressure is not an error");

        // ---- T3: early TLAST ---------------------------------------------
        do_reset();
        pulse_start();
        send_beat(32'h1, 1'b0);
        send_beat(32'h2, 1'b1);         // TLAST at beat 1, frame expects 8
        repeat (4) @(negedge clk);

        check(error === 1'b1,  "T3: early TLAST raises error");
        check(busy  === 1'b0,  "T3: frame ends after early TLAST");
        check(done_count == 1, "T3: done still pulses so the host can recover");

        // ---- T4: missing TLAST -------------------------------------------
        do_reset();
        pulse_start();
        for (i = 0; i < EXPECTED_BEATS; i++)
            send_beat(32'hB000_0000 + i, 1'b0);     // never asserts TLAST
        repeat (4) @(negedge clk);

        check(error === 1'b1, "T4: missing TLAST on the final beat raises error");
        check(busy  === 1'b0, "T4: frame is closed out after the beat count");

        if (errors == 0) $display("PASS: tb_axi_stream_input (%0d checks)", checks);
        else             $display("FAIL: tb_axi_stream_input (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_axi_stream_input timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
