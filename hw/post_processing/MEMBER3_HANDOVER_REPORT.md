# MEMBER 3 — FINAL HANDOVER REPORT
## FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection

**Owner:** Member 3 — Post-Processing & Classification  
**Branch:** `member3`  
**Target Board / Device:** PYNQ-Z2 (`Xilinx Zynq-7000 XC7Z020CLG400-1`, 100 MHz target clock)  
**Last Verified:** 2026-12-03  

---

## 1. Module Readiness & Verification Status

| Module | Implemented | Simulation Passed | Synthesizable | Integration Ready |
|---|---|---|---|---|
| `bias_adder.sv` | Yes | Yes (506 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending Member 2 lane count) |
| `requantizer.sv` | Yes | Yes (203 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending PyTorch quant metadata) |
| `relu_unit.sv` | Yes | Yes (524 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending model activation verify) |
| `activation_unit.sv` | Yes | Yes (48 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending Member 4 `layer_scheduler`) |
| `pooling_unit.sv` | Yes | Yes (147 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending model pool K/S/P verify) |
| `global_avg_pool.sv` | Yes | Yes (35 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (optional via `ENABLE_GAP`) |
| `fc_mac.sv` | Yes | Yes (14 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending Member 2 MAC-sharing decision) |
| `fc_controller.sv` | Yes | Yes (33 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (aligned w/ Member 1 BRAM; pending model dims & bias byte order) |
| `argmax_unit.sv` | Yes | Yes (40 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending confirmed class count) |
| `class_output.sv` | Yes | Yes (25 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending Member 4 `output_interface.sv`) |
| `member3_postprocess_top.sv` | Yes | Yes (26 checks, Icarus + XSim) | Yes (Vivado 2025.1) | **Provisional** (pending architecture freeze in root `README.md`) |

> **Why marked Provisional for Integration:** Member 2 RTL, Member 4 RTL, and the trained PyTorch `.pth`/`.pt` model + quantization metadata are not yet present in the repository (`README.md` §12 Architecture Freeze Checklist). All modules are verified functionally and against Python golden references using configurable parameters.

---

## 2. How to Reproduce Verification & Synthesis

### 2.1 Run All 11 Testbenches (Icarus Verilog + Vivado XSim)
- **Windows PowerShell (runs Python vector gen + Icarus Verilog 12.0 `-Wall` + Vivado XSim 2025.1):**
  ```powershell
  powershell -ExecutionPolicy Bypass -File hw\post_processing\run_tests.ps1
  ```
- **Bash / Linux / Git Bash (Icarus Verilog):**
  ```bash
  ./hw/post_processing/run_tests.sh
  ```
- **Single Module Example (Vivado XSim):**
  ```powershell
  cd member3
  xvlog -sv rtl\bias_adder.sv testbench\tb_bias_adder.sv
  xelab tb_bias_adder -s sim_bias_adder
  xsim sim_bias_adder -runall
  ```

### 2.2 Run Vivado Batch Synthesis (`vivado_synth.tcl`)
```powershell
vivado -mode batch -nojournal -nolog -source hw\post_processing\vivado_synth.tcl
```

---

## 3. Measured Vivado Synthesis Results (2025.1)

> **Device Note:** The local Vivado 2025.1 installation does not include Zynq-7000 (`xc7z020clg400-1`) device files, so `vivado_synth.tcl` automatically targeted the installed **Artix-7 speed grade `-1` part (`xc7a12tcsg325-1`)**, which shares the identical 7-Series LUT6/FD/DSP48E1 programmable logic fabric and `-1` timing model as `XC7Z020`. Final `xc7z020clg400-1` post-implementation timing must still be measured once Zynq-7000 part support and full-system top-level integration are run.

### 3.1 Hierarchical Resource Utilization (`member3_postprocess_top`, all options enabled)
From [vivado_utilization.rpt](../../reports/post_processing/vivado_utilization.rpt):

| Instance | Module | Total LUTs | Logic LUTs | LUTRAMs | FFs | RAMB36 | DSP48E1 |
|---|---|---:|---:|---:|---:|---:|---:|
| `member3_postprocess_top` *(total)* | *(top)* | **1,599** | **1,563** | **36** | **1,298** | **0** | **6** |
| *(top-level glue)* | `member3_postprocess_top` | 49 | 49 | 0 | 54 | 0 | 0 |
| `u_bias_adder` + `u_activation` + `u_fc_mac` | *(inlined/grouped)* | 77 | 77 | 0 | 55 | 0 | 1 |
| `u_requantizer` | `requantizer` | 450 | 450 | 0 | 135 | 0 | 4 |
| `gen_pool.u_pooling` | `pooling_unit` | 448 | 412 | 36 | 172 | 0 | 0 |
| `gen_gap.u_gap` | `global_avg_pool` | 341 | 341 | 0 | 122 | 0 | 1 |
| `u_fc_ctrl` | `fc_controller` | 184 | 184 | 0 | 191 | 0 | 0 |
| `u_argmax` | `argmax_unit` | 48 | 48 | 0 | 50 | 0 | 0 |
| `u_class_output` | `class_output` | 6 | 6 | 0 | 519 | 0 | 0 |

**Relative to XC7Z020 Budget (53,200 LUTs, 106,400 FFs, 140 RAMB36, 220 DSP48E1):**  
~3.0% LUTs, ~1.2% FFs, 0% BRAM, ~2.7% DSPs. Setting `ENABLE_GAP=0` or `ENABLE_POOL=0` reduces this further.

### 3.2 Post-Synthesis Timing Summary (100 MHz Target, `10.000 ns` period)
From [vivado_timing.rpt](../../reports/post_processing/vivado_timing.rpt):
- **Worst Negative Slack (WNS):** **`+1.616 ns`** (Setup **MET**, `0` failing endpoints out of `3,365`)
- **Worst Hold Slack (WHS):** **`+0.108 ns`** (Hold **MET**)
- **Worst Pulse Width Slack (WPWS):** **`+3.750 ns`** (**MET**)
- **Estimated Pre-Route $F_{\max}$:** ~119.3 MHz (post-synthesis; post-place-and-route on `xc7z020clg400-1` still required).

---

## 4. Signals Member 4 Must Connect (`member3_postprocess_top.sv`)

- **Clock / Reset:** `clk`, `rst_n` (synchronous active-low)
- **Control / Mode (`layer_scheduler`):** `start`, `mode_fc`, `act_sel[1:0]`, `pool_en`, `pool_mode`, `gap_en`, `cfg_height[7:0]`, `cfg_width[7:0]`, `cfg_channels[9:0]`, `cfg_kernel[3:0]`, `cfg_stride[3:0]`, `cfg_pad[2:0]`, `cfg_out_elems`, `cfg_pp_wr_base`
- **Quantization / GAP Params:** `quant_mult`, `quant_shift`, `quant_out_zp`, `gap_inv_mult`, `gap_inv_shift`
- **FC Config:** `cfg_fc_in_features`, `cfg_fc_out_classes`, `cfg_fc_feat_base`, `cfg_fc_wt_base`, `cfg_fc_bias_base`
- **Member 2 Conv Stream:** `conv_acc_valid`, `conv_acc_ready`, `conv_acc_in[31:0]`, `conv_bias_in[31:0]`
- **Member 1 BRAMs:**
  - `bram_controller` write: `pp_wr_en`, `pp_wr_addr`, `pp_wr_data`, `pp_wr_ready`
  - `bram_controller` read (muxed during `mode_fc=1`): `feat_rd_en`, `feat_rd_addr`, `feat_rd_data`, `feat_rd_valid`
  - `weight_buffer` read (muxed during `mode_fc=1`): `wt_rd_en`, `wt_rd_addr`, `wt_rd_data`, `wt_rd_valid`
- **Member 4 Output & Status (`output_interface.sv`):** `class_out_valid`, `class_out_ready`, `predicted_class`, `class_scores` (packed `MAX_CLASSES * 32` bits), `busy`, `done`, `error`

---

## 5. Handover Package Inventory

- **RTL (`hw/post_processing/rtl/`):** 10 core modules + `member3_postprocess_top.sv`
- **Testbenches (`hw/post_processing/tb/`):** 11 self-checking testbenches (`tb_*.sv`)
- **Python Reference (`hw/post_processing/python_reference/`):** `quantization_reference.py`, `pooling_reference.py`, `fc_reference.py`, `generate_test_vectors.py`, plus 5 `.hex` vector files
- **Simulation Artifacts (`hw/post_processing/simulation/`):** Icarus + XSim logs in `logs/`, VCD waveforms in `waveforms/`, Vivado utilization/timing/DRC reports in `reports/post_processing/`
- **Documentation (`hw/post_processing/docs/`):** `MEMBER3_ARCHITECTURE.md`, `MEMBER3_INTERFACE.md`, `ARITHMETIC_SPECIFICATION.md`, `INTEGRATION_GUIDE.md`, `KNOWN_ISSUES.md`, and this report.
