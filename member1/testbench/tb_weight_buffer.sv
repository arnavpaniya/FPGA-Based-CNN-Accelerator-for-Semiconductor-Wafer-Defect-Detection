`timescale 1ns/1ps
//
// Testbench: tb_weight_buffer
// Covers spec test 5 (Weight Buffer: storage and retrieval) and the lane-parallel
// delivery required by Member 2's four MAC lanes.
//
//   T1  Every written address reads back its own value on lane 0.
//   T2  Lane k returns the word at rd_addr + k, so one read feeds all MAC lanes.
//   T3  Reads past the end of the memory return zero rather than wrapping.
//   T4  rd_valid follows rd_en by one cycle and is low otherwise.
//   T5  Signed values are preserved, including negative weights.

module tb_weight_buffer;

    localparam int DATA_WIDTH = 8;
    localparam int DEPTH      = 16;
    localparam int ADDR_WIDTH = $clog2(DEPTH);
    localparam int NUM_LANES  = 4;

    logic                         clk, rst_n;
    logic                         wr_en;
    logic [ADDR_WIDTH-1:0]        wr_addr;
    logic signed [DATA_WIDTH-1:0] wr_data;
    logic                         rd_en;
    logic [ADDR_WIDTH-1:0]        rd_addr;
    logic [NUM_LANES*DATA_WIDTH-1:0] rd_data;     // packed: lane k at k*DATA_WIDTH
    logic                         rd_valid;

    // Extracts lane k from the packed rd_data vector as a signed value
    function automatic logic signed [DATA_WIDTH-1:0] lane(input int k);
        return $signed(rd_data[k*DATA_WIDTH +: DATA_WIDTH]);
    endfunction

    int errors = 0;
    int checks = 0;

    // Reference model: address a holds value a*3 - 20 (spans negative and positive)
    function automatic logic signed [DATA_WIDTH-1:0] ref_val(input int a);
        return DATA_WIDTH'(a*3 - 20);
    endfunction

    weight_buffer #(
        .DATA_WIDTH (DATA_WIDTH),
        .DEPTH      (DEPTH),
        .ADDR_WIDTH (ADDR_WIDTH),
        .NUM_LANES  (NUM_LANES)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .wr_en    (wr_en),
        .wr_addr  (wr_addr),
        .wr_data  (wr_data),
        .rd_en    (rd_en),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .rd_valid (rd_valid)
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

    // Issues a one-cycle read. On return, rd_data and rd_valid hold the result
    // (synchronous read: the data appears one clock after rd_en is sampled).
    task automatic do_read(input int a);
        @(negedge clk);
        rd_en   = 1'b1;
        rd_addr = ADDR_WIDTH'(a);
        @(posedge clk);
        @(negedge clk);
        rd_en   = 1'b0;     // result is valid at this point
    endtask

    int a, k;
    logic ok;

    initial begin
        $display("=== tb_weight_buffer ===");

        rst_n   = 1'b0;
        wr_en   = 1'b0;
        wr_addr = '0;
        wr_data = '0;
        rd_en   = 1'b0;
        rd_addr = '0;
        repeat (3) @(negedge clk);
        rst_n = 1'b1;
        @(negedge clk);

        check(rd_valid === 1'b0, "T4: rd_valid low after reset");

        // Load every address
        for (a = 0; a < DEPTH; a++) begin
            @(negedge clk);
            wr_en   = 1'b1;
            wr_addr = ADDR_WIDTH'(a);
            wr_data = ref_val(a);
            @(posedge clk);
        end
        @(negedge clk);
        wr_en = 1'b0;

        // ---- T1/T2/T5: read back with lane offsets -------------------------
        ok = 1'b1;
        for (a = 0; a + NUM_LANES <= DEPTH; a++) begin
            do_read(a);
            if (rd_valid !== 1'b1) ok = 1'b0;
            for (k = 0; k < NUM_LANES; k++) begin
                if (lane(k) !== ref_val(a + k)) begin
                    ok = 1'b0;
                    $display("    addr %0d lane %0d: got %0d expected %0d",
                             a, k, lane(k), ref_val(a + k));
                end
            end
        end
        check(ok, "T1/T2/T5: every lane returns rd_addr+k, signed values preserved");

        // ---- T3: reads past the end of the memory --------------------------
        do_read(DEPTH - 2);
        check(lane(0) === ref_val(DEPTH-2), "T3: in-range lane 0 still correct at the boundary");
        check(lane(1) === ref_val(DEPTH-1), "T3: in-range lane 1 still correct at the boundary");
        check(lane(2) === '0,               "T3: first out-of-range lane reads zero");
        check(lane(3) === '0,               "T3: second out-of-range lane reads zero");

        // ---- T4: rd_valid timing -------------------------------------------
        @(negedge clk);
        rd_en = 1'b0;
        @(posedge clk);
        @(negedge clk);
        check(rd_valid === 1'b0, "T4: rd_valid returns low when no read is issued");

        if (errors == 0) $display("PASS: tb_weight_buffer (%0d checks)", checks);
        else             $display("FAIL: tb_weight_buffer (%0d of %0d checks failed)", errors, checks);
        $finish;
    end


    // Watchdog: a hung handshake must fail loudly, not stall the run.
    initial begin : WATCHDOG
        #2000000;
        $display("FAIL: tb_weight_buffer timed out (deadlock or lost handshake)");
        $finish;
    end

endmodule
