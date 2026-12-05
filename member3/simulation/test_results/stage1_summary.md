# Stage 1 Verification Summary

**Date:** 2026-12-03  
**Simulators:** Icarus Verilog 12.0 (`-g2012 -Wall`) & AMD/Xilinx Vivado Simulator v2025.1.0 (`xsim`)

| Module | RTL | Testbench | Checks Passed | Icarus 12 (`-Wall`) | Vivado XSim `2025.1` |
|---|---|---|---:|:---:|:---:|
| `bias_adder` | `rtl/bias_adder.sv` | `testbench/tb_bias_adder.sv` | 506 | PASS (0 warnings) | PASS |
| `relu_unit` | `rtl/relu_unit.sv` | `testbench/tb_relu_unit.sv` | 524 | PASS (0 warnings) | PASS |
| `activation_unit` | `rtl/activation_unit.sv` | `testbench/tb_activation_unit.sv` | 48 | PASS (0 warnings) | PASS |
| `argmax_unit` | `rtl/argmax_unit.sv` | `testbench/tb_argmax_unit.sv` | 40 | PASS (0 warnings) | PASS |
| `class_output` | `rtl/class_output.sv` | `testbench/tb_class_output.sv` | 25 | PASS (0 warnings) | PASS |
| **Total (Stage 1)** | **5 modules** | **5 testbenches** | **1143** | **5/5 PASS** | **5/5 PASS** |

Note: Vivado synthesis (`xc7z020clg400-1`) has not yet been run; synthesis and resource/timing measurement will be performed after completing the remaining RTL modules.
