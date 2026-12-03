# Member 3 — Post-Processing & Classification Subsystem

**Project:** FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection (PYNQ-Z2 / XC7Z020)  
**Branch:** `member3`  
**Owner:** Member 3 (Post-Processing & Classification)

## Current Status
- **Phase 1 (Project Inspection & Architecture):** Complete — see [docs/MEMBER3_ARCHITECTURE.md](docs/MEMBER3_ARCHITECTURE.md)
- **Phase 2 (Interface Specification):** Complete (aligned with `member1/docs/input_memory_interface.md`) — see [docs/MEMBER3_INTERFACE.md](docs/MEMBER3_INTERFACE.md)
- **Phase 3–7 (RTL, Testbenches, Python Golden Reference, Integration, Vivado Synthesis):** Pending user approval of architecture & interfaces

## Directory Layout
```text
member3/
├── rtl/                 # Synthesizable SystemVerilog modules (10 core + wrapper)
├── testbench/           # Self-checking unit & integration testbenches
├── python_reference/    # Quantization, pooling, FC golden references & vector generators
├── simulation/
│   ├── logs/            # Simulator logs (Vivado xsim / Icarus Verilog)
│   ├── waveforms/       # Waveform dumps
│   └── test_results/    # Pass/fail summaries
└── docs/
    ├── MEMBER3_ARCHITECTURE.md
    └── MEMBER3_INTERFACE.md
```
