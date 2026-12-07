# MEMBER 3 — MODULE INTERFACE SPECIFICATION
## FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection

**Branch:** `member3`  
**Status:** Phase 2 Draft — **Aligned with Member 1 Handover (`hw/input_memory/docs/input_memory_interface.md`); Provisional for Member 2 & Member 4**  
**Target Device:** Xilinx Zynq-7000 `XC7Z020CLG400-1` (PYNQ-Z2)  
**Target Clock:** 100 MHz (`clk` rising-edge triggered)

---

## 1. Shared Conventions (Aligned with Member 1 & README §10)

1. **Clocking (`clk`):** Single synchronous PL clock; all registers update on `posedge clk`.
2. **Reset (`rst_n`):** Active-low **synchronous reset** (`always_ff @(posedge clk) if (!rst_n)`), matching all 10 Member 1 modules and Xilinx 7-Series DSP48E1/BRAM inference guidelines.
   - On reset: `valid`, `busy`, `done`, and `error` outputs clear to `1'b0`; FSMs return to `IDLE`; data output registers clear to `'0`.
3. **Valid/Ready Handshake:**
   - Transfer occurs on `posedge clk` iff `valid && ready`.
   - `valid` is held until `ready` is sampled high and never depends combinationally on `ready`.
4. **`start` and `done`:** Single-cycle pulses (matching Member 1 convention), except where `class_output.out_valid` holds classification results stable until downstream `out_ready` handshake or next `start`.
5. **Packed Multi-Element Ports:** Following Member 1 §4 (`line_buffer.row_out` and `weight_buffer.rd_data`), multi-element output ports (such as `class_output.class_scores`) use **packed vectors** (`[N*W-1:0]`) rather than unpacked array ports for clean Vivado synthesis and Icarus Verilog `-g2012` compatibility.
6. **Memory Read Latency (Member 1 Contract):**
   - `bram_controller` (`rd_en`, `rd_addr[11:0]` $\to$ `rd_data[7:0]`, `rd_valid`): **1-cycle synchronous read latency**.
   - `weight_buffer` (`rd_en`, `rd_addr[11:0]` $\to$ `rd_data[31:0]`, `rd_valid`): **1-cycle synchronous read latency**, returning 4 consecutive INT8 words (`rd_addr + 0..3`).
   - `bram_controller` Post-Processing Write (`pp_wr_en`, `pp_wr_addr[11:0]`, `pp_wr_data[7:0]`, `pp_wr_ready`): combinational `pp_wr_ready` granted only during Layer phase (`bram_controller.busy == 1`).

---

## 2. Module Port Specifications

### 2.1 `bias_adder.sv`
**Role:** Adds per-channel signed bias to signed convolution accumulator.  
**Latency:** 1 clock cycle (registered output with `valid`/`ready` backpressure).  
**Parameters:** `ACC_W = 32`, `BIAS_W = 32`, `SATURATE = 1`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk` | in | 1 | No | — | PL clock |
| `rst_n` | in | 1 | No | — | Synchronous active-low reset |
| `data_valid` | in | 1 | No | — | Input accumulator and bias valid |
| `data_ready` | out | 1 | No | `1'b1` | Ready (`!out_valid \|\| out_ready`) |
| `acc_in` | in | `ACC_W` | **Yes** | — | Raw convolution accumulation from Member 2 |
| `bias_in` | in | `BIAS_W` | **Yes** | — | Channel-matched trained bias |
| `out_valid` | out | 1 | No | `1'b0` | Biased output valid |
| `out_ready` | in | 1 | No | — | Downstream ready |
| `bias_out` | out | `ACC_W` | **Yes** | `'0` | `acc_in + bias_in` (saturated if `SATURATE=1`) |
| `error` | out | 1 | No | `1'b0` | Pulses high on `out_valid` if signed overflow occurred |

---

### 2.2 `relu_unit.sv`
**Role:** $\text{ReLU}(x) = \max(0, x)$ (or $\max(\text{zero\_point}, x)$ if `USE_ZP=1`).  
**Latency:** 1 clock cycle (registered output with `valid`/`ready`).  
**Parameters:** `DATA_W = 8`, `USE_ZP = 0`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk` | in | 1 | No | — | PL clock |
| `rst_n` | in | 1 | No | — | Synchronous active-low reset |
| `data_valid` | in | 1 | No | — | Input sample valid |
| `data_ready` | out | 1 | No | `1'b1` | Ready to accept input |
| `data_in` | in | `DATA_W` | **Yes** | — | Signed input value |
| `zero_point` | in | `DATA_W` | **Yes** | — | Asymmetric threshold (tie `'0` if `USE_ZP=0`) |
| `out_valid` | out | 1 | No | `1'b0` | Output sample valid |
| `out_ready` | in | 1 | No | — | Downstream ready |
| `data_out` | out | `DATA_W` | **Yes** | `'0` | Activated signed output |

