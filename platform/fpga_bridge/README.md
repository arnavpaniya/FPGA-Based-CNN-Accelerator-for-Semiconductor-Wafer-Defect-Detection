# PYNQ-Z2 FPGA Bridge

This service runs **directly on the PYNQ-Z2 ARM Cortex-A9 (PYNQ Linux)** and isolates all AXI/DMA hardware calls from the web backend.

## Architecture
`Website -> Backend API (FastAPI) -> PYNQ-Z2 Bridge (this service) -> AXI DMA -> Custom CNN RTL`

## Before Running on Hardware
1. Copy the overlay from `vivado/overlay/` (`wafer_cnn.bit` + `wafer_cnn.hwh`) to the PYNQ-Z2 board (e.g. `/home/xilinx/wafer_cnn/wafer_cnn.bit`).
2. Verify IP names (`axi_dma_0`, `wafer_cnn_top_0`), AXI-Lite control offsets, input dtype (`uint8` vs `int8`), and 9-class output layout in `pynq_driver.py` against your Vivado block design.
3. Start the bridge on the board:
   ```bash
   pip install fastapi uvicorn numpy
   PYNQ_BITSTREAM_PATH=/home/xilinx/wafer_cnn/wafer_cnn.bit python3 bridge_server.py
   ```
4. Point the backend's `WAFER_FPGA_BRIDGE_URL` to the board's IP (default `http://192.168.2.99:9000`).
