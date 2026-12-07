# FPGA-Based CNN Accelerator for Semiconductor Wafer Defect Detection

**Target platform:** PYNQ-Z2 development board  
**FPGA device:** Xilinx Zynq-7000 XC7Z020  
**Architecture:** ARM Processing System (PS) + FPGA Programmable Logic (PL)  
**Model framework:** PyTorch  
**Hardware description language:** SystemVerilog  
**Project type:** FPGA-based CNN inference accelerator

---

## Repository Structure

```text
hw/                      RTL subsystems; each has rtl/, tb/, docs/, simulation/ and run_tests.sh
├── input_memory/        Member 1: AXI-Stream input, formatter, line buffer, BRAM / ping-pong memory
├── compute/             Member 2: window generator, depthwise/pointwise MACs, MAC array, accumulator
└── post_processing/     Member 3: bias, requantization, ReLU, pooling, GAP, FC, argmax (+ Python golden reference)
vivado/                  Member 4: Vivado 2025.2 project, Zynq block design, AXI wrapper, PYNQ overlay (.bit/.hwh)
model/exports/           Quantized model packages: INT8 weights, biases, Q30 requant, configs, golden vectors
reports/
├── implementation/      Full-system post-route timing, utilization, power and clock reports
└── post_processing/     Post-processing subsystem synthesis reports
platform/                Web platform: Next.js dashboard, FastAPI backend, PYNQ-Z2 bridge
Makefile                 make sim | backend | frontend | test | build
```

See [`vivado/README.md`](vivado/README.md) for a known issue: the integration RTL the Vivado project uses is not yet committed.

### RTL Simulation Quick Start

Requires Icarus Verilog (`iverilog`, `vvp`) with `-g2012` support and Python 3.

```bash
make sim                   # all three subsystems
make sim-compute           # or one subsystem: sim-input-memory | sim-compute | sim-post-processing
```

### Web Platform Quick Start

```bash
# Terminal 1 — FastAPI Backend (http://localhost:8000)
make backend

# Terminal 2 — Next.js Dashboard (http://localhost:3000)
make frontend

# Run backend tests & Next.js production build
make test && make build
```

See [`platform/README.md`](platform/README.md) and [`platform/CONTEXT.md`](platform/CONTEXT.md) for architecture details and PYNQ-Z2 hardware bridge setup.

---

## 1. Project Overview

This project aims to design and implement an FPGA-based Convolutional Neural Network (CNN) accelerator for semiconductor wafer defect detection.

The CNN model is trained in software using PyTorch. Its trained parameters are then mapped to an FPGA-based accelerator, where inference operations are performed by dedicated hardware modules.

The Zynq Processing System (PS) handles host-side communication, accelerator configuration and result retrieval. The Programmable Logic (PL) implements the CNN computation, local memory management, post-processing and classification.

The primary objective is to build a reusable, resource-conscious accelerator and evaluate its inference latency, throughput, FPGA resource utilization and power.

## 2. Problem Statement

Semiconductor wafer inspection requires identifying and classifying defects that may affect individual dies or regions of a wafer. CNN inference can involve repeated convolution and multiply-accumulate operations. Executing these operations entirely on a general-purpose processor may not meet the desired performance or efficiency requirements.

This project investigates hardware acceleration of CNN inference by mapping the computationally intensive operations to FPGA logic.

Project objectives:

- Reduce inference latency compared with the software reference implementation, where achievable.
- Exploit hardware parallelism for CNN computation.
- Reduce unnecessary external-memory transfers through local FPGA buffers.
- Balance LUT, flip-flop, DSP and BRAM utilization.
- Classify wafer defect images into the model's supported categories (nine classes is the current project assumption and must be verified against the model's label mapping).

## 3. Proposed Solution

The proposed system is a hardware-software co-designed CNN inference accelerator.

### Processing System (PS)

The ARM Cortex-A9 Processing System is responsible for:

