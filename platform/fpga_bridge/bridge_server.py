"""
Standalone PYNQ-Z2 FPGA Bridge HTTP Server.
Run this on the PYNQ-Z2 ARM Linux host, NOT inside the web backend.
"""

import base64
import os
from typing import List
import numpy as np
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel
import uvicorn

from pynq_driver import WAFER_CLASSES, PynqWaferAccelerator

BITSTREAM_PATH = os.environ.get("PYNQ_BITSTREAM_PATH", "/home/xilinx/wafer_cnn/wafer_cnn.bit")
BRIDGE_PORT = int(os.environ.get("PYNQ_BRIDGE_PORT", "9000"))

app = FastAPI(title="PYNQ-Z2 Wafer CNN FPGA Bridge", version="1.0.0")
accel = PynqWaferAccelerator(BITSTREAM_PATH)


class ImagePayload(BaseModel):
    image_id: int
    shape: List[int]
    dtype: str
    data_b64: str


class BatchRequest(BaseModel):
    images: List[ImagePayload]


@app.on_event("startup")
def startup_event():
    if os.path.exists(BITSTREAM_PATH):
        try:
            accel.load()
        except Exception as exc:
            print(f"[WARN] Failed to load bitstream on startup: {exc}")


@app.get("/health")
def health():
    return accel.health_info()


@app.post("/infer_batch")
def infer_batch(req: BatchRequest):
    if not accel.bitstream_loaded:
        raise HTTPException(
            status_code=503,
            detail="Bitstream is not loaded on PYNQ-Z2. Verify PYNQ_BITSTREAM_PATH and AXI/DMA setup.",
        )

    results = []
    for item in req.images:
        try:
            raw = base64.b64decode(item.data_b64)
            arr = np.frombuffer(raw, dtype=np.uint8).reshape(tuple(item.shape))
            class_idx, conf, latency_ms = accel.infer_one(arr)
            results.append(
                {
                    "image_id": item.image_id,
                    "class_index": class_idx,
                    "predicted_class": WAFER_CLASSES[class_idx],
                    "confidence": conf,
                    "latency_ms": latency_ms,
                    "status": "success",
                }
            )
        except Exception as exc:
            results.append(
                {
                    "image_id": item.image_id,
                    "class_index": None,
                    "predicted_class": None,
                    "confidence": None,
                    "latency_ms": 0.0,
                    "status": "failed",
                    "error": str(exc),
                }
            )
    return {"results": results}


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=BRIDGE_PORT)
