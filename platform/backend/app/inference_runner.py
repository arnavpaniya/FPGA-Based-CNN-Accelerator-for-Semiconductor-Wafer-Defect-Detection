import base64
import io
import time
from dataclasses import dataclass
from typing import Callable, Dict, List, Optional, Protocol, Tuple
import httpx
import numpy as np
from PIL import Image

from .config import WAFER_CLASSES, settings

TARGET_SIZE = (48, 48)


@dataclass
class InferenceResult:
    image_id: int
    predicted_class: Optional[str]
    confidence: Optional[float]
    latency_ms: float
    status: str  # "success" | "failed" | "unclassified"
    inference_mode: str  # "fpga_pynq_z2" | "software_mock"
    error: Optional[str] = None


class AcceleratorAdapter(Protocol):
    """Seam between the backend batch runner and any execution backend (Mock CPU, PYNQ-Z2, future multi-board)."""

    mode_name: str

    def check_health(self) -> dict: ...
    def infer_batch(self, items: List[Tuple[int, np.ndarray]]) -> List[InferenceResult]: ...


class PynqBridgeAdapter:
    mode_name = "fpga_pynq_z2"

    def __init__(self, base_url: Optional[str] = None, timeout_s: Optional[float] = None) -> None:
        raw_url = base_url if base_url is not None else settings.fpga_bridge_url
        self.base_url = raw_url.strip().rstrip("/")
        self.timeout_s = timeout_s or settings.fpga_request_timeout_s

    def check_health(self) -> dict:
        if not self.base_url:
            return {
                "connected": False,
                "board": "PYNQ-Z2 (XC7Z020)",
                "clock_mhz": 25,
                "bitstream_loaded": False,
                "bridge_url": "software-only (no board configured)",
            }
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

    def infer_batch(self, items: List[Tuple[int, np.ndarray]]) -> List[InferenceResult]:
        if not self.base_url:
            raise ConnectionError("No PYNQ-Z2 bridge URL configured (running in software-only mode)")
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
                    inference_mode=self.mode_name,
                    error=entry.get("error"),
                )
            )
        return results


class SoftwareMockAdapter:
    """Explicitly tagged CPU heuristic test adapter (Phase 2) — never presented as FPGA hardware."""

    mode_name = "software_mock"

    def check_health(self) -> dict:
        return {"connected": True, "board": "CPU Software Mock", "clock_mhz": 0, "bitstream_loaded": False}

    def infer_batch(self, items: List[Tuple[int, np.ndarray]]) -> List[InferenceResult]:
        results: List[InferenceResult] = []
        for image_id, arr in items:
            t0 = time.perf_counter()
            pred_class, confidence = self._heuristic_wafer_classify(arr)
            elapsed_ms = max(0.35, (time.perf_counter() - t0) * 1000.0 + 0.4)
            results.append(
                InferenceResult(
                    image_id=image_id,
                    predicted_class=pred_class,
                    confidence=round(confidence, 4),
                    latency_ms=round(elapsed_ms, 3),
                    status="success",
                    inference_mode=self.mode_name,
                )
            )
        return results

    @staticmethod
    def _heuristic_wafer_classify(arr: np.ndarray) -> Tuple[str, float]:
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


class InferenceRunner:
    """Deep module owning 48x48 preprocessing, adapter selection, hardware gating, and retry/backoff."""

    def __init__(self, adapters: Optional[Dict[str, AcceleratorAdapter]] = None) -> None:
        self._adapters: Dict[str, AcceleratorAdapter] = adapters or {
            "software_mock": SoftwareMockAdapter(),
            "fpga_pynq_z2": PynqBridgeAdapter(),
        }

    def get_adapter(self, mode: str) -> AcceleratorAdapter:
        if mode not in self._adapters:
            raise ValueError(f"Unsupported inference_mode: {mode}")
        return self._adapters[mode]

    def check_fpga_health(self) -> dict:
        return self._adapters["fpga_pynq_z2"].check_health()

    def ensure_ready(self, mode: str) -> None:
        if mode == "fpga_pynq_z2":
            health = self.check_fpga_health()
            if not health.get("connected"):
                raise ConnectionError(
                    f"PYNQ-Z2 FPGA bridge is offline at {health.get('bridge_url')}. "
                    "Start the board bridge or select Software Mock Test."
                )

    @staticmethod
    def preprocess_48x48(raw_bytes: bytes, ext: str) -> np.ndarray:
        if ext == "npy":
            arr = np.load(io.BytesIO(raw_bytes), allow_pickle=False)
            if arr.ndim == 3:
                arr = arr[:, :, 0]
            if arr.shape != TARGET_SIZE:
                img = Image.fromarray(arr.astype(np.uint8)).resize(TARGET_SIZE, Image.Resampling.BILINEAR)
                return np.asarray(img, dtype=np.uint8)
            return arr.astype(np.uint8)

        with Image.open(io.BytesIO(raw_bytes)) as img:
            gray = img.convert("L").resize(TARGET_SIZE, Image.Resampling.BILINEAR)
            return np.asarray(gray, dtype=np.uint8)

    def run_batch(
        self,
        batch_specs: List[Tuple[int, str, str]],  # (image_id, object_key, format)
        mode: str,
        read_bytes_fn: Callable[[str], bytes],
        max_retries: int = 3,
    ) -> Tuple[Dict[int, InferenceResult], Dict[int, str]]:
        adapter = self.get_adapter(mode)
        prepared: List[Tuple[int, np.ndarray]] = []
        errors: Dict[int, str] = {}

        for image_id, object_key, fmt in batch_specs:
            try:
                raw = read_bytes_fn(object_key)
                arr = self.preprocess_48x48(raw, fmt)
                prepared.append((image_id, arr))
            except Exception as exc:
                errors[image_id] = f"Preprocess error: {exc}"

        results_map: Dict[int, InferenceResult] = {}
        if prepared:
            last_err: Optional[Exception] = None
            for attempt in range(max_retries):
                try:
                    for res in adapter.infer_batch(prepared):
                        results_map[res.image_id] = res
                    last_err = None
                    break
                except Exception as exc:
                    last_err = exc
                    time.sleep(0.5 * (attempt + 1))

            if last_err is not None:
                for image_id, _ in prepared:
                    errors[image_id] = f"FPGA/Bridge communication failed: {last_err}"

        return results_map, errors


inference_runner = InferenceRunner()
