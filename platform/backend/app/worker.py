import asyncio
import json
import threading
import time
from datetime import datetime, timezone
from typing import Dict, List, Optional, Set

from sqlalchemy import func

from .fpga_client import FPGABridgeClient, SoftwareMockClient
from .models import Dataset, InferenceJob, SessionLocal, WaferImage
from .preprocessing import preprocess_to_48x48_uint8
from .storage import storage


class EventBroadcaster:
    """Thread-safe SSE event broadcaster for live dashboard updates."""

    def __init__(self) -> None:
        self._loop: Optional[asyncio.AbstractEventLoop] = None
        self._subscribers: Set[asyncio.Queue] = set()
        self._lock = threading.Lock()

    def bind_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        self._loop = loop

    def subscribe(self) -> asyncio.Queue:
        q: asyncio.Queue = asyncio.Queue(maxsize=200)
        with self._lock:
            self._subscribers.add(q)
        return q

    def unsubscribe(self, q: asyncio.Queue) -> None:
        with self._lock:
            self._subscribers.discard(q)

    def publish(self, event_type: str, payload: dict) -> None:
        message = {"type": event_type, "data": payload, "ts": time.time()}
        with self._lock:
            subs = list(self._subscribers)
        if not subs:
            return
        for q in subs:
            if self._loop and self._loop.is_running():
                self._loop.call_soon_threadsafe(self._safe_put, q, message)

    @staticmethod
    def _safe_put(q: asyncio.Queue, message: dict) -> None:
        if q.full():
            try:
                q.get_nowait()
            except asyncio.QueueEmpty:
                pass
        try:
            q.put_nowait(message)
        except asyncio.QueueFull:
            pass


broadcaster = EventBroadcaster()


