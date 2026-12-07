# MEMBER 3 — ARCHITECTURE SPECIFICATION
## FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection

**Target Hardware:** PYNQ-Z2 (Xilinx Zynq-7000 `XC7Z020CLG400-1`)  
**Target Clock:** 100 MHz (provisional, pending Vivado implementation timing closure)  
**HDL Language:** Synthesizable SystemVerilog  
**Branch:** `member3`  
**Status:** Phase 1 Complete — **Member 1 Interfaces Inspected; Awaiting PyTorch Model & Member 2/4 Confirmation**

---

## 1. Repository & Toolchain Inspection Summary

### 1.1 Existing Repository Files Inspected
Inspection of `FPGA-Based-CNN-Accelerator-for-Semiconductor-Wafer-Defect-Detection` (`main` and `origin/member1/input-memory`) found:
- **Root `README.md`:** Defines the 4-member ownership split, global FSM states, common signal conventions, and the architecture-freeze checklist (all items currently unchecked).
- **Member 1 (`member1/` — Complete & Verified in Icarus Verilog 13.0):**
  - `member1/docs/input_memory_interface.md` and 10 RTL modules (`axi_stream_input`, `input_fifo`, `image_formatter`, `input_controller`, `line_buffer`, `weight_buffer`, `feature_map_buffer`, `bram_controller`, `ping_pong_controller`, `memory_address_generator`).
  - **Key Verified Team Conventions from Member 1:**
    - Synchronous active-low reset (`rst_n`) across all modules.
    - Single-cycle `start` and `done` pulses.
    - 1-cycle synchronous BRAM read latency (`rd_data` / `rd_valid` one edge after `rd_en`).
    - Packed vectors (`[N*W-1:0]`) instead of unpacked array ports for cross-simulator (Icarus Verilog + Vivado) and synthesis compatibility.
    - `bram_controller` provides Member 3's write port (`pp_wr_en`, `pp_wr_addr[11:0]`, `pp_wr_data[7:0]` signed INT8, `pp_wr_ready` granted when `busy && !in_wr_en`) and read port (`rd_en`, `rd_addr[11:0]`, `rd_data[7:0]` signed, `rd_valid`).
    - `weight_buffer` stores both weights and biases (`DEPTH=4096`, 8-bit words, 4-lane packed `32b` read `rd_data[31:0]`, 1-cycle read latency; layer scheduler tracks bias base offsets).
- **Member 2 (Compute Engine):** Not yet present in the repository.
- **Member 4 (Global Control & Top-Level):** Not yet present in the repository (`wafer_cnn_top.sv`, `layer_scheduler.sv`, `output_interface.sv`).
- **PyTorch Model & Quantization Metadata:** Not yet present in the repository (confirmed by `README.md` §12 and `member1/docs/input_memory_interface.md` §9).

