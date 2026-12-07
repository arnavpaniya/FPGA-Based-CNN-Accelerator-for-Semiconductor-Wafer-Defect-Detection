"""
PYNQ-Z2 Hardware Driver Wrapper for the Custom Wafer CNN Accelerator.

IMPORTANT:
Verify the AXI register map, DMA IP names, buffer layout, start/done handshake,
and 9-class output format against the final Vivado 2025.2 (.bit + .hwh) hardware
design before deploying to the PYNQ-Z2 board.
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


class PynqWaferAccelerator:
    def __init__(self, bitstream_path: str) -> None:
        self.bitstream_path = bitstream_path
        self.overlay = None
        self.dma = None
        self.ctrl_ip = None
        self.bitstream_loaded = False

    def load(self) -> None:
        """Load the Vivado bitstream onto the XC7Z020 PL fabric."""
        from pynq import Overlay  # Imported here so non-PYNQ machines can still inspect syntax

        self.overlay = Overlay(self.bitstream_path)
        # TODO: Replace IP instance names with the exact names from your Vivado block design (.hwh)
        self.dma = getattr(self.overlay, "axi_dma_0", None)
        self.ctrl_ip = getattr(self.overlay, "wafer_cnn_top_0", None)
        self.bitstream_loaded = True

    def infer_one(self, image_48x48: np.ndarray) -> Tuple[int, Optional[float], float]:
        """
        Run single-image inference through AXI DMA + CNN IP.
        Returns: (class_index, confidence_or_none, hardware_latency_ms)
        """
        if not self.bitstream_loaded or self.dma is None:
            raise RuntimeError("Bitstream/DMA not initialized on PYNQ-Z2")

        from pynq import allocate

        if image_48x48.shape != (48, 48):
            raise ValueError(f"Expected 48x48 input, got {image_48x48.shape}")

        # TODO: Verify whether the RTL input formatter expects uint8 [0..255] or signed int8 [-128..127]
        in_buf = allocate(shape=(48 * 48,), dtype=np.uint8)
        out_buf = allocate(shape=(9,), dtype=np.int32)
        np.copyto(in_buf, image_48x48.reshape(-1))

        t0 = time.perf_counter()
        # TODO: Verify AXI-Lite control register offsets (e.g. 0x00 ap_start) against Vivado address map
        if self.ctrl_ip is not None:
            self.ctrl_ip.write(0x00, 0x01)

        self.dma.recvchannel.transfer(out_buf)
        self.dma.sendchannel.transfer(in_buf)
        self.dma.sendchannel.wait()
        self.dma.recvchannel.wait()
        latency_ms = (time.perf_counter() - t0) * 1000.0

        scores = np.array(out_buf, copy=True)
        in_buf.freebuffer()
        out_buf.freebuffer()

        class_idx = int(np.argmax(scores))
        # Optional softmax confidence if raw logits are returned
        exp_scores = np.exp(scores.astype(np.float64) - np.max(scores))
        probs = exp_scores / np.sum(exp_scores)
        confidence = float(probs[class_idx])
        return class_idx, round(confidence, 4), round(latency_ms, 3)

    def health_info(self) -> Dict:
        return {
            "board": "PYNQ-Z2 (XC7Z020-1CLG400C)",
            "clock_mhz": 25,
            "bitstream_loaded": self.bitstream_loaded,
            "bitstream_path": self.bitstream_path,
        }