- Receiving or obtaining the input image from the host.
- Preparing and transferring input data.
- Configuring accelerator registers and layer parameters.
- Managing DMA transfers.
- Starting and monitoring accelerator execution.
- Retrieving classification scores, predicted class and status.

### Programmable Logic (PL)

The FPGA fabric is responsible for:

- Receiving and buffering input data.
- Storing weights, biases and intermediate feature maps.
- Generating convolution windows.
- Performing depthwise and pointwise MAC operations where required by the model.
- Performing bias addition and requantization.
- Applying model-required activation and pooling operations.
- Performing final feature reduction and classification.
- Returning results to the PS.

The design uses a shared, configurable compute engine so that hardware resources can be reused across CNN layers rather than building a separate complete convolution engine for every layer.

## 4. System Architecture and Data Flow

The high-level inference data flow is:

```text
Host / Input Image
        |
        v
ARM Processing System (PS)
        |
        v
AXI DMA / AXI-Stream
        |
        v
Input Interface and Formatter
        |
        v
Input Feature-Map Buffer
        |
        v
Window Generation
        |
        v
Depthwise Convolution (if present)
        |
        v
Pointwise Convolution (if present)
        |
        v
Bias Addition
        |
        v
Requantization
        |
        v
Activation (if present)
        |
        v
Pooling (if present)
        |
        v
Intermediate Feature-Map Storage
        |
        +----> Next configured CNN layer
        |
        v
Final Feature Reduction (if required)
        |
        v
Fully Connected Layer (if present)
        |
        v
Argmax / Class Selection
        |
        v
Output Interface
        |
        v
ARM Processing System / Host
```

The exact sequence of operations must follow the trained PyTorch model. Do not implement an operation merely because it appears in this generic architecture; first confirm that the model uses it.

### 4.1 Processing System

The PS manages host-side tasks and controls the accelerator through AXI interfaces. It does not need to perform the FPGA datapath's individual MAC operations.

### 4.2 Programmable Logic

The PL contains the custom accelerator datapath, local buffers, control logic and output path. It performs the inference operations configured for each model layer.

## 5. Initial Hardware Design Baseline

| Parameter | Initial baseline | Status |
|---|---|---|
| Development board | PYNQ-Z2 | Confirmed in team report |
| FPGA device | Zynq-7000 XC7Z020 | Confirmed in team report |
| Model source | PyTorch checkpoint and model definition | To be supplied/inspected |
| Input dimensions | 48 × 48 | Verify against preprocessing |
| Number of classes | 9 | Verify against label mapping |
| Convolution | Depthwise + pointwise where used | Verify per layer |
| Arithmetic | Signed INT8 operands | Quantization mapping required |
| Accumulator | INT32 initial target | Verify worst-case range |
| Compute engine | Shared engine; four MAC lanes initially | Compare through synthesis |
| Memory | On-chip BRAM | Size from tensor shapes |
| Host interface | AXI-Lite and AXI DMA / AXI-Stream | Integration task |
| Clock | 100 MHz initial target | Timing closure required |
| Zero skipping | Not in first dense baseline | Future evaluation |

These are planning values, not claims of achieved performance. The final dimensions, channel counts, kernel sizes, quantization parameters, memory sizes and MAC-lane count must be checked against the actual trained model and implementation reports.

## 6. CNN Computation

### 6.1 Convolution

Convolution applies a learned kernel to a local region of an input feature map. Each input value is multiplied by a corresponding weight and the products are accumulated.

A simplified single-channel expression is:

\[
Y(i,j)=\sum_m\sum_n X(i+m,j+n)W(m,n)
\]

where `X` is the input feature map, `W` is the kernel and `Y` is the output feature map. Multi-channel convolution also sums across input channels.

### 6.2 Depthwise Convolution

Depthwise convolution applies a separate spatial filter to each input channel. It performs spatial filtering without mixing information across channels during that operation.

It can reduce computation and weight count compared with standard convolution when used as part of a depthwise-separable convolution block.

