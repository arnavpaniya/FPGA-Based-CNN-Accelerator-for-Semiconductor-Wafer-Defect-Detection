# Member 1 — Input & Memory Interface Specification (Draft)

This document tracks the interfaces, parameters, and open architecture-freeze items for the Member 1 subsystem on branch `member1/input-memory`.

## 1. Modules

| Module | RTL | Testbench | Purpose |
|---|---|---|---|
| `axi_stream_input` | `member1/rtl/axi_stream_input.sv` | `member1/testbench/tb_axi_stream_input.sv` | Receives AXI4-Stream beats (`TVALID`/`TREADY`/`TLAST`) |
| `image_formatter` | `member1/rtl/image_formatter.sv` | `member1/testbench/tb_image_formatter.sv` | Unpacks stream beats into signed `INT8` tensor pixels |
| `line_buffer` | `member1/rtl/line_buffer.sv` | `member1/testbench/tb_line_buffer.sv` | Buffers spatial rows for `K×K` window generation |
| `weight_buffer` | `member1/rtl/weight_buffer.sv` | `member1/testbench/tb_weight_buffer.sv` | Stores quantized weights and serves parallel MAC lanes |
| `feature_map_buffer` | `member1/rtl/feature_map_buffer.sv` | `member1/testbench/tb_feature_map_buffer.sv` | Dual-bank (`bank_sel`) BRAM for input and intermediate feature maps |
| `bram_controller` | `member1/rtl/bram_controller.sv` | `member1/testbench/tb_bram_controller.sv` | Arbitrates writes, sequences reads, and manages ping-pong bank swaps |

## 2. Shared Conventions (Initial Baseline)

- **Clock & Reset:** Single PL clock `clk`, active-low `rst_n` (sync vs. async to be confirmed in Phase 1).
- **Arithmetic:** Signed `INT8` (`logic signed [7:0]`) for pixels, activations, and weights.
- **Handshaking:** Ready/valid (`*_valid` / `*_ready`); transfer occurs on `valid && ready` at rising edge of `clk`.

## 3. Open Parameters to Freeze with Team

- AXI4-Stream `TDATA` width (`32` vs `64` bits) and byte-packing order.
- Tensor layout (`NCHW` vs `NHWC`) and input channel count.
- Maximum feature-map dimensions and BRAM depth per bank.
- Weight memory organization and number of parallel MAC lanes (`4` initial baseline).
- Synchronous BRAM read latency (`1` vs `2` cycles).
