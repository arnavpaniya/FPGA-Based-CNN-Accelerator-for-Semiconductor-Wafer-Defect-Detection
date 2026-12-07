# Member 2 Integration Contract Review

Date: 2026-12-04

Status: verified module contracts plus explicitly marked integration proposals. No
Member 3 or Member 4 approval is implied by this report.

## Available integration components

- Member 2 RTL is present in `hw/compute/rtl/` (previously split across `rtl/` and `rtl/member2/`).
- The Member 1 published interface specification is present in two duplicate
  repository trees. The available `line_buffer`, `weight_buffer`, and
  `feature_map_buffer` RTL were compiled as read-only dependencies in new tests.
  Their source contents were not inspected or modified.
- No Member 3 RTL or port-level interface document is present. The project README
  describes the post-processing responsibilities but does not specify their ports.
- No Member 4 scheduler, main FSM, top-level RTL, or port-level scheduler contract
  is present. The tests therefore use a testbench-only scheduler model.
- The architecture README also lists `window_controller`, `depthwise_controller`,
  `pointwise_controller`, and `compute_scheduler` under Member 2, while the current
  assigned scope is the six compute datapath modules and this integration task
  refers to Member 4's scheduler. Those controller files are absent; the team
  should freeze ownership of this glue before implementation.
- No Vivado project, constraints, or exact target-part configuration is present.

## Confirmed signal and arithmetic conventions

1. `clk` is shared and state updates on its rising edge.
2. Member 1's published interface specification and Member 2 RTL use synchronous,
   active-low `rst_n`. The project README still lists sync versus async reset as an
   open team decision. Member 4 should ratify synchronous reset before top-level
   integration; it matches the existing modules.
3. Compute `clear` is active-high and synchronous. It aborts active wrapper work
   and clears valid state. Member 1's memories have no compute-clear port; the
   scheduler must stop requests and discard any response arriving during clear.
   Memory contents are not reset.
4. A ready/valid transfer occurs on a rising edge with both signals high. A source
   holds data and valid until acceptance. MAC primitives have `enable` rather than
   ready; an asserted enable accepts one contribution on that edge.
5. Feature-map and weight reads are registered with one-cycle response latency.
   The buffers expose no read-ready signal. The scheduler must issue reads only
   when it can track and preserve their responses.

## Spatial window path

- Member 1 packs line-buffer tap `k` into `row_out[k*8 +: 8]`: tap 0 is the current
  row, tap 1 is one row above, and tap 2 is two rows above. Member 2's window
  generator maps these to bottom, middle, and top rows and emits row-major bytes
  from top-left through bottom-right in `window_out[7:0]` through `[71:64]`.
- Connect line-buffer `row_valid`/`row_ready` directly to the window generator.
  The window generator's `row_ready` backpressures the line buffer. Connect
  `window_valid` to depthwise `start_valid` and depthwise `start_ready` to
  `window_ready`; keep the nine-weight vector stable through acceptance.
- There is no padding. The line buffer suppresses rows before row 2, and the
  window generator suppresses columns 0 and 1. For width and height at least 3,
  output dimensions are `(H-2) × (W-2)`.
- The new test connected actual Member 1 `line_buffer` RTL to actual Member 2
  `window_generator` and `depthwise_mac`. Two 5×4 frames produced 12 checked
  windows/results with input and tap backpressure.

## Depthwise weights and wrapper completion

- The test validates a conditional contiguous-tap packing strategy: with a
  scheduler-provided `kernel_base`, request `kernel_base`, `kernel_base+4`, and
  `kernel_base+8`. Pack lanes 0–3 of the first read as taps 0–3, the next read as
  taps 4–7, and lane 0 of the last read as tap 8. Ignore last-read lanes 1–3.
- Compute `kernel_base+8` in a widened integer before narrowing the address. Require
  `kernel_base+8 < DEPTH` and `kernel_base+8 < 2**ADDR_WIDTH`. Do not rely on address
  wrap or on out-of-range zero values to make an invalid kernel safe.