class JobManager:
    """Manages queued & running batch inference jobs without blocking FastAPI."""

    def __init__(self) -> None:
        self._active_threads: Dict[int, threading.Thread] = {}
        self._pause_flags: Dict[int, threading.Event] = {}
        self._cancel_flags: Dict[int, threading.Event] = {}
        self._lock = threading.Lock()

    def start_job(self, job_id: int) -> None:
        with self._lock:
            if job_id in self._active_threads and self._active_threads[job_id].is_alive():
                return
            pause_ev = threading.Event()
            cancel_ev = threading.Event()
            self._pause_flags[job_id] = pause_ev
            self._cancel_flags[job_id] = cancel_ev
            t = threading.Thread(target=self._run_job, args=(job_id, pause_ev, cancel_ev), daemon=True)
            self._active_threads[job_id] = t
            t.start()

    def pause_job(self, job_id: int) -> None:
        with self._lock:
            if job_id in self._pause_flags:
                self._pause_flags[job_id].set()

    def resume_job(self, job_id: int) -> None:
        with self._lock:
            if job_id in self._pause_flags:
                self._pause_flags[job_id].clear()
        if job_id not in self._active_threads or not self._active_threads[job_id].is_alive():
            self.start_job(job_id)

    def cancel_job(self, job_id: int) -> None:
        with self._lock:
            if job_id in self._cancel_flags:
                self._cancel_flags[job_id].set()
            if job_id in self._pause_flags:
                self._pause_flags[job_id].clear()

    def _run_job(self, job_id: int, pause_ev: threading.Event, cancel_ev: threading.Event) -> None:
        db = SessionLocal()
        try:
            job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
            if not job:
                return

            job.status = "running"
            if job.started_at is None:
                job.started_at = datetime.now(timezone.utc)
            dataset = db.query(Dataset).filter(Dataset.id == job.dataset_id).first()
            if dataset:
                dataset.status = "processing"
            db.commit()
            broadcaster.publish("job_update", self._serialize_job(job))

            client = FPGABridgeClient() if job.inference_mode == "fpga_pynq_z2" else SoftwareMockClient()
            subset = json.loads(job.subset_filter) if job.subset_filter else {}
            image_ids_filter: Optional[List[int]] = subset.get("image_ids")
            max_images: Optional[int] = subset.get("max_images")

            job_start_perf = time.perf_counter()
            prior_elapsed_ms = job.total_elapsed_ms or 0.0

            while not cancel_ev.is_set():
                if pause_ev.is_set():
                    if job.status != "paused":
                        job.status = "paused"
                        db.commit()
                        broadcaster.publish("job_update", self._serialize_job(job))
                    time.sleep(0.25)
                    continue

                if job.status == "paused":
                    job.status = "running"
                    db.commit()
                    broadcaster.publish("job_update", self._serialize_job(job))

                if max_images is not None and job.processed_count >= max_images:
                    break

                limit = job.batch_size
                if max_images is not None:
                    limit = min(limit, max_images - job.processed_count)

                query = (
                    db.query(WaferImage)
                    .filter(WaferImage.dataset_id == job.dataset_id, WaferImage.status == "pending")
                )
                if image_ids_filter:
                    query = query.filter(WaferImage.id.in_(image_ids_filter))
                batch = query.order_by(WaferImage.id.asc()).limit(limit).all()

                if not batch:
                    break

                prepared: List[tuple[int, object]] = []
                prep_errors: Dict[int, str] = {}
                for img in batch:
                    try:
                        raw = storage.get_bytes(img.object_key)
                        arr = preprocess_to_48x48_uint8(raw, img.format)
                        prepared.append((img.id, arr))
                    except Exception as exc:
                        prep_errors[img.id] = f"Preprocess error: {exc}"

                results_map = {}
                if prepared:
                    # Retry up to 3 times on transient FPGA bridge errors
                    last_err = None
                    for attempt in range(3):
                        try:
                            res_list = client.infer_batch(prepared)
                            for r in res_list:
                                results_map[r.image_id] = r
                            last_err = None
                            break
                        except Exception as exc:
                            last_err = exc
                            time.sleep(0.5 * (attempt + 1))

                    if last_err is not None:
                        for img_id, _ in prepared:
                            prep_errors[img_id] = f"FPGA/Bridge communication failed: {last_err}"

                now = datetime.now(timezone.utc)
                batch_latencies = []
                for img in batch:
                    job.current_image_id = img.id
                    job.current_filename = img.filename
                    if img.id in prep_errors:
                        img.status = "failed"
                        img.error_message = prep_errors[img.id]
                        img.inference_mode = job.inference_mode
                        img.job_id = job.id
                        img.processed_at = now
                        job.failed_count += 1
                    elif img.id in results_map:
                        res = results_map[img.id]
                        img.status = res.status
                        img.predicted_class = res.predicted_class
                        img.confidence_score = res.confidence
                        img.inference_latency_ms = res.latency_ms
                        img.inference_mode = res.inference_mode
                        img.error_message = res.error
                        img.job_id = job.id
                        img.processed_at = now
                        if res.status == "success":
                            job.success_count += 1
                            batch_latencies.append(res.latency_ms)
                        else:
                            job.failed_count += 1
                    job.processed_count += 1

                # Update latency & elapsed
                if batch_latencies:
                    prev_total = job.avg_latency_ms * max(0, job.success_count - len(batch_latencies))
                    job.avg_latency_ms = round((prev_total + sum(batch_latencies)) / job.success_count, 3)
                job.total_elapsed_ms = round(prior_elapsed_ms + (time.perf_counter() - job_start_perf) * 1000.0, 2)

                # Sync dataset counters
                if dataset:
                    dataset.processed_images = (
                        db.query(func.count(WaferImage.id))
                        .filter(WaferImage.dataset_id == dataset.id, WaferImage.status != "pending")
                        .scalar()
                        or 0
                    )
                    dataset.failed_images = (
                        db.query(func.count(WaferImage.id))
                        .filter(WaferImage.dataset_id == dataset.id, WaferImage.status == "failed")
                        .scalar()
                        or 0
                    )

                db.commit()
                broadcaster.publish("job_update", self._serialize_job(job))

            if cancel_ev.is_set():
                job.status = "cancelled"
            else:
                job.status = "completed"
                job.completed_at = datetime.now(timezone.utc)
                if dataset:
                    pending_left = (
                        db.query(func.count(WaferImage.id))
                        .filter(WaferImage.dataset_id == dataset.id, WaferImage.status == "pending")
                        .scalar()
                        or 0
                    )
                    dataset.status = "completed" if pending_left == 0 else "ready"
            db.commit()
            broadcaster.publish("job_update", self._serialize_job(job))
        except Exception as exc:
            job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
            if job:
                job.status = "failed"
                job.error_message = str(exc)
                db.commit()
                broadcaster.publish("job_update", self._serialize_job(job))
        finally:
            db.close()

    @staticmethod
    def _serialize_job(job: InferenceJob) -> dict:
        return {
            "id": job.id,
            "dataset_id": job.dataset_id,
            "status": job.status,
            "inference_mode": job.inference_mode,
            "batch_size": job.batch_size,
            "total_target": job.total_target,
            "processed_count": job.processed_count,
            "success_count": job.success_count,
            "failed_count": job.failed_count,
            "current_image_id": job.current_image_id,
            "current_filename": job.current_filename,
            "avg_latency_ms": job.avg_latency_ms,
            "total_elapsed_ms": job.total_elapsed_ms,
        }


job_manager = JobManager()