### 6.3 Pointwise Convolution

Pointwise convolution uses a 1 × 1 kernel to combine information across channels. It performs channel mixing and commonly follows depthwise convolution in a depthwise-separable block.

Depthwise and pointwise operations are only required for layers that use them in the trained model.

### 6.4 MAC Datapath

A multiply-accumulate (MAC) operation multiplies two operands and adds the product to a running sum.

The initial design target is four parallel MAC lanes using signed INT8 operands and a wider accumulator, initially INT32. Product and intermediate widths must be explicitly defined in RTL. The accumulator width must be checked against the largest reduction dimension and the model's numeric range.

### 6.5 Bias Addition

The bias stage adds the trained per-output-channel bias to the accumulated result. Bias width, scaling and alignment must match the exported model parameters.

### 6.6 Requantization

Requantization converts a wider accumulated result to the numeric representation expected by the next layer. The implementation must use the exported quantization parameters, including scale or multiplier/shift representation, rounding, zero-point handling where applicable and saturation behaviour.

Fake quantization during training alone is not a complete hardware specification.

### 6.7 Activation

ReLU is defined as:

\[
\operatorname{ReLU}(x)=\max(0,x)
\]

Implement ReLU only for layers that use it. If the model uses another activation or no activation, the hardware must reflect that instead.

### 6.8 Pooling and Feature Reduction

Pooling reduces spatial dimensions. The pooling type, window, stride and padding must match the model. Global average pooling should be included only if the model uses it.

### 6.9 Fully Connected Layer and Argmax

A fully connected layer computes class scores from the final feature representation when present in the model. An argmax unit selects the index of the largest score. The index-to-label mapping must come from the software training pipeline.

## 7. Memory Architecture

CNN inference moves input data, weights, biases and intermediate feature maps. The proposed design uses on-chip BRAM for local storage.

- **Input feature-map storage:** Holds the input tensor or current source feature map.
- **Output feature-map storage:** Holds results generated by the current layer.
- **Weight storage:** Supplies convolution and classifier weights.
- **Bias storage:** Supplies the corresponding bias parameters.
- **Intermediate activation storage:** Retains feature maps between layers.
- **Line buffer:** Retains image rows to support spatial-window generation and reuse.
- **Ping-pong buffering:** Alternates source and destination feature-map buffers between operations or layers.

The exact memory organization, capacity, address width, tensor layout and read latency must be agreed before module interfaces are frozen. All BRAM clients must use a defined arbitration policy; multiple modules must not drive the same memory port without arbitration.

## 8. AXI Communication

### 8.1 AXI4-Lite

AXI4-Lite provides the control and configuration path. It can be used by the PS to:

- Write a start command.
- Configure dimensions, operation modes and addresses.
- Set or select layer configuration.
- Read busy, done and error status.
- Read result or output metadata registers.

### 8.2 AXI4-Stream and AXI DMA

AXI4-Stream carries streaming input and output data. AXI DMA moves data between system memory and the accelerator's stream interface, reducing the need for the processor to manage every individual data beat.

The exact DMA direction, stream widths, transfer length, `TLAST` handling and buffering must be specified during integration.

## 9. RTL Module Ownership

The project is divided among four members. Each module has one primary owner. Owners must provide synthesizable RTL, a self-checking testbench, interface documentation and known limitations.

### Member 1 — Input Interface and Memory

**Folder:** `hw/input_memory/`

**Ownership:** Input reception, image formatting, local storage and memory movement.

| Module | Responsibility |
|---|---|
| `axi_stream_input.sv` | Receives AXI-Stream data and handles valid/ready/last |
| `input_fifo.sv` | Buffers incoming data and applies backpressure |
| `image_formatter.sv` | Formats the stream into the model's tensor order and numeric representation |
| `input_controller.sv` | Controls image loading and reports completion/error |
| `line_buffer.sv` | Provides spatial row reuse for window generation |
| `weight_buffer.sv` | Stores and supplies weights and associated metadata |
| `feature_map_buffer.sv` | Stores input and intermediate feature maps |
| `bram_controller.sv` | Sequences synchronous BRAM reads and writes |
| `ping_pong_controller.sv` | Selects source and destination feature-map buffers |
| `memory_address_generator.sv` | Generates bounded addresses for the agreed tensor layout |

