# Member 3 — Post-Processing & Classification Subsystem

**Project:** FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection (PYNQ-Z2 / XC7Z020)  
**Branch:** `member3`  
**Owner:** Member 3 (Post-Processing & Classification)

## Current Status
- **Phase 1 (Project Inspection & Architecture):** Complete — see [docs/MEMBER3_ARCHITECTURE.md](docs/MEMBER3_ARCHITECTURE.md)
- **Phase 2 (Interface Specification):** Complete (aligned with `hw/input_memory/docs/input_memory_interface.md`) — see [docs/MEMBER3_INTERFACE.md](docs/MEMBER3_INTERFACE.md)
- **Phase 3/4/5 — Stage 1 Primitives:** 5/5 modules implemented and verified in Icarus Verilog 12.0 & Vivado XSim 2025.1 (`bias_adder`, `relu_unit`, `activation_unit`, `argmax_unit`, `class_output`) — see [simulation/test_results/stage1_summary.md](simulation/test_results/stage1_summary.md)
- **Stage 2 & Stage 3 (`pooling_unit`, `global_avg_pool`, `requantizer`, `fc_mac`, `fc_controller`, `member3_postprocess_top`):** Pending model quantization/layer confirmation or approval to proceed with parameterized defaults.

## Running Verification
- **Windows (Icarus Verilog + Vivado XSim — all 11 testbenches):**
  ```powershell
  powershell -ExecutionPolicy Bypass -File hw\post_processing\run_tests.ps1
  ```
- **Bash / Linux / Git Bash (Icarus Verilog):**
  ```bash
  ./hw/post_processing/run_tests.sh
  ```
- **Vivado Batch Synthesis:**
  ```powershell
  vivado -mode batch -nojournal -nolog -source hw\post_processing\vivado_synth.tcl
  ```

## Directory Layout
```text
hw/post_processing/
├── rtl/                 # Synthesizable SystemVerilog modules
├── tb/                  # Self-checking unit & integration testbenches
├── python_reference/    # Quantization, pooling, FC golden references & vectors
├── simulation/
│   ├── logs/            # Simulator logs (Vivado xsim & Icarus Verilog)
│   ├── waveforms/       # VCD waveform dumps
│   └── stage1_summary.md
├── docs/                # Architecture, interface, arithmetic, integration, known issues
├── run_tests.sh / run_tests.ps1
└── vivado_synth.tcl     # Batch synthesis -> reports/post_processing/
```
