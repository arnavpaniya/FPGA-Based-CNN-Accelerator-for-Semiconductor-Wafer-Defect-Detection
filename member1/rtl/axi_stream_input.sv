// Module: axi_stream_input
// Description: AXI4-Stream slave receiver for one wafer image frame.
//
//   - `start` (pulse) arms reception when idle. A start while busy sets `error`.
//   - Each accepted beat is held in a one-entry output register and presented on
//     data_out / data_valid. The downstream consumer drains it with data_ready.
//   - s_axis_tready is high only while a frame is active and the output register
//     is free or being drained, so no beat is dropped under backpressure.
//   - A frame is EXPECTED_BEATS beats long, with TLAST on the final beat.
//     `done` pulses when the frame ends. `error` is raised if TLAST arrives early
//     or is missing on beat EXPECTED_BEATS-1. A frame that ends in error still
//     pulses `done`, so the controller can recover.

module axi_stream_input #(
    parameter int DATA_WIDTH     = 32,
    parameter int EXPECTED_BEATS = 576     // 48*48 pixels, 4 pixels per 32-bit beat
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Control
    input  logic                    start,
    output logic                    busy,
    output logic                    done,
    output logic                    error,

    // AXI4-Stream Slave Interface
    input  logic [DATA_WIDTH-1:0]   s_axis_tdata,
    input  logic                    s_axis_tvalid,
    output logic                    s_axis_tready,
    input  logic                    s_axis_tlast,

    // Downstream Interface
    output logic [DATA_WIDTH-1:0]   data_out,
    output logic                    data_valid,
    input  logic                    data_ready,
    output logic                    frame_last
);

    localparam int CNT_W = $clog2(EXPECTED_BEATS + 1);

    logic [CNT_W-1:0] beat_cnt;
    logic             busy_q;
    logic             accept;
    logic             last_expected;
    logic             early_last;
    logic             missing_last;
    logic             frame_end;

    assign busy          = busy_q;
    assign s_axis_tready = busy_q && (!data_valid || data_ready);
    assign accept        = s_axis_tvalid && s_axis_tready;

    assign last_expected = (beat_cnt == CNT_W'(EXPECTED_BEATS - 1));
    assign early_last    = s_axis_tlast && !last_expected;
    assign missing_last  = last_expected && !s_axis_tlast;
    assign frame_end     = accept && (s_axis_tlast || last_expected);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy_q     <= 1'b0;
            done       <= 1'b0;
            error      <= 1'b0;
            beat_cnt   <= '0;
            data_out   <= '0;
            data_valid <= 1'b0;
            frame_last <= 1'b0;
        end else begin
            done <= 1'b0;

            // Output register: load on accept, otherwise drain when consumed
            if (accept) begin
                data_out   <= s_axis_tdata;
                data_valid <= 1'b1;
                frame_last <= s_axis_tlast;
            end else if (data_ready) begin
                data_valid <= 1'b0;
            end

            // Frame start / double-start detection
            if (start && !busy_q) begin
                busy_q   <= 1'b1;
                beat_cnt <= '0;
                error    <= 1'b0;
            end else if (start && busy_q) begin
                error    <= 1'b1;
            end

            // Beat bookkeeping
            if (accept) begin
                beat_cnt <= beat_cnt + 1'b1;
                if (early_last || missing_last)
                    error <= 1'b1;
                if (frame_end) begin
                    busy_q <= 1'b0;
                    done   <= 1'b1;
                end
            end
        end
    end

endmodule
