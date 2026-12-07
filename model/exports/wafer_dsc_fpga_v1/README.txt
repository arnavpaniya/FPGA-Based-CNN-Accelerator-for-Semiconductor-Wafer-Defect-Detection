WAFER DSC CNN FPGA MODEL PACKAGE

Files:
- weights_int8.mem: signed INT8 weights, one byte per line.
- biases_int8.mem: signed INT8 quantized biases, one byte per line.
- requant_q30.mem: two 32-bit words per layer:
  MAC multiplier Q30, then bias multiplier Q30.
- model_config.json: layer configuration, offsets, scales and formats.
- classes.txt: class index to class name mapping.
- golden_vectors/: one test image per class and expected intermediate tensors.

IMPORTANT NUMERICAL CONTRACT:
- INT8 weights and activations.
- INT32 MAC accumulator.
- INT64 requantization intermediate.
- Q30 MAC multiplier and separate Q30 bias multiplier.
- Round-to-nearest-even, followed by signed INT8 saturation.
- FC2 produces common-scale Q30 scores for argmax.
- Zero-skipping applies only to zero activation multiplications.
- Bias must still be applied once per output.
- Feature-map and weight tiling must be handled by the FPGA memory design.

This is a software-generated model package. Validate the memory layout,
requantizer width and handshake against the team RTL before bitstream generation.
No FPGA timing, power or resource measurements are claimed.
