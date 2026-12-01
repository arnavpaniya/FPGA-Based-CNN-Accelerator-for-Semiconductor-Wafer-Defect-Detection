`timescale 1ns/1ps

// Icarus does not support `ref` task arguments, so a one-cycle pulse on a
// named signal is expressed as a macro.
`define PULSE(s) begin @(negedge clk); s = 1'b1; @(negedge clk); s = 1'b0; end
//
// Testbench: tb_input_controller
// Covers spec test 10 (Reset and Error) for the image-load sequencer.
//
//   T1  A normal load starts both submodules and reports done once both finish,
//       in either order.
//   T2  A submodule error is reported as error, not done.
//   T3  A load that never completes times out and reports error.
//   T4  The controller returns to idle and accepts a fresh load after an error.

module tb_input_controller;

    localparam int TIMEOUT_CYCLES = 40;

    logic clk, rst_n;
    logic load_start, busy, done, error;
    logic rx_start, rx_done, rx_error;
    logic fmt_start, fmt_done, fmt_error;

    int errors = 0;
    int checks = 0;
    int done_count = 0;
    int rx_start_count = 0;
    int fmt_start_count = 0;

    input_controller #(
        .TIMEOUT_CYCLES (TIMEOUT_CYCLES)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .load_start (load_start),
        .busy       (busy),
        .done       (done),
        .error      (error),
        .rx_start   (rx_start),
        .rx_done    (rx_done),
        .rx_error   (rx_error),
        .fmt_start  (fmt_start),
        .fmt_done   (fmt_done),
        .fmt_error  (fmt_error)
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

    always @(negedge clk) begin
        if (rst_n && done)      done_count++;
        if (rst_n && rx_start)  rx_start_count++;
        if (rst_n && fmt_start) fmt_start_count++;
    end

    task automatic do_reset();
        rst_n      = 1'b0;
        load_start = 1'b0;
        rx_done    = 1'b0;
        rx_error   = 1'b0;
        fmt_done   = 1'b0;
        fmt_error  = 1'b0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);
        done_count      = 0;
        rx_start_count  = 0;
        fmt_start_count = 0;
    endtask

    task automatic pulse_load();
        @(negedge clk); load_start = 1'b1;
        @(negedge clk); load_start = 1'b0;
    endtask


    initial begin
        $display("=== tb_input_controller ===");

        // ---- T1: normal load, submodules finish out of order --------------
        do_reset();
        pulse_load();
        check(busy === 1'b1,         "T1: busy asserted while loading");
        check(rx_start_count == 1,   "T1: receiver started exactly once");
        check(fmt_start_count == 1,  "T1: formatter started exactly once");

        repeat (3) @(negedge clk);
        `PULSE(fmt_done)             // formatter finishes first
        repeat (4) @(negedge clk);
        check(done_count == 0,       "T1: not done until both submodules finish");
        `PULSE(rx_done)
        repeat (3) @(negedge clk);

        check(done_count == 1, "T1: done pulses once when both have finished");
        check(error === 1'b0,  "T1: no error on a clean load");
        check(busy  === 1'b0,  "T1: controller back to idle");

        // ---- T2: submodule error ------------------------------------------
        do_reset();
        pulse_load();
        repeat (2) @(negedge clk);
        `PULSE(rx_error)
        repeat (3) @(negedge clk);

        check(error === 1'b1,  "T2: submodule error is reported");
        check(done_count == 0, "T2: a failed load does not report done");
        check(busy  === 1'b0,  "T2: controller leaves the loading state on error");

        // ---- T3: timeout ---------------------------------------------------
        do_reset();
        pulse_load();
        repeat (TIMEOUT_CYCLES + 5) @(negedge clk);

        check(error === 1'b1,  "T3: a load that never completes times out");
        check(done_count == 0, "T3: timeout does not report done");
        check(busy  === 1'b0,  "T3: controller returns to idle after timeout");

        // ---- T4: recovery after an error -----------------------------------
        done_count      = 0;
        rx_start_count  = 0;
        fmt_start_count = 0;
        pulse_load();
        check(rx_start_count == 1, "T4: a fresh load starts the receiver again");
        check(error === 1'b0,      "T4: error clears when a new load begins");
        repeat (2) @(negedge clk);
        `PULSE(rx_done)
        `PULSE(fmt_done)
        repeat (3) @(negedge clk);
        check(done_count == 1, "T4: the retried load completes normally");

        if (errors == 0) $display("PASS: tb_input_controller (%0d checks)", checks);
        else             $display("FAIL: tb_input_controller (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_input_controller timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
