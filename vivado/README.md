# Vivado Project (Zynq PS + CNN accelerator)

Vivado 2025.2 project for the PYNQ-Z2 (`xc7z020clg400-1`): Zynq PS, AXI DMA,
SmartConnect and the CNN accelerator wrapped as an AXI IP in block design
`wafer_cnn_system`.

| Path | Contents |
|---|---|
| `FPGA_CNN_Wafer.xpr` | Vivado project file |
| `FPGA_CNN_Wafer.srcs/` | Block design (`.bd`), IP configs (`.xci`), the full-inference sim testbench and the synth checkpoint |
| `cnn_axi_bd_wrapper.v` | Verilog wrapper used as a block-design module reference |
| `cnn_inference.wcfg` | Saved waveform configuration |
| `overlay/wafer_cnn.bit`, `overlay/wafer_cnn.hwh` | PYNQ overlay: copy both to the board (e.g. `/home/xilinx/wafer_cnn/`) |

Implementation reports (timing, utilization, power) are in [`../reports/implementation/`](../reports/implementation/).
The quantized model package used by the testbench is in [`../model/exports/`](../model/exports/).

## Generated output is not tracked

`FPGA_CNN_Wafer.{cache,gen,hw,ip_user_files,runs,sim}/` are build products and
are ignored by git. Vivado regenerates them: open the project, then *Generate
Output Products* on the block design and run synthesis and implementation.
After a new bitstream, copy it and the `.hwh` into `overlay/`:

```text
FPGA_CNN_Wafer.runs/impl_1/wafer_cnn_system_wrapper.bit                      -> overlay/wafer_cnn.bit
FPGA_CNN_Wafer.gen/sources_1/bd/wafer_cnn_system/hw_handoff/wafer_cnn_system.hwh -> overlay/wafer_cnn.hwh
```

## Known issue: integration RTL is not in the repository

The project's `sources_1` and `sim_1` sets reference the top-level integration
RTL by a path outside the repository
(`$PPRDIR/../../Downloads/FPGA_CNN_Wafer_Vivado/FPGA_CNN_Wafer_Vivado/rtl/`, on
the machine that built it). Those files are not committed:

`cnn_accelerator_top.sv`, `cnn_axi_wrapper.sv`, `cnn_layer_scheduler.sv`,
`cnn_operation_controller.sv`, `dw_layer_engine.sv`, `pw_layer_engine.sv`,
`same_pad_window_generator.sv`, `q30_requantizer.sv`, `fc2_q30_score.sv`,
`tb_cnn_axi_wrapper.sv`, plus that folder's copies of `argmax_unit`,
`depthwise_mac`, `feature_map_buffer`, `mac_array`, `mac_unit`,
`pointwise_mac`, `pooling_unit` and `weight_buffer`.

Until they are added (e.g. under `hw/integration/rtl/`) and the project is
re-pointed at them, the project cannot be rebuilt from a clean clone.

`FPGA_CNN_Wafer.srcs/sim_1/imports/simulation/tb_full_cnn_inference.sv` loads
its memories from `exports/...` relative paths. Those resolve when the
simulator runs from `../model/`.
