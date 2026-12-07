import io
from pathlib import Path
import numpy as np
from PIL import Image

from .config import ALLOWED_EXTENSIONS

TARGET_SIZE = (48, 48)


def validate_filename(filename: str) -> str:
    ext = Path(filename).suffix.lower()
    if ext not in ALLOWED_EXTENSIONS:
        raise ValueError(f"Unsupported image format '{ext}' for {filename}")
    return ext.lstrip(".")


def preprocess_to_48x48_uint8(raw_bytes: bytes, ext: str) -> np.ndarray:
    """Decode raw image bytes or .npy wafer map and resize/normalize to 48x48 uint8 grayscale."""
    if ext == "npy":
        arr = np.load(io.BytesIO(raw_bytes), allow_pickle=False)
        if arr.ndim == 3:
            arr = arr[:, :, 0]
        if arr.shape != TARGET_SIZE:
            img = Image.fromarray(arr.astype(np.uint8)).resize(TARGET_SIZE, Image.Resampling.BILINEAR)
            arr = np.asarray(img, dtype=np.uint8)
        else:
            arr = arr.astype(np.uint8)
        return arr

    with Image.open(io.BytesIO(raw_bytes)) as img:
        gray = img.convert("L").resize(TARGET_SIZE, Image.Resampling.BILINEAR)
        return np.asarray(gray, dtype=np.uint8)
