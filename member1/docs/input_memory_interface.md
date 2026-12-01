# Member 1 — Input & Memory Subsystem: Interface Specification and Handover

Branch: `member1/input-memory` · Last verified: 2026-12-02 · Simulator: Icarus Verilog 13.0 (`-g2012`)

This document is the Member 1 handover package required by README §9 and §16. It covers
every module's ports, bit widths, signedness, handshake and read latency, reset behaviour,
verification results, and known limitations.

**Status:** all 10 modules are implemented. All 10 unit testbenches and the subsystem
integration testbench pass. Parameters are still **placeholders**: no PyTorch model or
config has been supplied yet, so the architecture freeze (§9) is open.

---

## 1. Module index

| # | Module | RTL | Unit testbench | Purpose |
|---|---|---|---|---|
| 1 | `axi_stream_input` | `rtl/axi_stream_input.sv` | `testbench/tb_axi_stream_input.sv` | Receives AXI4-Stream beats (`TVALID`/`TREADY`/`TLAST`) and checks frame length |
| 2 | `input_fifo` | `rtl/input_fifo.sv` | `testbench/tb_input_fifo.sv` | First-word-fall-through buffer that applies backpressure |
| 3 | `image_formatter` | `rtl/image_formatter.sv` | `testbench/tb_image_formatter.sv` | Unpacks stream words into signed `INT8` pixels in raster order |
| 4 | `input_controller` | `rtl/input_controller.sv` | `testbench/tb_input_controller.sv` | Sequences one image load, with completion, error and timeout |
| 5 | `line_buffer` | `rtl/line_buffer.sv` | `testbench/tb_line_buffer.sv` | Provides `K` vertically aligned row taps for window generation |
| 6 | `weight_buffer` | `rtl/weight_buffer.sv` | `testbench/tb_weight_buffer.sv` | Stores quantized weights and biases; serves `NUM_LANES` MAC lanes |
| 7 | `feature_map_buffer` | `rtl/feature_map_buffer.sv` | `testbench/tb_feature_map_buffer.sv` | Dual-bank BRAM for input and intermediate feature maps |
| 8 | `bram_controller` | `rtl/bram_controller.sv` | `testbench/tb_bram_controller.sv` | Arbitrates the buffer write port, forwards reads, tracks the bank |
| 9 | `ping_pong_controller` | `rtl/ping_pong_controller.sv` | `testbench/tb_ping_pong_controller.sv` | Sequences source/destination bank roles across layers |
| 10 | `memory_address_generator` | `rtl/memory_address_generator.sv` | `testbench/tb_memory_address_generator.sv` | Maps tensor coordinates to bounded linear addresses (CHW or HWC) |
| — | Subsystem | all of the above | `testbench/tb_input_memory_subsys.sv` | End-to-end integration of all ten modules |

---

## 2. Shared conventions

| Item | Convention |
|---|---|
| Clock | Single PL clock `clk`; all state updates on the rising edge |
| Reset | `rst_n`, active-low, **synchronous**, in every module. *(README §10 leaves sync vs. async open; it must be confirmed with Member 4.)* |
| Memory contents | BRAM/array contents are **not** cleared by reset, which is normal for inferred BRAM. Only control state, valid flags and output registers reset. |
| Arithmetic | Signed `INT8` (`logic signed [7:0]`) for pixels, activations and weights |
| Handshake | Ready/valid. A transfer happens on a rising edge where `valid && ready`. `valid` is held until accepted and never depends on `ready`. Some `ready` outputs depend combinationally on the matching `valid`, which is allowed. |
| `start` / `load_start` | Single-cycle pulse. A `start` while busy is an error (see the module tables). |
| `done` | Single-cycle pulse in every module |
| Memory read latency | **1 cycle**: `rd_data`/`rd_valid` appear on the edge after `rd_en` is sampled |
| Packed multi-lane ports | `line_buffer.row_out` and `weight_buffer.rd_data` are packed vectors; element `k` = `[k*8 +: 8]`, and the consumer applies `$signed()` (see §4) |

### `error` behaviour (differs by module)