**Handover:** RTL files, testbench, input-order tests, memory read/write tests, ping-pong tests, interface documentation and known issues.

### Member 2 — Shared CNN Compute Engine

**Folder:** `hw/compute/`

**Ownership:** Window generation and reusable depthwise/pointwise convolution datapath.

| Module | Responsibility |
|---|---|
| `window_generator.sv` | Produces the ordered spatial kernel window |
| `window_controller.sv` | Controls stride, padding, boundaries and window-valid timing |
| `depthwise_controller.sv` | Sequences depthwise operations |
| `depthwise_mac.sv` | Computes depthwise products and accumulation |
| `pointwise_controller.sv` | Sequences channel-mixing operations |
| `pointwise_mac.sv` | Computes 1 × 1 channel products |
| `mac_unit.sv` | Implements signed multiplication with a wider accumulator interface |
| `mac_array.sv` | Instantiates the initial four parallel MAC lanes |
| `accumulator.sv` | Maintains partial sums and clears at operation boundaries |
| `compute_scheduler.sv` | Selects and sequences compute modes and shared resources |

**Handover:** RTL files, MAC tests, depthwise and pointwise golden-reference comparisons, window tests, latency measurements and resource estimates.

### Member 3 — Post-Processing and Classification

**Folder:** `hw/post_processing/`

**Ownership:** Converts convolution accumulations into model-compatible feature maps and classification results.

| Module | Responsibility |
|---|---|
| `bias_adder.sv` | Adds per-output-channel bias |
| `requantizer.sv` | Applies exported scaling, rounding, zero-point and saturation rules |
| `relu_unit.sv` | Implements ReLU where required |
| `activation_unit.sv` | Selects the activation used by the model |
| `pooling_unit.sv` | Implements the model's pooling operation |
| `global_avg_pool.sv` | Reduces spatial dimensions if required |
| `fc_controller.sv` | Sequences fully connected operations |
| `fc_mac.sv` | Computes classifier dot products |
| `argmax_unit.sv` | Finds the index of the maximum class score |
| `class_output.sv` | Registers scores, predicted index and valid/done status |

**Handover:** RTL files, numerical golden vectors, rounding/saturation tests, pooling and classifier tests, label mapping and resource estimates.

### Member 4 — Control, AXI Integration and System Lead

**Folder:** `vivado/`

**Ownership:** Global sequencing, top-level integration, PS/PL communication and deployment.

| Module / asset | Responsibility |
|---|---|
| `main_fsm.sv` | Controls reset, input loading, layer execution, post-processing, classification and error handling |
| `layer_scheduler.sv` | Issues per-layer configuration in model execution order |
| `axi_lite_registers.sv` | Exposes start, status and configuration registers |
| `output_interface.sv` | Makes prediction, scores and status available to the PS |
| `wafer_cnn_top.sv` | Instantiates and connects the accelerator subsystems |
| Vivado block design | Integrates Zynq PS, AXI DMA, interconnect, clocks, resets and accelerator |
| Top-level testbench | Verifies the complete inference control flow |

**Handover:** Common interface specification, top-level RTL, integration testbench, Vivado project, synthesis/timing/power reports and PYNQ deployment.

## 10. Common Interface Contract

All modules must use a common synchronous clock/reset convention and documented handshaking. The following are initial shared signal conventions; final module-specific ports must be agreed in the interface specification.

