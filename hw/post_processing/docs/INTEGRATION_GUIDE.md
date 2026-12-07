# MEMBER 3 — INTEGRATION GUIDE (FOR MEMBER 4 / `wafer_cnn_top.sv`)

## 1. Instantiation Summary

Member 4 should instantiate `hw/post_processing/rtl/member3_postprocess_top.sv` inside `wafer_cnn_top.sv` (alongside all files in `hw/post_processing/rtl/*.sv`).

### Compile-Time Resource Stripping Parameters
If the verified PyTorch model omits spatial pooling or Global Average Pooling, set:
- `ENABLE_POOL = 1'b0` to strip `pooling_unit`
- `ENABLE_GAP  = 1'b0` to strip `global_avg_pool` (saves 1 DSP48E1 + accumulator FFs)

---

## 2. Connections to Other Subsystems

### 2.1 Common Clock & Reset
- `clk` $\leftarrow$ Common 100 MHz PL clock
- `rst_n` $\leftarrow$ Synchronous active-low reset (matches Member 1 convention)

### 2.2 Member 2 (Compute Engine) $\to$ Member 3
| `member3_postprocess_top` Port | Direction | Width | Connection |
|---|---|---:|---|
| `conv_acc_valid` | in | 1 | Member 2 convolution accumulator valid |
| `conv_acc_ready` | out | 1 | Member 3 backpressure to Member 2 |
| `conv_acc_in` | in | 32 (signed) | Member 2 raw `INT32` accumulator output |
| `conv_bias_in` | in | 32 (signed) | Channel-matched bias (from Member 1 `weight_buffer` via scheduler/mux) |

> **Integration Note:** Member 3 accepts 1 `INT32` accumulation beat per clock cycle. If Member 2 emits 4 parallel `INT32` lanes simultaneously, Member 4/Member 2 should serialize the 4 lanes over 4 cycles into `conv_acc_in` (or replicate `bias_adder`/`requantizer` lanes).

### 2.3 Member 3 $\leftrightarrow$ Member 1 (`bram_controller` & `weight_buffer`)
| `member3_postprocess_top` Port | Connects To (Member 1) | Notes |
|---|---|---|
| `pp_wr_en`, `pp_wr_addr`, `pp_wr_data` | `bram_controller.pp_wr_en/addr/data` | Active during Conv Layer phase (`bram_controller.busy == 1`) |
| `pp_wr_ready` | `bram_controller.pp_wr_ready` | Combinational grant from Member 1 |
| `feat_rd_en`, `feat_rd_addr` | `bram_controller.rd_en/rd_addr` | Multiplexed with Member 2 compute reads (only active when `mode_fc == 1`) |
| `feat_rd_data`, `feat_rd_valid` | `bram_controller.rd_data/rd_valid` | 1-cycle synchronous BRAM latency |
| `wt_rd_en`, `wt_rd_addr` | `weight_buffer.rd_en/rd_addr` | Multiplexed with Member 2 weight reads (only active when `mode_fc == 1`) |
| `wt_rd_data`, `wt_rd_valid` | `weight_buffer.rd_data/rd_valid` | 1-cycle latency; weights in `[7:0]`, 32b biases packed little-endian across `[31:0]` |

### 2.4 Member 4 (`layer_scheduler` & `output_interface.sv`) $\leftrightarrow$ Member 3
- **Layer Config (`start` pulsed 1 cycle with stable config):**
  - Conv Post-Process (`mode_fc = 0`): set `act_sel` (`00`=Bypass, `01`=ReLU), `pool_en`, `pool_mode`, `gap_en`, `cfg_height`, `cfg_width`, `cfg_channels`, `cfg_kernel`, `cfg_stride`, `cfg_pad`, `cfg_out_elems` (used when `!pool_en && !gap_en`), `cfg_pp_wr_base`, `quant_mult`, `quant_shift`, `quant_out_zp`, `gap_inv_mult`, `gap_inv_shift`.
  - Classifier (`mode_fc = 1`): set `cfg_fc_in_features`, `cfg_fc_out_classes`, `cfg_fc_feat_base`, `cfg_fc_wt_base`, `cfg_fc_bias_base`.
- **Outputs & Status:**
  - `busy` (high while layer/classification is active)
  - `done` (1-cycle pulse; connect to `ping_pong_controller.layer_done` on Conv layers, and `main_fsm` on FC completion)
  - `error` (configuration or arithmetic overflow status)
  - `class_out_valid`, `class_out_ready`, `predicted_class`, `class_scores` (packed `MAX_CLASSES * 32` bits: class `c` = `$signed(class_scores[c*32 +: 32])`) $\to$ `output_interface.sv`.