| Module | `error` behaviour | Cleared by |
|---|---|---|
| `axi_stream_input` | Level, latched | Next accepted `start`, or reset |
| `image_formatter` | Level, latched | Next accepted `start`, or reset |
| `input_controller` | Level, latched | Next `load_start`, or reset |
| `bram_controller` | Level, latched (sticky) | Reset only |
| `ping_pong_controller` | Level, latched (sticky) | Reset only |
| `memory_address_generator` | **1-cycle pulse** per bad request | — |

---

## 3. Port reference

Defaults shown are the RTL defaults. Integration and test values are in §6.

### 3.1 `axi_stream_input`

Parameters: `DATA_WIDTH = 32`, `EXPECTED_BEATS = 576` (48×48 pixels ÷ 4 pixels per beat).

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `clk`, `rst_n` | in | 1 | — | Clock, sync active-low reset |
| `start` | in | 1 | — | Pulse: arms reception of one frame. If already busy, sets `error`. |
| `busy` | out | 1 | — | High while a frame is active |
| `done` | out | 1 | — | Pulse when the frame ends, **including** frames that end in error |
| `error` | out | 1 | — | Early `TLAST`, `TLAST` missing on beat `EXPECTED_BEATS-1`, or `start` while busy |
| `s_axis_tdata` | in | `DATA_WIDTH` | no | AXI4-Stream data |
| `s_axis_tvalid` | in | 1 | — | AXI4-Stream valid |
| `s_axis_tready` | out | 1 | — | `busy && (!data_valid \|\| data_ready)` (combinational) |
| `s_axis_tlast` | in | 1 | — | Final beat of the frame |
| `data_out` | out | `DATA_WIDTH` | no | Registered beat |
| `data_valid` | out | 1 | — | `data_out` holds an unconsumed beat |
| `data_ready` | in | 1 | — | Downstream accepts `data_out` |
| `frame_last` | out | 1 | — | `TLAST` of the beat in `data_out`; **must be forwarded with the data** |

Timing: a beat accepted on edge *n* appears on `data_out` after edge *n*: one cycle of
latency, one beat per cycle. `done` pulses the cycle after the final beat is accepted. The
frame ends at `TLAST` or at beat `EXPECTED_BEATS-1`, whichever comes first.

### 3.2 `input_fifo`

Parameters: `DATA_WIDTH = 32`, `DEPTH = 16` (**must be a power of two**), `ADDR_WIDTH = $clog2(DEPTH)`.

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `wr_valid` / `wr_ready` / `wr_data` | in / out / in | 1 / 1 / `DATA_WIDTH` | no | Write side. `wr_ready = !full`. |
| `rd_ready` / `rd_valid` / `rd_data` | in / out / out | 1 / 1 / `DATA_WIDTH` | no | Read side, first-word-fall-through: `rd_data` shows the head word combinationally and `rd_valid = !empty` |
| `full`, `empty` | out | 1 | — | Status |
| `count` | out | `ADDR_WIDTH+1` | no | Occupancy, 0…`DEPTH` |

Timing: a write on edge *n* is visible on `rd_valid`/`rd_data` after edge *n* (1 cycle).
Simultaneous read and write are supported. When full, a write is refused even if a read
happens in the same cycle.

### 3.3 `image_formatter`

Parameters: `IN_WIDTH = 32`, `PIXEL_WIDTH = 8`, `IMG_WIDTH = 48`, `IMG_HEIGHT = 48`, `IN_CHANNELS = 1`.

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `start`, `busy`, `done`, `error` | in, out, out, out | 1 | — | `done` pulses when the last pixel is accepted downstream, or on abort |
| `data_in` | in | `IN_WIDTH` | no | Packed uint8 pixels, **least-significant byte first** |
| `data_valid` / `data_ready` | in / out | 1 | — | `data_ready = busy && !have_word && word_cnt < TOTAL_WORDS` (combinational) |
| `frame_last` | in | 1 | — | Must be high on exactly word `TOTAL_WORDS-1` |
| `pixel_out` | out | `PIXEL_WIDTH` | **yes** | `uint8 XOR 0x80`, which equals `uint8 − 128` |
| `pixel_valid` / `pixel_ready` | out / in | 1 | — | Registered output |
| `pixel_last` | out | 1 | — | Final pixel of the frame |