---

### 2.3 `activation_unit.sv`
**Role:** Selectable activation wrapper controlled by Member 4's `layer_scheduler`.  
**Latency:** 1 clock cycle across all supported modes.  
**Parameters:** `DATA_W = 8`, `USE_ZP = 0`  
**`act_sel` Encoding:** `2'b00` = Bypass, `2'b01` = ReLU (`relu_unit`), `2'b10`/`2'b11` = Reserved (asserts `error`).

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk` | in | 1 | No | — | PL clock |
| `rst_n` | in | 1 | No | — | Synchronous active-low reset |
| `act_sel` | in | 2 | No | — | Activation mode selector |
| `data_valid` | in | 1 | No | — | Input sample valid |
| `data_ready` | out | 1 | No | `1'b1` | Ready to accept input |
| `data_in` | in | `DATA_W` | **Yes** | — | Signed input activation |
| `zero_point` | in | `DATA_W` | **Yes** | — | Optional zero-point for quantized ReLU |
| `out_valid` | out | 1 | No | `1'b0` | Output sample valid |
| `out_ready` | in | 1 | No | — | Downstream ready |
| `data_out` | out | `DATA_W` | **Yes** | `'0` | Activated output |
| `error` | out | 1 | No | `1'b0` | High when unsupported `act_sel` is presented |

---

### 2.4 `requantizer.sv`
**Role:** Converts signed `IN_W` (32-bit) accumulation to `OUT_W` (8-bit) quantized value using exported multiplier, right shift, rounding, zero-point, and signed saturation.  
**Latency:** 3 clock cycles (pipelined; 1 sample/cycle throughput when `out_ready=1`).  
**Parameters:** `IN_W = 32`, `OUT_W = 8`, `MULT_W = 32`, `SHIFT_W = 6`, `ROUND_MODE = 0` (`0`: half-up, `1`: nearest-even, `2`: truncate)

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk` | in | 1 | No | — | PL clock |
| `rst_n` | in | 1 | No | — | Synchronous active-low reset |
| `data_valid` | in | 1 | No | — | Input valid |
| `data_ready` | out | 1 | No | `1'b1` | Upstream ready |
| `data_in` | in | `IN_W` | **Yes** | — | Signed post-bias input |
| `mult_val` | in | `MULT_W` | **Yes** | — | Fixed-point multiplier (`M > 0`) |
| `shift_amt` | in | `SHIFT_W` | No | — | Right-shift amount |
| `out_zp` | in | `OUT_W` | **Yes** | — | Output zero-point (`0` if symmetric) |
| `out_valid` | out | 1 | No | `1'b0` | Output valid |
| `out_ready` | in | 1 | No | — | Downstream ready |
| `data_out` | out | `OUT_W` | **Yes** | `'0` | Saturated quantized output |
| `sat_flag` | out | 1 | No | `1'b0` | Indicates clamping occurred |
| `error` | out | 1 | No | `1'b0` | Config error (`mult_val <= 0` or invalid `shift_amt`) |

---

### 2.5 `pooling_unit.sv`
**Role:** Configurable 2D spatial pooling (Max Pool; Avg Pool if required) over raster-scanned feature maps per channel.  
**Parameters:** `DATA_W = 8`, `MAX_W = 48`, `MAX_H = 48`, `MAX_K = 4`, `DIM_W = 8`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk`, `rst_n` | in | 1 | No | — | Clock, sync active-low reset |
| `start` | in | 1 | No | — | Single-cycle pulse to begin feature-map pooling |
| `pool_mode` | in | 1 | No | — | `1'b0`: Max Pool, `1'b1`: Avg Pool |
| `cfg_height`, `cfg_width` | in | `DIM_W` | No | — | Input feature-map dimensions $H, W$ |
| `cfg_kernel`, `cfg_stride`, `cfg_pad` | in | 4, 4, 3 | No | — | Pooling window $K$, stride $S$, symmetric pad $P$ |
| `data_valid`, `data_ready`, `data_in` | in, out, in | 1, 1, `DATA_W` | `data_in` **Yes** | `data_ready=0` | Input pixel stream |
| `out_valid`, `out_ready`, `data_out` | out, in, out | 1, 1, `DATA_W` | `data_out` **Yes** | `out_valid=0`, `'0` | Pooled output stream |
| `busy`, `done`, `error` | out | 1 | No | `1'b0` | Status (`done` 1-cycle pulse; `error` on bad config) |

