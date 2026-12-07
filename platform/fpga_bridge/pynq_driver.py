"""
PYNQ-Z2 Hardware Driver Wrapper for the Custom Wafer CNN Accelerator.

Hardware facts verified from vivado/overlay/wafer_cnn.hwh & vivado/cnn_axi_bd_wrapper.v:
- PL Clock: 25 MHz
- DMA IP: `axi_dma_0` (MM2S sendchannel -> 8-bit `s_axis_tdata` on `cnn_axi_wrapper_0`)
- Accelerator Control/Result IP: `cnn_axi_wrapper_0` (AXI-Lite slave at 0x40000000)
- Note: There is no S2MM (PL -> PS) DMA channel; classification output is read via AXI-Lite.
"""

import time
from typing import Dict, Optional, Tuple
import numpy as np

WAFER_CLASSES = [
    "None",
    "Center",
    "Edge-Loc",
    "Edge-Ring",
    "Loc",
    "Scratch",
    "Random",
    "Donut",
    "Near-full",
]

# TODO: Verify exact AXI-Lite register offsets against cnn_axi_wrapper.sv before running on hardware
REG_CTRL = 0x00        # Bit 0: start / soft-reset
REG_STATUS = 0x04      # Bit 0: busy, Bit 1: done
REG_PRED_CLASS = 0x08  # Predicted class index (0..8)
REG_SCORES_BASE = 0x10 # Optional 9x int32 class logits (0x10 .. 0x30)


class PynqWaferAccelerator:
    def __init__(self, bitstream_path: str) -> None:
        self.bitstream_path = bitstream_path
        self.overlay = None
        self.dma = None
        self.ctrl_ip = None
        self._in_buf = None
        self.bitstream_loaded = False

    def load(self) -> None:
        """Load the Vivado bitstream onto the XC7Z020 PL fabric and pre-allocate reusable DMA buffer."""
        from pynq import Overlay, allocate  # Imported here so non-PYNQ machines can still inspect syntax

        self.overlay = Overlay(self.bitstream_path)
        self.dma = getattr(self.overlay, "axi_dma_0", None)
        self.ctrl_ip = getattr(self.overlay, "cnn_axi_wrapper_0", None)
        if self.dma is None or self.ctrl_ip is None:
            raise RuntimeError(
                "Expected IPs 'axi_dma_0' and 'cnn_axi_wrapper_0' not found in overlay"
            )
        self._in_buf = allocate(shape=(48 * 48,), dtype=np.uint8)
        self.bitstream_loaded = True

    def close(self) -> None:
        if self._in_buf is not None:
            self._in_buf.freebuffer()
            self._in_buf = None

    def infer_one(self, image_48x48: np.ndarray, timeout_s: float = 5.0) -> Tuple[int, Optional[float], float]:
        """
        Stream one 48x48 grayscale wafer image via `axi_dma_0.sendchannel` and read
        the 9-class result from `cnn_axi_wrapper_0` AXI-Lite registers.
        """
        if not self.bitstream_loaded or self.dma is None or self.ctrl_ip is None or self._in_buf is None:
            raise RuntimeError("Bitstream/DMA not initialized on PYNQ-Z2")

        if image_48x48.shape != (48, 48):
            raise ValueError(f"Expected 48x48 input, got {image_48x48.shape}")

        # 8-bit AXIS input (`s_axis_tdata[7:0]`) using pre-allocated CMA buffer
        np.copyto(self._in_buf, image_48x48.reshape(-1))

        t0 = time.perf_counter()
        self.ctrl_ip.write(REG_CTRL, 0x01)
        self.dma.sendchannel.transfer(self._in_buf)
        self.dma.sendchannel.wait()

        # Poll AXI-Lite done bit
        deadline = time.perf_counter() + timeout_s
        while (self.ctrl_ip.read(REG_STATUS) & 0x02) == 0:
            if time.perf_counter() > deadline:
                raise TimeoutError("Timed out waiting for cnn_axi_wrapper_0 done status")
            time.sleep(0.0005)

        latency_ms = (time.perf_counter() - t0) * 1000.0
        class_idx = int(self.ctrl_ip.read(REG_PRED_CLASS)) & 0xF
        if class_idx >= len(WAFER_CLASSES):
            class_idx = 0

        return class_idx, None, round(latency_ms, 3)

    def health_info(self) -> Dict:
        return {
            "board": "PYNQ-Z2 (XC7Z020-1CLG400C)",
            "clock_mhz": 25,
            "bitstream_loaded": self.bitstream_loaded,
            "bitstream_path": self.bitstream_path,
        }