Timing: 1 cycle from word acceptance to the first pixel. **Throughput is 4 pixels per 5
cycles** (measured in the subsystem test: 48 pixels in 59 cycles), because a new word is
accepted only after the previous one is fully emitted. Error: if `frame_last` does not
line up with word `TOTAL_WORDS-1`, the frame aborts with `error = 1` and a `done` pulse.

### 3.4 `input_controller`

Parameters: `TIMEOUT_CYCLES = 100000`.

| Port | Dir | Width | Description |
|---|---|---:|---|
| `load_start` | in | 1 | Pulse: begin one image load. Ignored while busy. |
| `busy`, `done`, `error` | out | 1 | `done` pulses after **both** the receiver and the formatter finish. `error` is held until the next `load_start`. |
| `rx_start` / `rx_done` / `rx_error` | out / in / in | 1 | To and from `axi_stream_input` |
| `fmt_start` / `fmt_done` / `fmt_error` | out / in / in | 1 | To and from `image_formatter` |

Timing: `rx_start` and `fmt_start` pulse together one cycle after `load_start`. `done`
pulses one cycle after the later of `rx_done`/`fmt_done`; both pulses are latched, so
neither can be missed. `error` is raised one cycle after either submodule's error, or
after `TIMEOUT_CYCLES` cycles in `LOADING`. Errors take priority over completion.

### 3.5 `line_buffer`

Parameters: `DATA_WIDTH = 8`, `MAX_WIDTH = 48`, `KERNEL_SIZE = 3` (must be ≥ 2).

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `img_width` | in | `$clog2(MAX_WIDTH+1)` | no | Runtime row length; must be ≤ `MAX_WIDTH`; hold it stable during a frame |
| `clear` | in | 1 | — | Synchronous clear of the row and column counters (start of a new frame) |
| `data_in` | in | `DATA_WIDTH` | yes | Raster-order pixel stream |
| `data_valid` / `data_ready` | in / out | 1 | — | `data_ready = !row_valid \|\| row_ready` |
| `row_out` | out | `KERNEL_SIZE*DATA_WIDTH` | per slice | Tap `k` = `row_out[k*8 +: 8]` = pixel `k` rows **above** the current one, same column. Tap 0 is the current pixel. |
| `row_valid` / `row_ready` | out / in | 1 | — | Asserted only once `KERNEL_SIZE-1` full rows are stored |

Timing: 1 cycle from accepting a pixel to the matching taps. One tap column per accepted
pixel from row `K-1` onward, so `(H-K+1)·W` outputs per frame. Storage is
`(K-1) × MAX_WIDTH × DATA_WIDTH` bits.

### 3.6 `weight_buffer`

Parameters: `DATA_WIDTH = 8`, `DEPTH = 4096`, `ADDR_WIDTH = $clog2(DEPTH)`, `NUM_LANES = 4`.

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `wr_en`, `wr_addr`, `wr_data` | in | 1, `ADDR_WIDTH`, `DATA_WIDTH` | data yes | One INT8 word per address |
| `rd_en`, `rd_addr` | in | 1, `ADDR_WIDTH` | — | Read request |
| `rd_data` | out | `NUM_LANES*DATA_WIDTH` | per slice | Lane `k` = `rd_data[k*8 +: 8]` = word at `rd_addr + k`. Addresses ≥ `DEPTH` read as 0. |
| `rd_valid` | out | 1 | — | High one cycle after `rd_en` |

Timing: 1-cycle read. A read and a write to the same address in the same cycle return the
**old** value (read-before-write). Biases share this memory at addresses after the
weights; the layer scheduler owns those offsets.

### 3.7 `feature_map_buffer`

Parameters: `DATA_WIDTH = 8`, `DEPTH = 4096` (per bank), `ADDR_WIDTH = $clog2(DEPTH)`.

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `bank_sel` | in | 1 | — | **Write** bank. Reads always come from `~bank_sel`. |
| `wr_en`, `wr_addr`, `wr_data` | in | 1, `ADDR_WIDTH`, `DATA_WIDTH` | data yes | Write port |
| `rd_en`, `rd_addr` | in | 1, `ADDR_WIDTH` | — | Read port |
| `rd_data`, `rd_valid` | out | `DATA_WIDTH`, 1 | data yes | 1-cycle latency. `rd_data` holds its last value while `rd_en` is low. |