| Signal | Width | Meaning |
|---|---:|---|
| `clk` | 1 | Common PL clock |
| `rst_n` | 1 | Active-low reset |
| `start` | 1 | Starts an operation |
| `busy` | 1 | Indicates processing |
| `done` | 1 | Indicates completion |
| `error` | 1 | Error/status indication |
| `data_valid` | 1 | Associated data is valid |
| `data_ready` | 1 | Downstream can accept data |
| `data_in` | 8 | Signed quantized operand/data where applicable |
| `data_out` | 8 | Signed quantized result where applicable |
| `accumulator_out` | 32 | Initial INT32 accumulation interface |

Before coding, the team must explicitly agree on:

- Whether reset is synchronous or asynchronous.
- Whether `data_valid` is pulsed or held until accepted.
- Ready/valid behaviour and backpressure.
- Signedness of every arithmetic signal.
- Product, accumulator, bias and requantization intermediate widths.
- Tensor layout (for example, channel-first or channel-last) and traversal order.
- Memory address units (byte or word), BRAM latency and read/write semantics.
- Kernel size, stride, padding and channel multiplier for each layer.
- Rounding, saturation and zero-point handling.

Do not change shared port names, widths or handshake behaviour without informing dependent module owners and updating the interface document.

## 11. Global Controller Flow

The recommended global FSM states are:

| State | Purpose |
|---|---|
| `IDLE` | Waits for host start command and clears status |
| `LOAD_INPUT` | Receives the image tensor and confirms transfer completion |
| `LOAD_CONFIG` | Loads/selects layer configuration and weight/bias metadata |
| `SETUP_LAYER` | Configures source/destination buffers, dimensions and operation mode |
| `EXECUTE_LAYER` | Runs the configured convolution operations |
| `POST_PROCESS` | Applies bias, requantization, activation and pooling as configured |
| `STORE_OUTPUT` | Writes the completed feature map and switches buffers safely |
| `CLASSIFY` | Executes final feature reduction and classifier |
| `DONE` | Publishes scores/prediction and asserts completion |
| `ERROR` | Reports transfer, configuration, timeout or internal errors |

The layer scheduler must follow the exact execution order of the trained model.

## 12. Development and Integration Roadmap

### Phase 1 — Architecture and interface freeze

- Inspect the trained model definition and checkpoint/export metadata.
- Confirm operators, tensor shapes, channels, kernels, strides and padding.
- Confirm quantization parameters and label mapping.
- Agree on top-level ports, memory protocol, tensor layout, widths and reset/clock rules.
- Publish the common interface specification.

**Exit condition:** All members approve the interface document.

### Phase 2 — Parallel RTL development

- Members 1, 2 and 3 implement their modules against the approved interfaces.
- Member 4 prepares the top-level skeleton and integration framework.
- Each module gets a self-checking testbench and test vectors.

**Exit condition:** Each unit test passes.

### Phase 3 — Subsystem verification

- Verify input/memory behaviour.
- Verify compute arithmetic and window sequencing.
- Verify post-processing and classification against software golden vectors.

**Exit condition:** Test logs and expected outputs are supplied.

### Phase 4 — First subsystem integration

- Connect memory to compute.
- Connect compute to post-processing.
- Verify handshakes, buffering and data ordering.

**Exit condition:** Subsystem-level simulation passes.

### Phase 5 — Full integration

- Connect controller, PS/PL interface, DMA and output path.
- Run complete top-level simulation.

**Exit condition:** Top-level simulation passes.

### Phase 6 — FPGA implementation

- Run synthesis, placement and routing.
- Review timing, resource utilization and power estimates.
- Resolve critical errors and timing violations.

**Exit condition:** Implementation reports are reviewed.

### Phase 7 — Board validation

- Deploy the bitstream on PYNQ-Z2.
- Run test inputs against the PyTorch reference.
- Record correctness and performance comparisons.

**Exit condition:** Accuracy and performance comparison is documented.

## 13. Verification and Performance Evaluation

