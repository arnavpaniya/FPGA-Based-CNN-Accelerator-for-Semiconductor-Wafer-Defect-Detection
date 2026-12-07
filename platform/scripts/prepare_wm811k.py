"""
Convert Kaggle WM-811K (`LSWMD.pkl`) into a class-organized image folder
(`datasets/wm811k/images/<ClassName>/wafer_<idx>.png`) for bulk upload.

Usage:
  python3 platform/scripts/prepare_wm811k.py \
      --input datasets/wm811k/LSWMD.pkl \
      --output datasets/wm811k/images
"""

import argparse
from pathlib import Path
from typing import Optional
import numpy as np
import pandas as pd
from PIL import Image

LABEL_MAP = {
    "none": "None",
    "center": "Center",
    "edge-loc": "Edge-Loc",
    "edge-ring": "Edge-Ring",
    "loc": "Loc",
    "scratch": "Scratch",
    "random": "Random",
    "donut": "Donut",
    "near-full": "Near-full",
}


def extract_label(val) -> Optional[str]:
    if val is None:
        return None
    if isinstance(val, (list, tuple, np.ndarray)):
        arr = np.asarray(val).ravel()
        if arr.size == 0:
            return None
        val = arr[0]
        if isinstance(val, (list, tuple, np.ndarray)):
            inner = np.asarray(val).ravel()
            if inner.size == 0:
                return None
            val = inner[0]
    key = str(val).strip().lower()
    return LABEL_MAP.get(key)


def main() -> None:
    parser = argparse.ArgumentParser(description="Extract WM-811K LSWMD.pkl into class folders")
    parser.add_argument("--input", default="datasets/wm811k/LSWMD.pkl", help="Path to LSWMD.pkl")
    parser.add_argument("--output", default="datasets/wm811k/images", help="Output folder")
    parser.add_argument("--format", choices=["png", "npy"], default="png", help="Output file format")
    parser.add_argument("--limit", type=int, default=0, help="Optional max images (0 = all labeled)")
    args = parser.parse_args()

    in_path = Path(args.input)
    if not in_path.exists():
        raise FileNotFoundError(
            f"Missing {in_path}. Download WM-811K (LSWMD.pkl) from Kaggle first:\n"
            "  https://www.kaggle.com/datasets/qingyi/wm811k-wafer-map"
        )

    out_root = Path(args.output)
    out_root.mkdir(parents=True, exist_ok=True)
    for cls_name in LABEL_MAP.values():
        (out_root / cls_name).mkdir(parents=True, exist_ok=True)

    print(f"Loading {in_path}...")
    df = pd.read_pickle(in_path)
    saved = 0

    for idx, row in df.iterrows():
        label = extract_label(row.get("failureType"))
        if not label:
            continue
        wafer = np.asarray(row["waferMap"], dtype=np.uint8)
        if wafer.ndim != 2 or wafer.size == 0:
            continue

        dest_dir = out_root / label
        if args.format == "npy":
            np.save(dest_dir / f"wafer_{idx:06d}.npy", wafer)
        else:
            vis = np.zeros(wafer.shape, dtype=np.uint8)
            vis[wafer == 1] = 110
            vis[wafer >= 2] = 255
            Image.fromarray(vis).save(dest_dir / f"wafer_{idx:06d}.png")

        saved += 1
        if saved % 10000 == 0:
            print(f"Exported {saved} labeled wafer maps...")
        if args.limit and saved >= args.limit:
            break

    print(f"Done! Exported {saved} labeled WM-811K wafer maps into {out_root}")


if __name__ == "__main__":
    main()
