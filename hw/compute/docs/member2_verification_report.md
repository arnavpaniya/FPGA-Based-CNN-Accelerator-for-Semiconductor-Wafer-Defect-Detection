# Member 2 Verification Report

Date: 2026-12-04

## Result

All 11 preserved Member 2 testbenches compiled and simulated successfully with
Icarus Verilog 14.0 before cleanup. Every compile and `vvp` run exited with status
0. After cleanup, all 11 tops compiled again with Icarus's null target; no new
simulation executable was produced.

| Testbench top | Result and recorded coverage |
|---|---|
| `tb_mac_unit` | PASS, 131,087 checks |
| `tb_accumulator` | PASS, 16 checks |
| `tb_window_generator` | PASS, 123 windows across widths 3, 5, 6, 7, and 48 |
| `tb_mac_array` | PASS, LANES=2: 262,687 checks; LANES=4: 262,691 checks |
| `tb_mac_array_lanes1` | PASS, 8 checks |
| `tb_depthwise_mac` | PASS, 153 accepted, 151 completed, 2 aborted; primitive wrap result `0x80000000` after 131,072 products |
| `tb_pointwise_mac` | PASS, LANES=2 and 4; 131,269 and 131,322 contributions; 2 aborts per configuration |
| `tb_pointwise_max_count` | PASS, exactly 262,143 accepted channels; result `0xffffc000` |
| `tb_member2_integration` | PASS, 18 windows, 10-edge depthwise latency, reset abort and stalls checked |
| `tb_depthwise_memory_integration` | PASS with actual Member 1 line/weight buffers; 2 frames, 12 windows, 3 weight reads |
| `tb_pointwise_memory_scheduler` | PASS with actual Member 1 feature/weight buffers and a testbench scheduler model; 12 requests/responses, 10 contributions, 2 tiles |

The testbench-only pointwise scheduler is contract-level verification. The project
has no actual Member 3/4 RTL or top-level integration, so these results do not
claim full-system integration.

## Commands

Run from the project directory. Use a fresh output name when running simulations.

~~~powershell
& 'C:\iverilog\bin\iverilog.exe' -g2012 -Wall -s <top> -o simulation/<unique>.vvp <explicit source dependencies>
& 'C:\iverilog\bin\vvp.exe' simulation/<unique>.vvp
~~~

Post-clean compile-only verification used:

~~~powershell
& 'C:\iverilog\bin\iverilog.exe' -g2012 -Wall -s <top> -tnull <same explicit source dependencies>
~~~

Icarus reports missing-timescale notices and a constant-select sensitivity notice
in `mac_unit.sv`. They did not fail compilation. Vivado, Yosys, and the checked
lint tools were unavailable; no synthesis or FPGA result is claimed.

## Cleanup and integrity

- Removed 75 generated `.vvp` simulation binaries from the old `tb/member2/` folder. No generated
  simulation binaries remain there.
- Preserved all RTL, all original and supplemental testbench sources, Member 1
  files, scripts, README files, and project configuration. No Member 1/3/4 file was
  modified or deleted.
- Final SHA-256 comparison: all 59 existing SystemVerilog files and all 70 files
  under Member 1 are unchanged. Of the 152 baseline files, only the 64 prior
  `.vvp` binaries were removed; the Member 2 handoff was consolidated and this
  report was added.
- `integration_contract_review.md` is the Member 2 interface/integration handoff.
  This report is the single concise regression summary.

No source RTL was modified during cleanup.