Reads and writes always target different banks, so read-during-write ordering cannot
arise. The two banks are inferred as block RAM (`ram_style = "block"`). Each 4096×8 bank
is 32 Kb, about one RAMB36.

### 3.8 `bram_controller`

Parameters: `DATA_WIDTH = 8`, `ADDR_WIDTH = 12`.

| Port | Dir | Width | Signed | Description |
|---|---|---:|:-:|---|
| `layer_start` | in | 1 | — | Pulse: enter the layer phase (`busy = 1`) |
| `ping_pong_swap` | in | 1 | — | Pulse: toggle the bank and leave the layer phase. Wins over `layer_start` in the same cycle. |
| `busy`, `error` | out | 1 | — | `error` is sticky until reset |
| `in_wr_en`, `in_wr_addr`, `in_wr_data`, `in_wr_ready` | in, in, in, out | 1, `ADDR_WIDTH`, `DATA_WIDTH`, 1 | data yes | Input-load writer; granted only when `!busy` |
| `pp_wr_en`, `pp_wr_addr`, `pp_wr_data`, `pp_wr_ready` | in, in, in, out | same | data yes | Post-processing writer; granted only when `busy` and `!in_wr_en` |
| `rd_en`, `rd_addr`, `rd_data`, `rd_valid` | in, in, out, out | 1, `ADDR_WIDTH`, `DATA_WIDTH`, 1 | data yes | Compute read port, forwarded to the buffer. Allowed in any phase. |
| `fmap_*` | — | — | — | Connects one-to-one to `feature_map_buffer` (`fmap_bank_sel` → `bank_sel`) |

Timing: forwarding is **combinational**, so this module adds no latency; `*_wr_ready` is
combinational from `*_wr_en` and `busy`. A refused write (wrong phase, or both writers at
once) produces no buffer write and latches `error`.

| Phase | `busy` | Writer granted |
|---|---|---|
| Load | 0 | `in_wr_*` (image formatter) |
| Layer | 1 | `pp_wr_*` (post-processing) |

### 3.9 `ping_pong_controller`

Parameters: `NUM_LAYERS = 4`.

| Port | Dir | Width | Description |
|---|---|---:|---|
| `load_done` | in | 1 | Pulse: the input image is in the buffer (connect to `input_controller.done`) |
| `start` | in | 1 | Pulse: begin layer execution |
| `layer_done` | in | 1 | Pulse: the current layer has finished its writeback |
| `swap` | out | 1 | Pulse → `bram_controller.ping_pong_swap` |
| `layer_start` | out | 1 | Pulse → `bram_controller.layer_start` and the compute engine |
| `layer_idx` | out | `max(1, $clog2(NUM_LAYERS))` | Index of the running layer |
| `src_bank`, `dst_bank` | out | 1 | Monitoring mirror of the bank state. `dst_bank` leads `bram_controller.fmap_bank_sel` by one cycle while `swap` is high. |
| `inference_done` | out | 1 | Pulse after the last layer's swap |
| `error` | out | 1 | `layer_done` outside a running layer (sticky until reset) |

Sequence and latencies (each output is a registered 1-cycle pulse):

```
IDLE --load_done--> swap (+1) --> READY --start--> layer_start (+1) --> RUN
RUN --layer_done--> swap (+1) --> LAUNCH --> layer_start (+2 from layer_done) --> RUN
RUN (last layer) --layer_done--> swap (+1) --> FINISH --> inference_done (+2) --> IDLE
```

An N-layer inference makes **N + 1** swaps.

### 3.10 `memory_address_generator`

Parameters: `ADDR_WIDTH = 12`, `COORD_W = 16`.

