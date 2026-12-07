import asyncio
import json
import threading
import time
from datetime import datetime, timezone
from typing import Dict, List, Optional, Set
from sqlalchemy.orm import Session

from .dataset_intake import dataset_intake
from .inference_runner import inference_runner
from .models import Dataset, InferenceJob, SessionLocal, WaferImage


class EventBroadcaster:
    """Thread-safe SSE event broadcaster for live dashboard updates."""

    def __init__(self) -> None:
        self._loop: Optional[asyncio.AbstractEventLoop] = None
        self._subscribers: Set[asyncio.Queue] = set()
        self._lock = threading.Lock()
        self._closing = False

    @property
    def is_closing(self) -> bool:
        return self._closing

    def bind_loop(self, loop: asyncio.AbstractEventLoop) -> None:
        self._loop = loop
        self._closing = False

    def shutdown(self) -> None:
        """Wake and terminate all active SSE streams during server reload/shutdown."""
        self._closing = True
        with self._lock:
            subs = list(self._subscribers)
        for q in subs:
            if self._loop and self._loop.is_running():
                self._loop.call_soon_threadsafe(self._safe_put, q, None)
            else:
                self._safe_put(q, None)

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
        for q in subs:
            if self._loop and self._loop.is_running():
                self._loop.call_soon_threadsafe(self._safe_put, q, message)

    @staticmethod
    def _safe_put(q: asyncio.Queue, message: Optional[dict]) -> None:
        if q.full():
            try:
                q.get_nowait()
            except asyncio.QueueEmpty:
                pass
        try:
            q.put_nowait(message)
        except asyncio.QueueFull:
            pass


