// Module: weight_buffer
// Description: On-chip storage for quantized convolution and classifier weights,
//              with parallel read access for NUM_LANES MAC lanes.
//
//   - Write: wr_en writes wr_data to wr_addr (one INT8 word per address).
//   - Read:  rd_en, rd_addr. One cycle later, rd_data[k] holds the word at
//            rd_addr + k for lane k, and rd_valid is high. Addresses at or
//            beyond DEPTH read as zero.
//   - Read-before-write: a read and a write to the same address in the same
//     cycle return the old value.
//   - Biases share this memory. The host loads them at addresses after the
//     weights, and the layer scheduler tracks the offsets.
//
//   rd_data is a PACKED vector, not an unpacked array: lane k occupies
//   rd_data[k*DATA_WIDTH +: DATA_WIDTH] and is interpreted as signed by the
//   consumer. Packed ports are chosen for tool portability (unpacked array ports
//   are not handled consistently across simulators).
//
//   Implementation note: the four lane reads are independent array reads. Synthesis
//   may map this to distributed RAM rather than a dual-port BRAM. A banked BRAM
//   version is a later optimisation (see README section 14).

module weight_buffer #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH      = 4096,
    parameter int ADDR_WIDTH = $clog2(DEPTH),
    parameter int NUM_LANES  = 4
) (
    input  logic                    clk,
    input  logic                    rst_n,

    // Write Port (weight loading)
    input  logic                    wr_en,
    input  logic [ADDR_WIDTH-1:0]   wr_addr,
    input  logic signed [DATA_WIDTH-1:0] wr_data,

    // Read Port (compute engine): lane k at rd_data[k*DATA_WIDTH +: DATA_WIDTH]
    input  logic                    rd_en,
    input  logic [ADDR_WIDTH-1:0]   rd_addr,
    output logic [NUM_LANES*DATA_WIDTH-1:0] rd_data,
    output logic                    rd_valid
);

    logic signed [DATA_WIDTH-1:0] mem [DEPTH];

    always_ff @(posedge clk) begin
        if (wr_en)
            mem[wr_addr] <= wr_data;
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_valid <= 1'b0;
            rd_data  <= '0;
        end else begin
            rd_valid <= rd_en;
            if (rd_en) begin
                for (int k = 0; k < NUM_LANES; k++) begin
                    if (int'(rd_addr) + k < DEPTH)
                        rd_data[k*DATA_WIDTH +: DATA_WIDTH] <= mem[rd_addr + ADDR_WIDTH'(k)];
                    else
                        rd_data[k*DATA_WIDTH +: DATA_WIDTH] <= '0;
                end
            end
        end
    end

endmodule