| Port | Dir | Width | Description |
|---|---|---:|---|
| `base_addr` | in | `ADDR_WIDTH` | Tensor base address (word units) |
| `dim_w`, `dim_h`, `dim_c` | in | `COORD_W` | Tensor dimensions; hold them stable during a layer |
| `layout_hwc` | in | 1 | 0 = CHW: `base + ch·H·W + row·W + col`. 1 = HWC: `base + (row·W + col)·C + ch`. |
| `req`, `row`, `col`, `ch` | in | 1, `COORD_W` ×3 | Coordinate request, one per cycle |
| `addr`, `addr_valid` | out | `ADDR_WIDTH`, 1 | One cycle after `req`, for an in-bounds request |
| `error` | out | 1 | One cycle after `req` if `row ≥ H`, `col ≥ W`, `ch ≥ C` or `address ≥ 2^ADDR_WIDTH`. Then `addr = 0` and `addr_valid = 0`. |

Addresses are in word (INT8 element) units, not bytes. The calculation is done at 32 bits
before the bounds check, so it cannot wrap silently.

---

## 4. Interface change — please read (affects Member 2)

`line_buffer.row_out` and `weight_buffer.rd_data` were originally **unpacked arrays**.
They are now **packed vectors**:

| Port | Was | Now | Access |
|---|---|---|---|
| `line_buffer.row_out` | `logic signed [7:0] row_out [KERNEL_SIZE]` | `logic [KERNEL_SIZE*8-1:0] row_out` | tap `k` = `$signed(row_out[k*8 +: 8])` |
| `weight_buffer.rd_data` | `logic signed [7:0] rd_data [NUM_LANES]` | `logic [NUM_LANES*8-1:0] rd_data` | lane `k` = `$signed(rd_data[k*8 +: 8])` |

Reason: unpacked array ports are not handled consistently across simulators (they did not
propagate in Icarus Verilog 12), and they are awkward across hierarchy boundaries in
synthesis. Tap and lane ordering is unchanged.

---

## 5. Integration notes for the top level (Member 4)

The subsystem testbench needs a small amount of glue that no module provides. A top level
must supply the same:

1. **TLAST must travel with the data through `input_fifo`.** Instantiate the FIFO with
   `DATA_WIDTH = 33` and write `{frame_last, data_out}`. Feed bit 32 to
   `image_formatter.frame_last`.
2. **Input write address.** `image_formatter` outputs a pixel stream but no address. The
   testbench uses a counter that resets on `load_start` and increments on each accepted
   pixel. Raster order equals CHW for a single channel. *Open item:* decide whether this
   counter belongs in `image_formatter` or in the top level.
3. **Read path.** `memory_address_generator.addr_valid → bram_controller.rd_en` and
   `addr → rd_addr`. An out-of-bounds request therefore issues no BRAM read. Total latency
   from coordinate to data is 2 cycles: 1 in the address generator, 1 in the BRAM.
4. **`ping_pong_controller.load_done`** connects to `input_controller.done`.
5. **Recovery after a failed load needs `rst_n`.** After a timeout, `input_controller`
   abandons the load but does not reset `axi_stream_input`/`image_formatter`, which may
   still be busy. A new `load_start` without a reset fails with `error` (verified in E2,
   §6), so it cannot corrupt the buffer, but it will not succeed either. The main FSM's
   `ERROR` state should reset the subsystem.

---

## 6. Verification summary

Reproduce with:

```bash
./member1/run_tests.sh
```

This compiles each testbench with `iverilog -g2012`, runs it with `vvp`, writes logs to
`member1/sim_logs/`, and exits non-zero on any failure. All testbenches are self-checking
and print `PASS:`/`FAIL:` with a check count. Every testbench also has a watchdog, so a
hang is reported as `FAIL` instead of running forever.

### 6.1 Results (Icarus Verilog 13.0, 2026-12-02)

