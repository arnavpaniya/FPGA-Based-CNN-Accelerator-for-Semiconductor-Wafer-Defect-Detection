# Member 1 — Input & Memory Interface Specification (Draft)

This document tracks the interfaces, parameters, and open architecture-freeze items
for the Member 1 subsystem on branch `member1/input-memory`.

## 1. Modules

All ten assigned modules are implemented, each with a self-checking testbench.

| # | Module | RTL | Testbench | Purpose |
|---|---|---|---|---|
| 1 | `axi_stream_input` | `rtl/axi_stream_input.sv` | `testbench/tb_axi_stream_input.sv` | Receives AXI4-Stream beats (`TVALID`/`TREADY`/`TLAST`) |
| 2 | `input_fifo` | `rtl/input_fifo.sv` | `testbench/tb_input_fifo.sv` | First-word-fall-through buffer; applies backpressure |
| 3 | `image_formatter` | `rtl/image_formatter.sv` | `testbench/tb_image_formatter.sv` | Unpacks stream beats into signed `INT8` tensor pixels |
| 4 | `input_controller` | `rtl/input_controller.sv` | `testbench/tb_input_controller.sv` | Sequences one image load; completion, error and timeout |
| 5 | `line_buffer` | `rtl/line_buffer.sv` | `testbench/tb_line_buffer.sv` | Buffers spatial rows for `K×K` window generation |
| 6 | `weight_buffer` | `rtl/weight_buffer.sv` | `testbench/tb_weight_buffer.sv` | Stores quantized weights; serves `NUM_LANES` MAC lanes |
| 7 | `feature_map_buffer` | `rtl/feature_map_buffer.sv` | `testbench/tb_feature_map_buffer.sv` | Dual-bank BRAM for input and intermediate feature maps |
| 8 | `bram_controller` | `rtl/bram_controller.sv` | `testbench/tb_bram_controller.sv` | Arbitrates writes, forwards reads, manages bank swaps |
| 9 | `ping_pong_controller` | `rtl/ping_pong_controller.sv` | `testbench/tb_ping_pong_controller.sv` | Sequences buffer roles across the layers of one inference |
| 10 | `memory_address_generator` | `rtl/memory_address_generator.sv` | `testbench/tb_memory_address_generator.sv` | Tensor coordinate to linear address, with bounds checking |

## 2. Shared Conventions (Initial Baseline)

- **Clock & reset:** single PL clock `clk`; active-low `rst_n`, applied **synchronously**
  in all modules (to be confirmed against Member 4's specification).
- **Arithmetic:** signed `INT8` for pixels, activations and weights.
- **Handshaking:** ready/valid. A transfer occurs on the rising edge of `clk` when
  `valid && ready`. `valid` is held until accepted and never waits on `ready`.
- **Status signals:** `done` and `error` are single-cycle pulses unless noted.
  `bram_controller.error` and `ping_pong_controller.error` are **latched** until reset.
- **Memory reads:** synchronous, **1-cycle latency**. `rd_data` and `rd_valid` appear
  one clock after `rd_en` is sampled.

## 3. Interface change — please read (affects Member 2)

`line_buffer.row_out` and `weight_buffer.rd_data` were originally declared as
**unpacked arrays**. They are now **packed vectors**:

| Port | Was | Now | Access |
|---|---|---|---|
| `line_buffer.row_out` | `logic signed [7:0] row_out [KERNEL_SIZE]` | `logic [KERNEL_SIZE*8-1:0] row_out` | tap `k` = `row_out[k*8 +: 8]` |
| `weight_buffer.rd_data` | `logic signed [7:0] rd_data [NUM_LANES]` | `logic [NUM_LANES*8-1:0] rd_data` | lane `k` = `rd_data[k*8 +: 8]` |

Reason: unpacked array ports are not handled consistently across simulators
(they silently fail to propagate in Icarus Verilog 12) and are awkward across
hierarchy boundaries in synthesis. The consumer applies `$signed()` to each slice.

Tap/lane ordering is unchanged: index 0 is the current row / base address, and
index `k` is `k` rows above / `k` addresses on.

## 4. Buffer and bank conventions

**`feature_map_buffer` bank rule.** Writes go to bank `bank_sel`; reads come from
bank `~bank_sel`. During a layer the compute engine therefore reads its source while
post-processing writes the destination, and a single `bank_sel` toggle exchanges the
roles for the next layer.

**`bram_controller` phases.** The single buffer write port is arbitrated by phase:

| Phase | `busy` | Writer granted |
|---|---|---|
| Load | 0 | `in_wr_*` (image formatter) |
| Layer | 1 | `pp_wr_*` (post-processing) |

`layer_start` enters the layer phase; `ping_pong_swap` toggles the bank and leaves it.
A write that breaks the phase rule, or both writers requesting in the same cycle, is
refused (no `*_wr_ready`) and latches `error`. Two modules never drive the port together.

**`ping_pong_controller` sequence.** `load_done` → one swap (the loaded image becomes
the source) → `start` → one `layer_start` per layer, each followed by `layer_done` and
a swap → `inference_done`. Total swaps for an N-layer model: `N + 1`.

## 5. Known limitations and assumptions

1. **Zero-point of 128 assumed.** `image_formatter` converts `uint8` to signed `INT8`
   by flipping the MSB (subtracting 128). This must be checked against the PyTorch
   preprocessing and the exported quantization parameters.
2. **No border padding in `line_buffer`.** Window taps begin at row `KERNEL_SIZE-1`.
   Padded convolution needs either a padding stage or a change here.
3. **`weight_buffer` lane reads are independent array reads.** Synthesis may infer
   distributed RAM rather than block RAM. A banked BRAM version is a later optimisation.
4. **Biases share `weight_buffer`.** The host loads them after the weights; the layer
   scheduler owns the offsets. There is no separate bias memory.
5. **`input_fifo` depth is a power of two.** `DEPTH` must satisfy this.
6. **Frame length is a compile-time parameter** (`EXPECTED_BEATS`, and the image
   dimensions in `image_formatter`). Variable image sizes would need runtime registers.
7. **DDR is not supported.** All storage is on-chip BRAM, per the README. The team's
   block diagram instead shows weights and intermediate activations in external DDR;
   see the open question below.

## 6. Open items to freeze with the team

- **BRAM versus DDR for weights and intermediate feature maps.** The README and this
  subsystem assume on-chip BRAM. The block diagram shows external DDR. These are not
  compatible, and the answer changes the memory design and the module list. **Blocking.**
- AXI4-Stream `TDATA` width (32 vs 64) and byte-packing order. Currently 32-bit,
  least-significant byte first.
- Tensor layout, `NCHW` vs `NHWC`. `memory_address_generator` supports both at runtime
  via `layout_hwc`; one must be chosen before buffers are sized.
- Maximum feature-map dimensions, BRAM depth per bank, and weight memory capacity.
  Current defaults (`DEPTH = 4096`) are placeholders, not model-derived.
- Number of parallel MAC lanes (4 initial baseline).
- Synchronous vs asynchronous reset.
- Input dimensions (48 × 48 assumed) and class count, from the trained model.
