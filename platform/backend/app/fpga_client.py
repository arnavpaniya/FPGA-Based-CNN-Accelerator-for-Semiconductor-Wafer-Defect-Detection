import base64
import time
from dataclasses import dataclass
from typing import List, Optional
import httpx
import numpy as np

from .config import WAFER_CLASSES, settings


@dataclass
class InferenceResult:
    image_id: int
    predicted_class: Optional[str]
    confidence: Optional[float]
    latency_ms: float
    status: str  # "success" | "failed" | "unclassified"
    inference_mode: str  # "fpga_pynq_z2" | "software_mock"
    error: Optional[str] = None


class FPGABridgeClient:
    """HTTP client communicating with the separate Python bridge running on the PYNQ-Z2 board."""

    def __init__(self, base_url: Optional[str] = None, timeout_s: Optional[float] = None) -> None:
        self.base_url = (base_url or settings.fpga_bridge_url).rstrip("/")
        self.timeout_s = timeout_s or settings.fpga_request_timeout_s

    def check_health(self) -> dict:
        try:
            with httpx.Client(timeout=2.5) as client:
                resp = client.get(f"{self.base_url}/health")
                resp.raise_for_status()
                data = resp.json()
                return {
                    "connected": True,
                    "board": data.get("board", "PYNQ-Z2 (XC7Z020)"),
                    "clock_mhz": data.get("clock_mhz", 25),
                    "bitstream_loaded": data.get("bitstream_loaded", False),
                    "bridge_url": self.base_url,
                    "details": data,
                }
        except Exception as exc:
            return {
                "connected": False,
                "board": "PYNQ-Z2 (XC7Z020)",
                "clock_mhz": 25,
                "bitstream_loaded": False,
                "bridge_url": self.base_url,
                "error": str(exc),
            }

    def infer_batch(self, items: List[tuple[int, np.ndarray]]) -> List[InferenceResult]:
        payload = {
            "images": [
                {
                    "image_id": image_id,
                    "shape": [48, 48],
                    "dtype": "uint8",
                    "data_b64": base64.b64encode(arr.tobytes()).decode("ascii"),
                }
                for image_id, arr in items
            ]
        }
        with httpx.Client(timeout=self.timeout_s) as client:
            resp = client.post(f"{self.base_url}/infer_batch", json=payload)
            resp.raise_for_status()
            body = resp.json()

        results: List[InferenceResult] = []
        for entry in body.get("results", []):
            pred_idx = entry.get("class_index")
            pred_name = entry.get("predicted_class")
            if pred_name is None and isinstance(pred_idx, int) and 0 <= pred_idx < len(WAFER_CLASSES):
                pred_name = WAFER_CLASSES[pred_idx]
            results.append(
                InferenceResult(
                    image_id=entry["image_id"],
                    predicted_class=pred_name,
                    confidence=entry.get("confidence"),
                    latency_ms=float(entry.get("latency_ms", 0.0)),
                    status=entry.get("status", "success" if pred_name else "unclassified"),
                    inference_mode="fpga_pynq_z2",
                    error=entry.get("error"),
                )
            )
        return results


class SoftwareMockClient:
    """
    Phase-2 software test runner.
    Clearly tagged as 'software_mock' so the dashboard never presents mock runs as real FPGA results.
    """

    def infer_batch(self, items: List[tuple[int, np.ndarray]]) -> List[InferenceResult]:
        results: List[InferenceResult] = []
        for image_id, arr in items:
            t0 = time.perf_counter()
            pred_class, confidence = self._heuristic_wafer_classify(arr)
            # Small realistic processing overhead
            elapsed_ms = max(0.35, (time.perf_counter() - t0) * 1000.0 + 0.4)
            results.append(
                InferenceResult(
                    image_id=image_id,
                    predicted_class=pred_class,
                    confidence=round(confidence, 4),
                    latency_ms=round(elapsed_ms, 3),
                    status="success",
                    inference_mode="software_mock",
                )
            )
        return results

    @staticmethod
    def _heuristic_wafer_classify(arr: np.ndarray) -> tuple[str, float]:
        norm = arr.astype(np.float32) / 255.0
        mean_val = float(norm.mean())
        yy, xx = np.ogrid[:48, :48]
        dist = np.sqrt((yy - 23.5) ** 2 + (xx - 23.5) ** 2)
        center_mean = float(norm[dist < 8.0].mean())
        ring_mean = float(norm[(dist >= 10.0) & (dist < 17.0)].mean())
        edge_mean = float(norm[dist >= 18.0].mean())

        if mean_val > 0.72:
            return "Near-full", 0.91
        if mean_val < 0.08:
            return "None", 0.95
        if center_mean > mean_val + 0.22:
            return "Center", 0.87
        if edge_mean > mean_val + 0.20:
            return "Edge-Ring", 0.85
        if ring_mean > center_mean + 0.16 and ring_mean > edge_mean + 0.08:
            return "Donut", 0.83

        idx = int((norm.sum() * 13.0) % len(WAFER_CLASSES))
        return WAFER_CLASSES[idx], 0.74