| Testbench | Checks | Result | Coverage |
|---|---:|:-:|---|
| `tb_axi_stream_input` | 14 | PASS | Normal frame, backpressure stall, early `TLAST`, missing `TLAST` |
| `tb_input_fifo` | 18 | PASS | Reset state, fill to full with backpressure, write refused when full, drain in order, simultaneous read+write |
| `tb_image_formatter` | 8 | PASS | Raster order, LSB-first bytes, uint8→INT8, `pixel_last`/`done`, `frame_last` on the wrong word |
| `tb_input_controller` | 16 | PASS | Normal load, submodule error, timeout, fresh load after an error (with stub submodules) |
| `tb_line_buffer` | 4 | PASS | No taps before row K-1, vertical tap alignment, `clear` restarts accumulation |
| `tb_weight_buffer` | 7 | PASS | Lane `k` = `rd_addr+k`, signed values, out-of-range lanes read 0, `rd_valid` timing |
| `tb_feature_map_buffer` | 8 | PASS | Per-bank write/read, `bank_sel` swaps roles, source bank isolation, `rd_valid` timing |
| `tb_bram_controller` | 26 | PASS | Phase arbitration, read/write forwarding, bank swap, refused writes and collisions latch `error` |
| `tb_ping_pong_controller` | 11 | PASS | Post-load swap, ordered `layer_start`, bank alternation, N+1 swaps, stray `layer_done` |
| `tb_memory_address_generator` | 17 | PASS | CHW/HWC addressing for every coordinate, base offset, every bounds case, depth overflow |
| **`tb_input_memory_subsys`** | **121** | **PASS** | See §6.2 |
| **Total** | **250** | **11/11 PASS** | |

### 6.2 Subsystem testbench (`tb_input_memory_subsys.sv`)

Configuration: 8×6×1 image (48 pixels, 12 beats), `input_fifo` depth 4, buffer depth 64
per bank, `K = 3`, 2 layers, timeout 400 cycles. The compute engine is emulated: each
layer reads the source bank through the address generator **while** writing
`dst = src ^ MASK[layer]` into the destination bank. Each layer uses a different mask, so
the final output never equals the input and a bank mix-up cannot pass by accident.

| Test | What is checked |
|---|---|
| T1 End-to-end with backpressure | A 40-cycle write stall fills the FIFO and drops `TREADY`; source gaps; no beat lost or duplicated. AXI bytes land in BRAM as signed INT8, raster order, LSB first. The post-load swap makes the loaded bank the source. MAG → BRAM readback matches. Line-buffer taps are the 3 vertically aligned pixels. Writeback lands in the destination bank while the source bank stays untouched. N+1 swaps. `ppc.dst_bank` tracks `bram_controller`. Weight-buffer lane reads. |
| T2 Back-to-back inference | A second image without reset: bank state carries over correctly |
| E1 Early `TLAST` | Load fails; both receiver and formatter flag it; no `done`, no swap |
| E2 Timeout | Error after exactly the timeout; a reload without reset fails loudly; a full inference after reset passes |
| E3 Arbitration misuse | A post-processing write outside a layer and an input write during a layer are refused, never reach the buffer, and latch `error` |
| E4 Stray `layer_done` | Latches `ping_pong_controller.error`; no swap |
| E5 Out-of-bounds address | Both bad requests flag `error` and issue no BRAM read; HWC address with a base offset is correct |

**Sensitivity check:** in a scratch copy, `feature_map_buffer` was changed to read from
the write bank. The subsystem testbench then failed 18 of 121 checks, so it detects
bank-selection bugs.

### 6.3 Testbench fix during integration

`tb_axi_stream_input` originally sampled `TREADY` and the downstream handshake on the
negedge. Another process changed `data_ready` on the same negedge, which caused a beat to
be accepted twice and the test to hang. Both now sample on the posedge, where the transfer
actually happens. No RTL change was needed.

### 6.4 Not yet done

- **Untested behaviour:** `weight_buffer` read-before-write on the same address, and
  `input_controller` with `fmt_done` arriving before `rx_done`. Both are documented from
  the RTL but have no directed test.

- **Golden reference vectors from the PyTorch model.** Current vectors are synthetic
  (deterministic byte patterns). README §16 requires the model-derived reference and its
  script/version; this is blocked on the model (§9).
- **Synthesis and resource estimates.** Vivado has not been run on this subsystem yet.
- **Waveforms.** The testbenches print logs only; add `$dumpfile`/`$dumpvars` when
  debugging.

---

## 7. Resource notes (by inspection, not synthesized)

