import io
import time
import numpy as np
from PIL import Image
from fastapi.testclient import TestClient

from app.main import app


def _make_png_bytes(val: int = 128) -> bytes:
    arr = np.full((48, 48), val, dtype=np.uint8)
    buf = io.BytesIO()
    Image.fromarray(arr, mode="L").save(buf, format="PNG")
    return buf.getvalue()


def test_end_to_end_upload_and_mock_inference():
    with TestClient(app) as client:
        # 1. Create dataset
        ds_resp = client.post("/api/datasets", json={"name": "test-lot-01", "description": "unit test"})
        assert ds_resp.status_code == 201
        dataset_id = ds_resp.json()["id"]

        # 2. Chunked upload
        files = [
            ("files", ("wafer_01.png", _make_png_bytes(10), "image/png")),
            ("files", ("wafer_02.png", _make_png_bytes(240), "image/png")),
        ]
        up_resp = client.post(f"/api/datasets/{dataset_id}/upload-chunk", files=files)
        assert up_resp.status_code == 200
        assert up_resp.json()["accepted"] == 2

        client.post(f"/api/datasets/{dataset_id}/complete-upload")

        # 3. Start software mock inference job
        job_resp = client.post(
            "/api/jobs",
            json={"dataset_id": dataset_id, "inference_mode": "software_mock", "batch_size": 2},
        )
        assert job_resp.status_code == 201
        job_id = job_resp.json()["id"]

        # 4. Wait briefly for background thread to complete
        for _ in range(30):
            jobs = client.get(f"/api/jobs?dataset_id={dataset_id}").json()
            cur = next(j for j in jobs if j["id"] == job_id)
            if cur["status"] == "completed":
                break
            time.sleep(0.1)

        assert cur["status"] == "completed"
        assert cur["success_count"] == 2

        # 5. Verify results & inspection
        imgs = client.get(f"/api/datasets/{dataset_id}/images").json()
        assert imgs["total"] == 2
        assert all(i["inference_mode"] == "software_mock" for i in imgs["items"])

        # Cleanup
        del_resp = client.delete(f"/api/datasets/{dataset_id}")
        assert del_resp.status_code == 200