| Metric | Measurement method |
|---|---|
| Functional correctness | Compare RTL outputs with the quantized software golden reference |
| Classification agreement | Run the same inputs through software and FPGA and compare predictions |
| Latency | Measure accelerator cycles and end-to-end host-to-result time |
| Throughput | Measure completed inferences per second under stated conditions |
| LUT / FF / DSP / BRAM | Vivado synthesis and implementation reports |
| Timing | Post-implementation timing summary, achieved clock and worst slack |
| Power | Vivado estimate; board measurement if available |
| Reliability | Reset, repeated inference, invalid configuration and transfer-error tests |

Report whether latency includes DMA and host overhead. Report batch size, clock and transfer assumptions for throughput. Separate estimated PL power from whole-board power where possible. Do not present design targets as achieved measurements.

## 14. Optimization Strategy

The first implementation should establish a correct dense inference baseline.

Potential optimizations include:

1. **Depthwise-separable convolution:** Use depthwise and pointwise operations where present in the trained model.
2. **Parallel MAC execution:** Evaluate the initial four-lane design and compare alternative lane counts through synthesis and measurement.
3. **BRAM local storage:** Reuse on-chip data to reduce unnecessary external-memory traffic.
4. **Line buffering:** Reuse image rows during spatial-window generation.
5. **Ping-pong buffering:** Separate source and destination feature-map storage.
6. **Zero skipping (future work):** Evaluate skipping operations involving zero values only after the dense baseline works and sparsity is measured. Include control overhead when judging the benefit.

## 15. Repository Structure