| Module | Storage at default parameters | Note |
|---|---|---|
| `feature_map_buffer` | 2 × 4096 × 8 b = 64 Kb | Block RAM, about 2 × RAMB36 |
| `weight_buffer` | 4096 × 8 b = 32 Kb | 4 independent read lanes may infer **distributed RAM** (LUTs), not BRAM; see L3 |
| `line_buffer` | 2 × 48 × 8 b = 768 b | Small; likely registers or LUTRAM |
| `input_fifo` | 16 × 32 b | LUTRAM or registers |
| `memory_address_generator` | — | Up to 3 multipliers of 32-bit width (DSP48). Check timing at 100 MHz. |

The XC7Z020 has 140 RAMB36 (4.9 Mb), so the defaults are small relative to the device.

---

## 8. Known limitations and assumptions

| # | Limitation / assumption | Impact |
|---|---|---|
| L1 | **Zero-point of 128 assumed.** `image_formatter` converts uint8 to INT8 by flipping the MSB. | Must match the PyTorch preprocessing and exported input scale/zero-point |
| L2 | **No border padding in `line_buffer`.** Taps start at row `K-1`. | Padded convolutions need a padding stage or a change here |
| L3 | **`weight_buffer` lane reads are independent array reads.** | May infer distributed RAM; a banked BRAM version is a later optimisation |
| L4 | **Biases share `weight_buffer`.** | The layer scheduler must track the offsets |
| L5 | **`input_fifo` `DEPTH` must be a power of two.** | Parameter constraint |
| L6 | **Frame size is compile-time** (`EXPECTED_BEATS`, `IMG_*`). | Variable image sizes would need runtime registers |
| L7 | **`image_formatter` throughput is 4 pixels per 5 cycles.** | 48×48 load ≈ 2880 cycles ≈ 28.8 µs at 100 MHz. Overlapping word acceptance with emission would give 1 pixel/cycle. |
| L8 | **No input write-address generator.** | The top level must provide it (§5.2) |
| L9 | **Load recovery needs reset** after a timeout. | §5.5 |
| L10 | **Single channel only in the load path.** The formatter emits raster order; for `IN_CHANNELS > 1` the order is all pixels of one channel, then the next (CHW), as delivered on the stream. | Must match the host's packing |
| L11 | **Reset is synchronous.** | Must match Member 4's decision |
| L12 | **All storage is on-chip BRAM; no DDR path.** | See the open item in §9 |

---

## 9. Architecture freeze — open items

**No PyTorch model, checkpoint or config is in the repository yet**, so none of the values
below are model-derived. When the model arrives, update the parameters, re-run
`./member1/run_tests.sh`, and tick README's architecture-freeze checklist.

| Parameter | Current value | Where it lives | Needs |
|---|---|---|---|
| `DATA_WIDTH` (pixel/activation) | 8 (signed INT8) | all modules | Quantized model dtype |
| AXI `TDATA` width / byte order | 32 bits, LSB-first | `axi_stream_input`, `image_formatter.IN_WIDTH` | DMA configuration |
| `IMG_WIDTH` × `IMG_HEIGHT` | 48 × 48 | `image_formatter`, `line_buffer.MAX_WIDTH`, `axi_stream_input.EXPECTED_BEATS` | Model input shape |
| `IN_CHANNELS` | 1 | `image_formatter` | Model input shape |
| Tensor layout | CHW used by the load path; MAG supports CHW and HWC at runtime | `memory_address_generator.layout_hwc` | Team decision (NCHW vs NHWC) |
| Feature-map `DEPTH` per bank | 4096 (placeholder) | `feature_map_buffer`, `bram_controller.ADDR_WIDTH`, `memory_address_generator.ADDR_WIDTH` | Largest layer activation size |
| Weight memory `DEPTH` | 4096 (placeholder) | `weight_buffer` | Total weights + biases |
| `NUM_LANES` / weight banking | 4 lanes, single array | `weight_buffer` | Member 2 MAC-lane count |
| `KERNEL_SIZE` | 3 | `line_buffer` | Model kernels |
| `NUM_LAYERS` | 4 | `ping_pong_controller` | Model layer count |
| Input zero-point | 128 | `image_formatter` | Exported quantization parameters |
| Reset style | Synchronous | all modules | Member 4 |
| **BRAM vs DDR** for weights and intermediates | BRAM | whole subsystem | **Blocking.** The README assumes BRAM, but the team block diagram shows DDR. The answer changes the memory design and the module list. |