---

### 2.6 `global_avg_pool.sv`
**Role:** Computes per-channel spatial mean across $H \times W$ elements; enabled only if required by verified model.  
**Parameters:** `DATA_W = 8`, `MAX_H = 48`, `MAX_W = 48`, `MAX_C = 256`, `ACC_W = DATA_W + 12`, `MULT_W = 17` (fits 1× DSP48E1)

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk`, `rst_n`, `start` | in | 1 | No | — | Clock, sync reset, 1-cycle start pulse |
| `cfg_height`, `cfg_width`, `cfg_channels` | in | 8, 8, 10 | No | — | Spatial $H, W$ and channel count $C$ |
| `inv_hw_mult`, `inv_hw_shift` | in | `MULT_W` (17), 6 | No | — | Fixed-point reciprocal scaling for $1/(H \cdot W)$ |
| `data_valid`, `data_ready`, `data_in` | in, out, in | 1, 1, `DATA_W` | `data_in` **Yes** | `data_ready=0` | Input pixel stream |
| `out_valid`, `out_ready`, `data_out` | out, in, out | 1, 1, `DATA_W` | `data_out` **Yes** | `out_valid=0`, `'0` | 1 averaged output per channel |
| `busy`, `done`, `error` | out | 1 | No | `1'b0` | Status (`done` 1-cycle pulse; `error` on zero dims) |

---

### 2.7 `fc_mac.sv`
**Role:** Sequential signed MAC for FC layer: $Y = \sum_{i=0}^{N-1} (X_i \cdot W_i) + B$.  
**Latency:** 1 cycle per MAC; 1 cycle after `mac_last` for `result_valid`.  
**Parameters:** `DATA_W = 8`, `WEIGHT_W = 8`, `BIAS_W = 32`, `ACC_W = 32`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk`, `rst_n` | in | 1 | No | — | Clock, sync active-low reset |
| `clear_acc`, `load_bias` | in | 1 | No | — | Reset accumulator / preload `bias_in` |
| `bias_in` | in | `BIAS_W` | **Yes** | — | Neuron bias |
| `mac_valid`, `mac_last` | in | 1 | No | — | Valid MAC operand pair / last element of neuron |
| `feat_in`, `weight_in` | in | `DATA_W`, `WEIGHT_W` | **Yes** | — | Signed input feature & weight |
| `result_valid`, `result_ready` | out, in | 1 | No | `result_valid=0` | Output handshake |
| `acc_out` | out | `ACC_W` | **Yes** | `'0` | Accumulated signed neuron score |
| `overflow` | out | 1 | No | `1'b0` | Sticky overflow flag for active neuron |

---

### 2.8 `fc_controller.sv`
**Role:** Orchestrates FC reads from Member 1 (`bram_controller` 1-cycle read + `weight_buffer` 1-cycle 4-lane read), drives `fc_mac`, and streams class scores to `argmax_unit` and `class_output`.  
**Parameters:** `MAX_FEATURES = 2048`, `MAX_CLASSES = 16`, `FEAT_ADDR_W = 12`, `WT_ADDR_W = 12`, `CLASS_W = $clog2(MAX_CLASSES)`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk`, `rst_n`, `start` | in | 1 | No | — | Clock, sync reset, 1-cycle start pulse |
| `cfg_in_features`, `cfg_out_classes` | in | `FEAT_ADDR_W`, `CLASS_W+1` | No | — | Confirmed FC dimensions |
| `cfg_feat_base`, `cfg_wt_base`, `cfg_bias_base` | in | `FEAT_ADDR_W`, `WT_ADDR_W`, `WT_ADDR_W` | No | — | Base addresses in Member 1 buffers |
| `feat_rd_en`, `feat_rd_addr` | out | 1, `FEAT_ADDR_W` | No | `'0` | To Member 1 `bram_controller.rd_en/rd_addr` |
| `feat_rd_data`, `feat_rd_valid` | in | 8, 1 | `data` **Yes** | — | From Member 1 `bram_controller.rd_data/rd_valid` |
| `wt_rd_en`, `wt_rd_addr` | out | 1, `WT_ADDR_W` | No | `'0` | To Member 1 `weight_buffer.rd_en/rd_addr` |
| `wt_rd_data`, `wt_rd_valid` | in | 32, 1 | per-byte | — | From Member 1 `weight_buffer.rd_data/rd_valid` |
| `mac_clear`, `mac_load_bias`, `mac_valid`, `mac_last` | out | 1 | No | `1'b0` | Control outputs to `fc_mac` |
| `mac_bias_out`, `mac_feat_out`, `mac_weight_out` | out | 32, 8, 8 | **Yes** | `'0` | Aligned operands to `fc_mac` |
| `score_valid`, `score_ready`, `score_in` | in, out, in | 1, 1, 32 | `in` **Yes** | `score_ready=1` | From `fc_mac.result_*` / `acc_out` |
| `class_idx_out`, `class_score_valid`, `class_score_last`, `class_score_ready`, `class_score_out` | out, out, out, in, out | `CLASS_W`, 1, 1, 1, 32 | `out` **Yes** | `'0` | Streamed neuron score to `argmax_unit` & `class_output` |
| `busy`, `done`, `error` | out | 1 | No | `1'b0` | Status (`done` 1-cycle pulse) |