### 1.2 Available Host Toolchain
| Tool | Version / Path | Role |
|---|---|---|
| AMD/Xilinx Vivado | `2025.1` (`C:\Xilinx\2025.1\Vivado\bin\vivado.bat`) | Synthesis, implementation, timing/resource reporting for `XC7Z020` |
| Vivado Simulator (`xvlog` / `xelab` / `xsim`) | `v2025.1.0` (`C:\Xilinx\2025.1\Vivado\bin\`) | Primary SystemVerilog simulation & waveform generation |
| Icarus Verilog (`iverilog` / `vvp`) | `v12.0` (`C:\iverilog\bin\`) | Secondary quick check (aligning with Member 1's `-g2012` flow) |
| Python + PyTorch | Python `3.13.5`, `torch 2.11.0+cpu` | Golden numerical reference & test vector generation |

---

## 2. Subsystem Scope & Responsibilities

Member 3 implements two coupled functional domains between Member 2 (4-lane convolution MAC engine), Member 1 (BRAM feature/weight storage), and Member 4 (global FSM, `layer_scheduler`, and `output_interface.sv`):

1. **Post-Processing Pipeline (`A`)**: Transforms raw signed `INT32` convolution accumulations from Member 2 into quantized `INT8` output feature maps via bias addition, fixed-point requantization, configurable activation, and optional spatial pooling or global average pooling, writing results to Member 1's `bram_controller.pp_wr_*`.
2. **Classification Engine (`B`)**: Reads the final feature vector from `bram_controller` and FC weights/biases from `weight_buffer`, executes the final fully connected (FC) classifier, selects the winning defect class index via `argmax`, and latches scores/prediction for Member 4's `output_interface.sv`.

Member 3 explicitly **does not** duplicate:
- Member 1's BRAM buffers, `bram_controller`, `ping_pong_controller`, or `memory_address_generator`.
- Member 2's convolution window generator or 4-lane conv MAC array.
- Member 4's `main_fsm`, `layer_scheduler`, `axi_lite_registers`, or `wafer_cnn_top.sv`.

---

## 3. Data Flow Architecture

```mermaid
flowchart LR
    M2["Member 2: Conv MAC Engine<br/>(INT32 accumulator_out)"] --> BA["1. bias_adder<br/>(+ per-channel bias)"]
    M1WB["Member 1: weight_buffer<br/>(weights + bias offsets)"] --> BA
    BA --> RQ["2. requantizer<br/>(mult, shift, zp, round, sat -> INT8)"]
    RQ --> ACT["3. activation_unit<br/>(wraps relu_unit / bypass)"]
    ACT --> POOL["4. pooling_unit<br/>(Max/Avg configurable window)"]
    ACT --> GAP["5. global_avg_pool<br/>(Optional spatial channel avg)"]
    POOL --> M1BC["Member 1: bram_controller<br/>(pp_wr_* -> feature_map_buffer)"]
    GAP --> M1BC

    M1BC -- "rd_* (1-cyc BRAM)" --> FCM["7. fc_mac<br/>(Signed INT8xINT8 -> INT32 + bias)"]
    M1WB -- "rd_data[31:0] (4x INT8)" --> FCM
    FCC["6. fc_controller<br/>(Addr & MAC sequencing)"] <--> FCM
    FCC --> M1BC
    FCC --> M1WB
    FCM --> ARG["8. argmax_unit<br/>(Signed score comparison)"]
    ARG --> CO["9. class_output<br/>(Packed scores + predicted_class)"]
    FCM --> CO
    CO --> M4["Member 4: output_interface.sv"]
```

> **Ordering Note:** Whether `relu_unit` precedes or follows `requantizer` (and whether pooling/GAP is enabled on a given layer) will be verified against the exported quantized PyTorch graph. `member3_postprocess_top.sv` keeps these stages modular and bypass-capable.

---

## 4. Module Descriptions

### A. Post-Processing Modules

| # | Module | Hardware Function | Arithmetic / Key Features |
|---|---|---|---|
| 1 | `bias_adder.sv` | Adds channel-specific trained bias to raw convolution accumulator. | Signed addition (`ACC_W + BIAS_W`), configurable saturation/wrap, `valid`/`ready` handshake. |
| 2 | `requantizer.sv` | Rescales wide signed `INT32` post-bias values to target layer width (`INT8`). | Signed 64-bit intermediate multiply (`val * M`), configurable arithmetic right shift, rounding mode, optional output zero-point, signed saturation. |
| 3 | `relu_unit.sv` | Applies $\text{ReLU}(x) = \max(0, x)$ (or zero-point clamp if asymmetric). | Signed comparison, passes positive values unchanged, `valid`/`ready` handshake. |
| 4 | `activation_unit.sv` | Selectable activation wrapper controlled by Member 4's `layer_scheduler`. | Instantiates `relu_unit` plus bypass path (`act_sel`). Extra activations added only if required by verified PyTorch model. |
| 5 | `pooling_unit.sv` | Reduces spatial feature-map dimensions ($H \times W$). | Configurable kernel ($K$), stride ($S$), padding ($P$), and mode (max; avg if required). Signed handling, line-buffered streaming. |
| 6 | `global_avg_pool.sv` | Computes spatial mean per channel across $H \times W$. | Wide signed accumulator (`DATA_W + ceil(log2(H*W))`), fixed-point reciprocal scaling/division, configurable $H, W, C$. Enabled only if model uses GAP. |

### B. Classification Modules

| # | Module | Hardware Function | Arithmetic / Key Features |
|---|---|---|---|
| 7 | `fc_controller.sv` | Sequences FC execution across `IN_FEATURES` and `OUT_CLASSES`. | Drives 1-cycle sync reads on Member 1 `bram_controller` (`rd_*`) and `weight_buffer` (`rd_*`), controls `fc_mac`, streams scores to `argmax_unit` & `class_output`. |
| 8 | `fc_mac.sv` | Sequential signed MAC for $Y_c = \sum_i (X_i \cdot W_{c,i}) + B_c$. | Signed `INT8 x INT8 -> INT16`, `INT32` accumulator (maps to 1 DSP48E1), explicit `clear_acc` / `load_bias`, overflow detection. |
| 9 | `argmax_unit.sv` | Finds index of maximum signed score across `NUM_CLASSES` (provisional 9). | Signed comparison (`$signed(score) > $signed(max_score)`), deterministic tie-break (lowest index wins), handles all-negative scores. |
| 10 | `class_output.sv` | Registers predicted class index and packed vector of class scores for Member 4. | Holds `predicted_class`, packed `class_scores[MAX_CLASSES*SCORE_W-1:0]` (matching Member 1 packed-vector convention), `valid`, `done`, `error`. |

### C. Integration Wrapper

| # | Module | Hardware Function |
|---|---|---|
| 11 | `member3_postprocess_top.sv` | Integrates post-processing and classification blocks, connecting Member 2 stream in, Member 1 `bram_controller.pp_wr_*` / `rd_*` & `weight_buffer`, and Member 4 control/output. |

---

## 5. Dependency Map

```
Stage 1 — Model-Independent Primitives (ready to implement against approved interfaces):
  [1] bias_adder.sv
  [2] relu_unit.sv
  [3] activation_unit.sv  ──depends on──> [2] relu_unit.sv
  [4] argmax_unit.sv
  [5] class_output.sv

Stage 2 — Configurable Spatial / Fixed-Point Operators:
  [6] pooling_unit.sv     (needs confirmed K/S/P & avg vs max from model)
  [7] global_avg_pool.sv  (needs confirmation if GAP is in model)
  [8] requantizer.sv      (needs confirmed mult/shift/round/zp rules from model)

Stage 3 — Classifier & Subsystem Integration:
  [9]  fc_mac.sv          (needs Member 2 MAC sharing vs standalone DSP decision)
  [10] fc_controller.sv   ──coordinates with──> [9] fc_mac.sv, Member 1 bram_controller & weight_buffer
  [11] member3_postprocess_top.sv ──integrates──> [1..10], Member 1, Member 2, Member 4
```

---

## 6. Arithmetic & XC7Z020 Resource Baseline

- **Device:** `XC7Z020CLG400-1` (53,200 LUTs, 106,400 FFs, 220 DSP48E1, 140 RAMB36).
- **Explicit Signedness:** All activations, weights, biases, accumulators, multipliers, and scores declared `logic signed [...]`.
- **No Silent Truncation:**
  - `bias_adder`: 33-bit sign-extended intermediate sum with configurable saturation to `[-2^31, 2^31-1]`.
  - `requantizer`: 64-bit signed multiply + rounding + arithmetic right shift + zero-point + signed clamp (`[-128, 127]`), pipelined (3 stages) for 100 MHz timing closure.
  - `fc_mac`: `INT8 x INT8` into `INT32` accumulator (1 DSP48E1; exact for up to 131,072 terms).
- **Bias Width Alignment with Member 1 `weight_buffer`:** Since `weight_buffer` stores 8-bit words and returns `4 x INT8` (`32b`) per read at `rd_addr + 0..3`, a 32-bit bias stored in `weight_buffer` aligns directly to one 32-bit `weight_buffer.rd_data` read (little-endian byte packing must be confirmed with Member 1 & Member 4).

---

## 7. Remaining Missing Specifications

| ID | Missing Item | Impacted Modules | Status |
|---|---|---|---|
| **M-1** | PyTorch model architecture (layers, channels, kernels, FC `IN_FEATURES`) | `fc_controller`, `pooling_unit`, `global_avg_pool`, `member3_postprocess_top` | Open (no model in repo yet) |
| **M-2** | Confirmed input size (`48x48`?) & class count (`9`?) + class-to-label map | `argmax_unit`, `class_output`, `fc_controller` | Open |
| **M-3** | Quantization metadata (symmetric vs asymmetric, per-tensor vs per-channel, mult/shift/rounding) | `requantizer`, `bias_adder`, `relu_unit` | Open |
| **M-4** | Activation types per layer & ReLU/requantizer ordering | `activation_unit`, `member3_postprocess_top` | Open |
| **M-5** | Pooling config per layer & whether GAP is present | `pooling_unit`, `global_avg_pool` | Open |
| **M-6** | Member 2 output interface (1-lane serialized INT32 vs 4 parallel INT32 lanes) & FC MAC reuse | `bias_adder`, `fc_mac`, `member3_postprocess_top` | Open (Member 2 RTL not yet in repo) |
| **M-7** | Member 1 `weight_buffer` byte ordering for 32-bit biases & `bram_controller` BRAM vs DDR final decision | `fc_controller`, `member3_postprocess_top` | Open (flagged in Member 1 §9) |
| **M-8** | Member 4 `layer_scheduler` & `output_interface.sv` exact ports | `activation_unit`, `class_output`, `member3_postprocess_top` | Open (Member 4 RTL not yet in repo) |
