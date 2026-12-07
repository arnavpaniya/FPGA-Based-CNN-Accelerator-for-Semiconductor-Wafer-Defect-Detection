import io
import time
import numpy as np
from PIL import Image
from fastapi.testclient import TestClient

from app.inference_runner import InferenceRunner
from app.main import app


def _make_png_bytes(val: int = 128) -> bytes:
    arr = np.full((48, 48), val, dtype=np.uint8)
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, format="PNG")
    return buf.getvalue()


def test_end_to_end_upload_infer_reset_and_delete():
    with TestClient(app) as client:
        ds_resp = client.post("/api/datasets", json={"name": "test-lot-01", "description": "unit test"})
        assert ds_resp.status_code == 201
        dataset_id = ds_resp.json()["id"]

        files = [
            ("files", ("wafer_01.png", _make_png_bytes(10), "image/png")),
            ("files", ("wafer_02.png", _make_png_bytes(240), "image/png")),
            ("files", ("bad.txt", b"not an image", "text/plain")),
        ]
        up_resp = client.post(f"/api/datasets/{dataset_id}/upload-chunk", files=files)
        assert up_resp.status_code == 200
        assert up_resp.json()["accepted"] == 2
        assert len(up_resp.json()["rejected"]) == 1

        client.post(f"/api/datasets/{dataset_id}/complete-upload")

        job_resp = client.post(
            "/api/jobs",
            json={"dataset_id": dataset_id, "inference_mode": "software_mock", "batch_size": 2},
        )
        assert job_resp.status_code == 201
        job_id = job_resp.json()["id"]

        cur = None
        for _ in range(30):
            jobs = client.get(f"/api/jobs?dataset_id={dataset_id}").json()
            cur = next(j for j in jobs if j["id"] == job_id)
            if cur["status"] == "completed":
                break
            time.sleep(0.1)

        assert cur is not None and cur["status"] == "completed"
        assert cur["success_count"] == 2

        imgs = client.get(f"/api/datasets/{dataset_id}/images").json()
        assert imgs["total"] == 2
        assert all(i["inference_mode"] == "software_mock" for i in imgs["items"])

        # Reset processing keeps images but clears predictions
        reset_resp = client.post(f"/api/datasets/{dataset_id}/reset")
        assert reset_resp.status_code == 200
        imgs_after_reset = client.get(f"/api/datasets/{dataset_id}/images").json()
        assert imgs_after_reset["total"] == 2
        assert all(i["status"] == "pending" for i in imgs_after_reset["items"])

        del_resp = client.delete(f"/api/datasets/{dataset_id}")
        assert del_resp.status_code == 200


def test_inference_runner_retries_flaky_adapter():
    class FlakyAdapter:
        mode_name = "flaky"

        def __init__(self) -> None:
            self.calls = 0

        def check_health(self) -> dict:
            return {"connected": True}

        def infer_batch(self, items):
            self.calls += 1
            if self.calls < 2:
                raise RuntimeError("transient DMA timeout")
            from app.inference_runner import InferenceResult

            return [
                InferenceResult(
                    image_id=img_id,
                    predicted_class="Center",
                    confidence=0.9,
                    latency_ms=1.2,
                    status="success",
                    inference_mode=self.mode_name,
                )
                for img_id, _ in items
            ]

    runner = InferenceRunner(adapters={"flaky": FlakyAdapter()})
    png = _make_png_bytes(100)
    results, errors = runner.run_batch(
        [(1, "k1", "png")],
        mode="flaky",
        read_bytes_fn=lambda _k: png,
        max_retries=2,
    )
    assert errors == {}
    assert results[1].predicted_class == "Center"