---

### 2.9 `argmax_unit.sv`
**Role:** Selects `predicted_class = argmax(scores)` over `num_classes` (provisional 9). Strict `>` comparison ensures lowest class index wins ties deterministically.  
**Parameters:** `SCORE_W = 32`, `MAX_CLASSES = 16`, `CLASS_W = $clog2(MAX_CLASSES)`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk`, `rst_n`, `start` | in | 1 | No | — | Clock, sync reset, 1-cycle start pulse |
| `num_classes` | in | `CLASS_W+1` | No | — | Class count $C$ (`1 .. MAX_CLASSES`) |
| `score_valid`, `score_ready`, `score_in` | in, out, in | 1, 1, `SCORE_W` | `score_in` **Yes** | `score_ready=0` | Streaming signed class scores |
| `result_valid`, `result_ready` | out, in | 1 | No | `result_valid=0` | Output handshake |
| `predicted_class`, `max_score` | out | `CLASS_W`, `SCORE_W` | `max_score` **Yes** | `'0` | Winning class index & score |
| `busy`, `done`, `error` | out | 1 | No | `1'b0` | `done` 1-cycle pulse on accept; `error` on bad `num_classes` |

---

### 2.10 `class_output.sv`
**Role:** Latches all class scores and `predicted_class` into a packed vector for Member 4's `output_interface.sv`.  
**Parameters:** `SCORE_W = 32`, `MAX_CLASSES = 16`, `CLASS_W = $clog2(MAX_CLASSES)`

| Port | Dir | Width | Signed | Reset Val | Description |
|---|---|---:|---|---|---|
| `clk`, `rst_n`, `start` | in | 1 | No | — | Clock, sync reset, clears buffer for new inference |
| `score_wr_valid`, `score_wr_idx`, `score_wr_data` | in | 1, `CLASS_W`, `SCORE_W` | `data` **Yes** | — | Stores class score `score[idx]` |
| `argmax_valid`, `argmax_class`, `err_in` | in | 1, `CLASS_W`, 1 | No | — | Captures predicted class & upstream error |
| `out_valid`, `out_ready` | out, in | 1 | No | `out_valid=0` | Held stable until `out_ready` or next `start` |
| `predicted_class` | out | `CLASS_W` | No | `'0` | Latched winning class index |
| `class_scores` | out | `MAX_CLASSES * SCORE_W` | per slice | `'0` | Packed vector: class `c` = `$signed(class_scores[c*SCORE_W +: SCORE_W])` |
| `done`, `error` | out | 1 | No | `1'b0` | Status flags |

---

### 2.11 `member3_postprocess_top.sv`
**Role:** Integration wrapper instantiated inside Member 4's `wafer_cnn_top.sv`, connecting:
- Member 2 `conv_acc_valid` / `conv_acc_ready` / `conv_acc_in[31:0]`
- Member 1 `bram_controller.pp_wr_*`, `bram_controller.rd_*`, and `weight_buffer.rd_*`
- Member 4 `layer_scheduler` config (`act_sel`, `pool_en`, `pool_mode`, `gap_en`, `fc_en`, `mult_val`, `shift_amt`, `out_zp`, dimensions) and `output_interface.sv` (`class_out_*`, `predicted_class`, `class_scores`, `busy`, `done`, `error`).
