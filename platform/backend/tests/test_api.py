import io
import time
import numpy as np
from PIL import Image
from fastapi.testclient import TestClient

from app.inference_runner import InferenceRunner
from app.job_scheduler import EventBroadcaster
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


def test_wm811k_npy_and_folder_ground_truth():
    with TestClient(app) as client:
        ds_id = client.post("/api/datasets", json={"name": "wm811k-npy-test"}).json()["id"]
        npy_arr = np.full((32, 32), 2, dtype=np.uint8)
        buf = io.BytesIO()
        np.save(buf, npy_arr, allow_pickle=False)

        up = client.post(
            f"/api/datasets/{ds_id}/upload-chunk",
            files=[("files", ("WM811K/Edge-Ring/wafer_01.npy", buf.getvalue(), "application/octet-stream"))],
        )
        assert up.status_code == 200
        assert up.json()["accepted"] == 1

        imgs = client.get(f"/api/datasets/{ds_id}/images").json()["items"]
        assert imgs[0]["ground_truth_label"] == "Edge-Ring"

        raw_resp = client.get(f"/api/images/{imgs[0]['id']}/raw")
        assert raw_resp.status_code == 200
        assert raw_resp.headers["content-type"] == "image/png"

        client.delete(f"/api/datasets/{ds_id}")


def test_event_broadcaster_shutdown_unblocks_subscribers():
    broadcaster = EventBroadcaster()
    q = broadcaster.subscribe()
    assert not broadcaster.is_closing
    broadcaster.shutdown()
    assert broadcaster.is_closing
    assert q.get_nowait() is None
    broadcaster.unsubscribe(q)


def test_software_mock_classifies_none_wafer_with_normal_dies():
    from app.inference_runner import SoftwareMockAdapter

    adapter = SoftwareMockAdapter()
    yy, xx = np.ogrid[:48, :48]
    dist = np.sqrt((yy - 23.5) ** 2 + (xx - 23.5) ** 2)

    # Normal None wafer: 0=background, 110=normal dies, sparse isolated 255 noise dies
    none_wafer = np.zeros((48, 48), dtype=np.uint8)
    none_wafer[dist <= 21.0] = 110
    none_wafer[10, 20] = 255
    none_wafer[30, 15] = 255
    none_wafer[22, 33] = 255

    # Noisy None wafer with ~15% scattered noise (including slightly more in mid-ring)
    rng = np.random.default_rng(42)
    noisy_none = np.zeros((48, 48), dtype=np.uint8)
    noisy_none[dist <= 21.0] = 110
    noise_mask = (dist <= 21.0) & (rng.random((48, 48)) < 0.15)
    noisy_none[noise_mask] = 255

    center_wafer = none_wafer.copy()
    center_wafer[dist < 6.5] = 255

    edge_ring_wafer = none_wafer.copy()
    edge_ring_wafer[(dist >= 17.5) & (dist <= 20.5)] = 255

    edge_loc_wafer = none_wafer.copy()
    edge_loc_wafer[(dist >= 16.5) & (dist <= 21.0) & (yy < 10) & (xx > 18) & (xx < 32)] = 255

    donut_wafer = none_wafer.copy()
    donut_wafer[(dist >= 10.0) & (dist <= 15.0)] = 255

    scratch_wafer = none_wafer.copy()
    for i in range(10, 36):
        scratch_wafer[i, i] = 255
        scratch_wafer[i, i + 1] = 255

    random_wafer = none_wafer.copy()
    random_mask = (dist <= 21.0) & (rng.random((48, 48)) < 0.42)
    random_wafer[random_mask] = 255

    loc_wafer = none_wafer.copy()
    loc_wafer[8:15, 28:35] = 255

    near_full_wafer = np.full((48, 48), 240, dtype=np.uint8)

    results = adapter.infer_batch(
        [
            (1, none_wafer),
            (2, center_wafer),
            (4, near_full_wafer),
            (5, noisy_none),
        ]
    )
    preds = {r.image_id: r.predicted_class for r in results}
    assert preds[1] == "None"
    assert preds[2] == "Center"
    assert preds[4] == "Near-full"
    assert preds[5] == "None"

    # Also verify heuristic fallback directly across all 9 synthetic shapes
    heuristic_cases = [
        (none_wafer, "None"),
        (center_wafer, "Center"),
        (edge_ring_wafer, "Edge-Ring"),
        (near_full_wafer, "Near-full"),
        (noisy_none, "None"),
        (edge_loc_wafer, "Edge-Loc"),
        (donut_wafer, "Donut"),
        (scratch_wafer, "Scratch"),
        (random_wafer, "Random"),
        (loc_wafer, "Loc"),
    ]
    for arr, expected in heuristic_cases:
        pred_cls, _ = adapter._heuristic_wafer_classify(arr)
        assert pred_cls == expected


def test_wafer_dsc_cnn_matches_golden_vectors():
    import json
    from pathlib import Path
    from app.wafer_cnn import WaferDSCCNN, _read_int8_mem

    pkg = Path(__file__).resolve().parents[3] / "model" / "exports" / "wafer_dsc_fpga_v1"
    cnn = WaferDSCCNN(pkg)
    manifest = json.loads((pkg / "golden_vectors" / "manifest.json").read_text())
    for entry in manifest:
        inp = _read_int8_mem(pkg / "golden_vectors" / entry["sample"] / "input_int8.mem").reshape(1, 1, 48, 48)
        scores = cnn.forward_q30(inp)[0].tolist()
        assert scores == entry["class_scores_q30"]