class JobScheduler:
    """Deep module owning job lifecycle, pause/resume/cancel, startup recovery, and serialization."""

    def __init__(self) -> None:
        self.broadcaster = EventBroadcaster()
        self._active_threads: Dict[int, threading.Thread] = {}
        self._pause_flags: Dict[int, threading.Event] = {}
        self._cancel_flags: Dict[int, threading.Event] = {}
        self._lock = threading.Lock()

    @staticmethod
    def serialize_job(job: InferenceJob) -> dict:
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

    def list_jobs(self, db: Session, dataset_id: Optional[int] = None) -> List[dict]:
        q = db.query(InferenceJob)
        if dataset_id is not None:
            q = q.filter(InferenceJob.dataset_id == dataset_id)
        return [self.serialize_job(j) for j in q.order_by(InferenceJob.id.desc()).limit(50).all()]

    def create_and_start(
        self,
        db: Session,
        dataset_id: int,
        inference_mode: str,
        batch_size: int,
        max_images: Optional[int] = None,
        image_ids: Optional[List[int]] = None,
    ) -> dict:
        ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
        if not ds:
            raise LookupError("Dataset not found")

        inference_runner.ensure_ready(inference_mode)

        pending_q = db.query(WaferImage).filter(
            WaferImage.dataset_id == dataset_id,
            WaferImage.status == "pending",
        )
        if image_ids:
            pending_q = pending_q.filter(WaferImage.id.in_(image_ids))
        pending_count = pending_q.count()
        if pending_count == 0:
            raise ValueError("No pending images available for inference in this dataset")

        target = min(pending_count, max_images) if max_images else pending_count
        job = InferenceJob(
            dataset_id=dataset_id,
            status="queued",
            inference_mode=inference_mode,
            batch_size=batch_size,
            total_target=target,
            subset_filter=json.dumps({"image_ids": image_ids, "max_images": max_images}),
        )
        db.add(job)
        db.commit()
        db.refresh(job)

        self._launch_worker(job.id)
        return self.serialize_job(job)

    def recover_interrupted_jobs(self) -> None:
        """Resume queued/running jobs if the backend restarted mid-batch."""
        db = SessionLocal()
        try:
            interrupted = (
                db.query(InferenceJob)
                .filter(InferenceJob.status.in_(["queued", "running"]))
                .all()
            )
            for job in interrupted:
                self._launch_worker(job.id)
        finally:
            db.close()

    def pause(self, db: Session, job_id: int) -> dict:
        job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
        if not job:
            raise LookupError("Job not found")
        with self._lock:
            if job_id in self._pause_flags:
                self._pause_flags[job_id].set()
        return {"job_id": job_id, "action": "pause_requested"}

    def resume(self, db: Session, job_id: int) -> dict:
        job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
        if not job:
            raise LookupError("Job not found")
        with self._lock:
            if job_id in self._pause_flags:
                self._pause_flags[job_id].clear()
        self._launch_worker(job_id)
        return {"job_id": job_id, "action": "resume_requested"}

    def cancel(self, db: Session, job_id: int) -> dict:
        job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
        if not job:
            raise LookupError("Job not found")
        with self._lock:
            if job_id in self._cancel_flags:
                self._cancel_flags[job_id].set()
            if job_id in self._pause_flags:
                self._pause_flags[job_id].clear()
        return {"job_id": job_id, "action": "cancel_requested"}

    def _launch_worker(self, job_id: int) -> None:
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

    def _run_job(self, job_id: int, pause_ev: threading.Event, cancel_ev: threading.Event) -> None:
        db = SessionLocal()
        try:
            job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
            if not job:
                return

            job.status = "running"
            if job.started_at is None:
                job.started_at = datetime.now(timezone.utc)
            ds = db.query(Dataset).filter(Dataset.id == job.dataset_id).first()
            if ds:
                ds.status = "processing"
            db.commit()
            self.broadcaster.publish("job_update", self.serialize_job(job))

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
                        self.broadcaster.publish("job_update", self.serialize_job(job))
                    time.sleep(0.25)
                    continue

                if job.status == "paused":
                    job.status = "running"
                    db.commit()
                    self.broadcaster.publish("job_update", self.serialize_job(job))

                if max_images is not None and job.processed_count >= max_images:
                    break

                limit = job.batch_size
                if max_images is not None:
                    limit = min(limit, max_images - job.processed_count)

                query = db.query(WaferImage).filter(
                    WaferImage.dataset_id == job.dataset_id,
                    WaferImage.status == "pending",
                )
                if image_ids_filter:
                    query = query.filter(WaferImage.id.in_(image_ids_filter))
                batch = query.order_by(WaferImage.id.asc()).limit(limit).all()
                if not batch:
                    break

                specs = [(img.id, img.object_key, img.format) for img in batch]
                results_map, errors_map = inference_runner.run_batch(
                    specs,
                    mode=job.inference_mode,
                    read_bytes_fn=dataset_intake.read_image_bytes,
                )

                now = datetime.now(timezone.utc)
                batch_latencies: List[float] = []
                for img in batch:
                    job.current_image_id = img.id
                    job.current_filename = img.filename
                    if img.id in errors_map:
                        img.status = "failed"
                        img.error_message = errors_map[img.id]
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

                if batch_latencies:
                    prev_total = job.avg_latency_ms * max(0, job.success_count - len(batch_latencies))
                    job.avg_latency_ms = round((prev_total + sum(batch_latencies)) / job.success_count, 3)
                job.total_elapsed_ms = round(prior_elapsed_ms + (time.perf_counter() - job_start_perf) * 1000.0, 2)

                dataset_intake.sync_counters(db, job.dataset_id)
                db.commit()
                self.broadcaster.publish("job_update", self.serialize_job(job))

            if cancel_ev.is_set():
                job.status = "cancelled"
                dataset_intake.sync_counters(db, job.dataset_id, mark_completed_if_done=True)
            else:
                job.status = "completed"
                job.completed_at = datetime.now(timezone.utc)
                dataset_intake.sync_counters(db, job.dataset_id, mark_completed_if_done=True)
            db.commit()
            self.broadcaster.publish("job_update", self.serialize_job(job))
        except Exception as exc:
            job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
            if job:
                job.status = "failed"
                job.error_message = str(exc)
                db.commit()
                self.broadcaster.publish("job_update", self.serialize_job(job))
        finally:
            db.close()


job_scheduler = JobScheduler()
