"""
Pure-NumPy INT8/Q30 inference engine for the exported `Wafer_DSC_CNN` model package
(`model/exports/wafer_dsc_fpga_v1`).

Matches the exact fixed-point contract (INT8 activations/weights, INT32 MACs,
INT64 Q30 round-to-nearest-even requantization) verified against `golden_vectors/`.
"""

import json
from pathlib import Path
from typing import List, Optional, Tuple
import numpy as np

from .config import WAFER_CLASSES


def _default_model_dir() -> Path:
    # platform/backend/app/wafer_cnn.py -> repo root -> model/exports/wafer_dsc_fpga_v1
    return Path(__file__).resolve().parents[3] / "model" / "exports" / "wafer_dsc_fpga_v1"


def _read_int8_mem(path: Path) -> np.ndarray:
    vals = [int(line.strip(), 16) for line in path.read_text().splitlines() if line.strip()]
    return np.array(vals, dtype=np.uint8).view(np.int8)


def _read_u32_mem(path: Path) -> np.ndarray:
    vals = [int(line.strip(), 16) for line in path.read_text().splitlines() if line.strip()]
    return np.array(vals, dtype=np.int64)


def _round_even_shift30(x: np.ndarray) -> np.ndarray:
    half = np.int64(1 << 29)
    mask = np.int64((1 << 30) - 1)
    sign = np.where(x < 0, -1, 1)
    ax = np.abs(x)
    q = ax >> 30
    rem = ax & mask
    inc = (rem > half) | ((rem == half) & ((q & 1) == 1))
    return (q + inc.astype(np.int64)) * sign


def _requant_int8(acc: np.ndarray, bias: np.ndarray, mac_m: int, bias_m: int, relu: bool) -> np.ndarray:
    b_shape = (1, -1) + (1,) * (acc.ndim - 2)
    num = acc.astype(np.int64) * np.int64(mac_m) + bias.astype(np.int64).reshape(b_shape) * np.int64(bias_m)
    out = _round_even_shift30(num)
    if relu:
        out = np.maximum(out, 0)
    return np.clip(out, -128, 127).astype(np.int8)


def _dw_conv3x3(x: np.ndarray, w: np.ndarray) -> np.ndarray:
    n, c, h, w_dim = x.shape
    xp = np.pad(x.astype(np.int32), ((0, 0), (0, 0), (1, 1), (1, 1)), mode="constant")
    out = np.zeros((n, c, h, w_dim), dtype=np.int32)
    w32 = w[:, 0, :, :].astype(np.int32)
    for ky in range(3):
        for kx in range(3):
            out += xp[:, :, ky : ky + h, kx : kx + w_dim] * w32[:, ky : ky + 1, kx : kx + 1]
    return out


def _pw_conv1x1(x: np.ndarray, w: np.ndarray) -> np.ndarray:
    n, cin, h, w_dim = x.shape
    cout = w.shape[0]
    xm = x.reshape(n, cin, h * w_dim).astype(np.int32)
    wm = w.reshape(cout, cin).astype(np.int32)
    return np.einsum("oc,ncl->nol", wm, xm).reshape(n, cout, h, w_dim)


def _maxpool2x2(x: np.ndarray) -> np.ndarray:
    n, c, h, w_dim = x.shape
    return x.reshape(n, c, h // 2, 2, w_dim // 2, 2).max(axis=(3, 5))


class WaferDSCCNN:
    """Loaded INT8 `Wafer_DSC_CNN` model for batch CPU inference."""

    def __init__(self, model_dir: Optional[Path] = None) -> None:
        self.model_dir = model_dir or _default_model_dir()
        self.cfg = json.loads((self.model_dir / "model_config.json").read_text())
        self.weights = _read_int8_mem(self.model_dir / "weights_int8.mem")
        self.biases = _read_int8_mem(self.model_dir / "biases_int8.mem")
        self.requant = _read_u32_mem(self.model_dir / "requant_q30.mem")

    @staticmethod
    def quantize_input(arr: np.ndarray) -> np.ndarray:
        """Map 48x48 uint8 ({0,1,2} or [0,110,255] PNG) to quantized INT8 {0, 64, 127}."""
        q = np.zeros(arr.shape, dtype=np.int8)
        if arr.max() <= 2:
            q[arr == 1] = 64
            q[arr >= 2] = 127
        else:
            q[(arr >= 55) & (arr < 175)] = 64
            q[arr >= 175] = 127
        return q

    def forward_q30(self, x_int8: np.ndarray) -> np.ndarray:
        """Run exact INT8/Q30 forward pass on shape (N, 1, 48, 48) -> (N, 9) int64 Q30 logits."""
        x = x_int8
        for layer in self.cfg["layers"]:
            w_off, w_cnt = layer["weight_offset_bytes"], layer["weight_count"]
            b_off, b_cnt = layer["bias_offset_bytes"], layer["bias_count"]
            r_off = layer["requant_offset_words"]
            w = self.weights[w_off : w_off + w_cnt].reshape(layer["weight_shape"])
            b = self.biases[b_off : b_off + b_cnt]
            mac_m, bias_m = int(self.requant[r_off]), int(self.requant[r_off + 1])
            ltype = layer["type"]
            if ltype == "depthwise_conv2d":
                x = _requant_int8(_dw_conv3x3(x, w), b, mac_m, bias_m, relu=False)
            elif ltype == "pointwise_conv2d":
                x = _requant_int8(_pw_conv1x1(x, w), b, mac_m, bias_m, relu=True)
                if layer.get("pool_after"):
                    x = _maxpool2x2(x)
            elif ltype == "fully_connected":
                acc = x.reshape(x.shape[0], -1).astype(np.int32) @ w.astype(np.int32).T
                x = _requant_int8(acc, b, mac_m, bias_m, relu=True)
            elif ltype == "classification":
                acc = x.astype(np.int32) @ w.astype(np.int32).T
                return (
                    acc.astype(np.int64) * np.int64(mac_m)
                    + b.astype(np.int64).reshape(1, -1) * np.int64(bias_m)
                )
        raise RuntimeError("Invalid model_config.json: missing classification layer")

    def predict_batch(self, images_48x48: List[np.ndarray]) -> List[Tuple[str, float]]:
        if not images_48x48:
            return []
        batch = np.stack([self.quantize_input(img) for img in images_48x48])[:, None, :, :]
        logits_q30 = self.forward_q30(batch)
        logits_f = logits_q30.astype(np.float64) / float(1 << 30)
        logits_f -= logits_f.max(axis=1, keepdims=True)
        probs = np.exp(logits_f)
        probs /= probs.sum(axis=1, keepdims=True)

        results: List[Tuple[str, float]] = []
        for i in range(len(images_48x48)):
            cls_idx = int(np.argmax(logits_q30[i]))
            conf = float(probs[i, cls_idx])
            results.append((WAFER_CLASSES[cls_idx], round(conf, 4)))
        return results


_cached_cnn: Optional[WaferDSCCNN] = None
_cnn_load_attempted = False


def get_wafer_cnn() -> Optional[WaferDSCCNN]:
    global _cached_cnn, _cnn_load_attempted
    if not _cnn_load_attempted:
        _cnn_load_attempted = True
        try:
            model_dir = _default_model_dir()
            if (model_dir / "model_config.json").exists():
                _cached_cnn = WaferDSCCNN(model_dir)
        except Exception:
            _cached_cnn = None
    return _cached_cnn