The repository is organized by subsystem; see [Repository Structure](#repository-structure) at the top for the full tree. Each RTL subsystem under `hw/` follows the same layout:

```text
hw/<subsystem>/
├── rtl/            Synthesizable SystemVerilog
├── tb/             Self-checking testbenches
├── docs/           Interface, verification and handover documents
├── simulation/     Committed simulation logs (and waveforms where produced)
└── run_tests.sh    Runs every testbench with Icarus Verilog; non-zero exit on failure
```

Still to be added: the top-level integration RTL (`hw/integration/`), the PyTorch training code and checkpoints (`model/`), and PYNQ host software beyond `platform/fpga_bridge/`.

## 16. Required Handover Package

Each member must provide:

- Synthesizable SystemVerilog RTL source.
- Self-checking testbench and test vectors.
- Pass/fail summary and waveform or simulation logs.
- Interface document covering ports, widths, signedness, timing, reset and dependencies.
- Golden reference and reference script/version.
- Synthesis/resource estimate where practical.
- Known issues, assumptions and unimplemented features.

## 17. Final Project Deliverables

- Approved architecture and interface specification.
- Verified RTL for all subsystems.
- Unit, subsystem and top-level testbenches.
- Integrated Vivado project and block design.
- Quantized model weights, biases and per-layer configuration files.
- FPGA bitstream and PYNQ deployment/application files.
- Software-versus-FPGA correctness comparison.
- Performance report covering latency, throughput, power estimate, timing and FPGA resources.
- Final demonstration using wafer-map test inputs.

## 18. Future Improvements

After the initial accelerator is functional and verified, future work may include:

- Zero-skipping or sparse execution.
- Configurable MAC lane count.
- Improved memory scheduling and reuse.
- Further compute parallelization.
- Support for additional CNN architectures through layer configuration.
- Further optimization based on measured power, latency and resource utilization.

These are possible extensions, not features claimed to be implemented in the initial baseline.

## 19. Conclusion

This project develops an FPGA-based CNN inference accelerator for semiconductor wafer defect detection using the PYNQ-Z2 platform.

The ARM Processing System manages host communication and configuration, while the Programmable Logic performs the configured CNN inference operations using local memory, a reusable compute engine, post-processing and classification modules.

A four-member modular development approach allows the input/memory, compute, post-processing and integration subsystems to be developed and verified in parallel against a common interface contract.

The final accelerator will be validated against the trained PyTorch reference model and evaluated using functional correctness, classification agreement, latency, throughput, FPGA resource utilization, timing and power.

**The ultimate objective is to build a functional, verified and resource-efficient FPGA-based CNN accelerator for wafer defect detection.**

---

## Architecture freeze checklist

Verified against [`model/exports/wafer_dsc_fpga_hw_v1/model_config.json`](model/exports/wafer_dsc_fpga_hw_v1/model_config.json), [`memory_map.json`](model/exports/wafer_dsc_fpga_hw_v1/memory_map.json), and [`classes.txt`](model/exports/wafer_dsc_fpga_hw_v1/classes.txt):

- [x] **Input dimensions, channels, data type and preprocessing:** `[1, 48, 48]`, observed values `[0, 1, 2]`, `normalization: none`, quantized `signed_int8` (`scale = 0.0157480315`, `zero_point = 0`).
- [x] **Exact layer sequence and operator types:** `DW1 -> PW1 -> ReLU -> MaxPool -> DW2 -> PW2 -> ReLU -> MaxPool -> DW3 -> PW3 -> ReLU -> MaxPool -> Flatten -> FC1 -> ReLU -> FC2 -> Argmax` (`299,379` total parameters).
- [x] **Input/output shape and channel count for every layer:**
  `dw1` (`1x48x48 -> 1x48x48`), `pw1+pool` (`1x48x48 -> 16x48x48 -> 16x24x24`), `dw2` (`16x24x24 -> 16x24x24`), `pw2+pool` (`16x24x24 -> 32x24x24 -> 32x12x12`), `dw3` (`32x12x12 -> 32x12x12`), `pw3+pool` (`32x12x12 -> 64x12x12 -> 64x6x6`), `Flatten` (`2304`), `fc1` (`2304 -> 128`), `fc2` (`128 -> 9`).
- [x] **Kernel size, stride, padding and channel multiplier:** `dw1..3` = `3x3`, `padding=1`, `stride=1`, `groups=in_channels` (multiplier `1`); `pw1..3` = `1x1`, `padding=0`, `stride=1`, `groups=1`.
- [x] **Activation and pooling type for each layer:** `ReLU` after `pw1`, `pw2`, `pw3`, `fc1`; `2x2` `MaxPool` (`pool_after=true`) after `pw1`, `pw2`, `pw3`.
- [x] **Weight and bias values and formats:** `signed_INT8_twos_complement` (`299,081` weight bytes in `weights_hw_tiled_int8.mem`, `298` bias bytes in `biases_int8.mem`).
- [x] **Input/output scales, zero-points, requantization multipliers and shifts:** Symmetric (`zero_point=0`), unsigned 32-bit `Q30` multipliers (`requant_shift=30`, `16` words in `requant_q30.mem`: `MAC_M` then `BIAS_M` per layer).
- [x] **Rounding and saturation rules:** `round_even((acc * MAC_M + bias_q * BIAS_M) / 2^30)` in `signed_INT64`, `round_to_nearest_even`, saturated to `signed_INT8` (zero-skipping on `dw1..pw3` when `signed_INT8_activation == 0`; `fc2` outputs common-scale Q30 scores for `argmax`).
- [x] **Class count and class-index-to-label mapping:** `9` classes — `0: none`, `1: Center`, `2: Edge-Loc`, `3: Edge-Ring`, `4: Loc`, `5: Scratch`, `6: Random`, `7: Donut`, `8: Near-full`.
- [x] **Required feature-map and weight memory capacity:** `299,081` B weights (`fc1` = `294,912` B), `298` B biases, `64` B Q30 multipliers; peak active feature-map tensor `pw1` = `36,864` B (`16x48x48`, pooled to `9,216` B).
- [x] **Accumulator range and selected MAC-lane count:** `signed_INT32` accumulator (max worst-case bound `37,161,216` on `fc1`), `signed_INT64` requant intermediate, **`4` MAC lanes** on `pw1`, `pw2`, `pw3`, and `fc1` (4-byte reads, lane 0 in `[7:0]`).