- Three reads were sufficient in simulation against the actual Member 1 weight
  buffer. A final read at address 255 in a depth-256 instance returned tap 8 in
  lane 0 and zeros for the three out-of-range lanes. A base whose ninth tap would
  cross the depth was rejected before issuing reads.
- This packing test does not define how a model's channel/kernel tensor maps to
  `kernel_base`. That address formula remains an unresolved system contract.
- `depthwise_mac` accepts a window/weight vector when `start_valid && start_ready`,
  issues nine products, and pulses `done` after the final registered MAC result is
  captured. Existing tests measured 10 rising edges from acceptance to completion.
  `result` is retained, and there is no output-ready input. Member 4 must sample
  `result` when `done` is high and must wait for `start_ready` before another start.

## Pointwise memory and result path

- `pointwise_mac` latches channel count and lane mask at accepted start. For each
  channel, the scheduler presents the feature activation and packed lane weights
  together and holds them until `activation_valid && activation_ready`.
- The integration harness uses a one-entry elastic response register. It issues
  feature-map and weight reads together, checks that both `rd_valid` signals align,
  captures the pair, and holds it while the compute unit is not ready. It refills
  on the same edge that the prior pair is consumed. Clear and reset flush the
  pending request and held pair. The test observed 12 requests/responses, 10
  accepted contributions, a four-request back-to-back burst, and one clear plus
  one reset abort.
- Proposed pointwise weight layout, pending approval: within an output tile,
  store four output-lane weights for each input channel. For lane `k`, address
  `weight_base(tile) + input_channel*4 + k`; issue the four-lane read at
  `weight_base(tile) + input_channel*4`. Lane 0 is the least-significant byte.
  A final partial tile uses a lane mask; masked outputs remain zero. The feature
  address for a spatial location depends on the approved CHW/HWC feature layout
  and must be generated from the agreed dimensions and coordinates.
- The harness tested two five-channel output tiles against independent signed
  reference sums, including an active four-lane tile and a two-lane partial tile.
  The tensor order above is a proposal exercised by the test, not an established
  project layout. Bias offsets and weight-memory bounds must be included in the
  approved scheduler map.
- Pointwise outputs are raw signed 32-bit sums. `done` and the active `lane_valid`
  bits are registered completion indications. There is no output-ready port;
  Member 4/3 glue must capture the lane results on completion. Member 3 must publish
  its actual input ports, bias width/scale, requantization rules, and acceptance
  timing before a direct downstream connection can be verified.

## Verification pointer and implementation limits

- Full test names, exact Icarus invocation pattern, results, warnings, and cleanup
  integrity status are recorded in `member2_verification_report.md`.
- Integration evidence uses actual Member 1 line-buffer/feature-map/weight-buffer
  modules with actual Member 2 datapaths. Pointwise scheduler logic remains a
  testbench model; no actual Member 3/4 or top-level RTL was available.
- Vivado, Yosys, and the checked Verilog lint tools were unavailable. No Vivado
  project, constraints, or exact part configuration is present; synthesis,
  utilization, DSP mapping, and timing are unverified.
- The project README describes a PYNQ-Z2 platform, while the current task names
  Artix-7. AMD identifies PYNQ-Z2 as `XC7Z020-1CLG400C` (a Zynq-7000 SoC); the
  team must resolve the board/device and exact part before implementation.
## Actions needed to freeze and integrate

1. Member 4: ratify synchronous active-low reset; approve the exact device/part;
   publish scheduler ports and specify how memory responses are buffered and
   cleared; implement layer, kernel-base, feature-address, and output-tile
   scheduling; capture one-cycle `done`/`lane_valid` results.
2. Team/model owner: approve the authoritative feature, depthwise-weight, and
   pointwise-weight tensor layouts, per-layer dimensions, biases, and memory
   bounds. Treat the layouts above only as candidates until approval.
3. Member 3: publish the post-processing port/handshake contract and numerical
   rules. Connect raw signed 32-bit sums through bias/requantization/activation
   only after that contract exists.
4. Once those RTL/contracts are available, replace the testbench scheduler model
   with the actual scheduler in an integration test and run the actual top-level
   simulation and Vivado synthesis/implementation for the selected part.
