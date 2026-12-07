import asyncio
import json
from contextlib import asynccontextmanager
from typing import List, Optional

from fastapi import Depends, FastAPI, File, Form, HTTPException, Query, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response, StreamingResponse
from pydantic import BaseModel, Field
from sqlalchemy import func
from sqlalchemy.orm import Session

from .config import WAFER_CLASSES, settings
from .dataset_intake import dataset_intake
from .inference_runner import inference_runner
from .job_scheduler import job_scheduler
from .models import InferenceJob, WaferImage, get_db, init_db


@asynccontextmanager
async def lifespan(_app: FastAPI):
    init_db()
    job_scheduler.broadcaster.bind_loop(asyncio.get_running_loop())
    job_scheduler.recover_interrupted_jobs()
    try:
        yield
    finally:
        job_scheduler.broadcaster.shutdown()


app = FastAPI(title=settings.app_name, version="1.0.0", lifespan=lifespan)

origins = [o.strip() for o in settings.cors_origins.split(",") if o.strip()]
app.add_middleware(
    CORSMiddleware,
    allow_origins=origins if origins else ["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


class DatasetCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    description: str = ""


class JobCreate(BaseModel):
    dataset_id: int
    inference_mode: str = Field("software_mock", pattern="^(software_mock|fpga_pynq_z2)$")
    batch_size: int = Field(default=64, ge=1, le=2048)
    max_images: Optional[int] = Field(default=None, ge=1)
    image_ids: Optional[List[int]] = None


@app.get("/api/health")
def health():
    return {"status": "ok", "service": settings.app_name, "classes": WAFER_CLASSES}


@app.get("/api/fpga/status")
def fpga_status():
    return inference_runner.check_fpga_health()


@app.get("/api/dashboard/summary")
def dashboard_summary(dataset_id: Optional[int] = None, db: Session = Depends(get_db)):
    img_q = db.query(WaferImage)
    job_q = db.query(InferenceJob)
    if dataset_id is not None:
        img_q = img_q.filter(WaferImage.dataset_id == dataset_id)
        job_q = job_q.filter(InferenceJob.dataset_id == dataset_id)

    total_uploaded = img_q.count()
    pending = img_q.filter(WaferImage.status == "pending").count()
    success = img_q.filter(WaferImage.status == "success").count()
    failed = img_q.filter(WaferImage.status.in_(["failed", "unclassified"])).count()
    processed = total_uploaded - pending

    avg_latency = (
        img_q.filter(WaferImage.status == "success", WaferImage.inference_latency_ms.isnot(None))
        .with_entities(func.avg(WaferImage.inference_latency_ms))
        .scalar()
    )
    total_elapsed_ms = job_q.with_entities(func.sum(InferenceJob.total_elapsed_ms)).scalar() or 0.0

    class_rows = (
        img_q.filter(WaferImage.predicted_class.isnot(None))
        .with_entities(WaferImage.predicted_class, func.count(WaferImage.id))
        .group_by(WaferImage.predicted_class)
        .all()
    )
    counts_map = {cls: 0 for cls in WAFER_CLASSES}
    for cls_name, cnt in class_rows:
        counts_map[cls_name] = cnt

    fpga_count = img_q.filter(WaferImage.inference_mode == "fpga_pynq_z2").count()
    mock_count = img_q.filter(WaferImage.inference_mode == "software_mock").count()
    active_job = (
        job_q.filter(InferenceJob.status.in_(["running", "paused", "queued"]))
        .order_by(InferenceJob.id.desc())
        .first()
    )

    return {
        "total_uploaded": total_uploaded,
        "total_processed": processed,
        "pending_processing": pending,
        "successful_inferences": success,
        "failed_inferences": failed,
        "progress_pct": round((processed / total_uploaded) * 100.0, 2) if total_uploaded else 0.0,
        "avg_latency_ms": round(float(avg_latency), 3) if avg_latency else 0.0,
        "total_processing_time_ms": round(float(total_elapsed_ms), 2),
        "class_distribution": [{"name": k, "count": counts_map[k]} for k in WAFER_CLASSES],
        "mode_breakdown": {"fpga_pynq_z2": fpga_count, "software_mock": mock_count},
        "fpga_status": inference_runner.check_fpga_health(),
        "active_job": job_scheduler.serialize_job(active_job) if active_job else None,
    }


@app.get("/api/datasets")
def list_datasets(db: Session = Depends(get_db)):
    return dataset_intake.list_datasets(db)


@app.post("/api/datasets", status_code=201)
def create_dataset(payload: DatasetCreate, db: Session = Depends(get_db)):
    return dataset_intake.create_dataset(db, payload.name, payload.description)


@app.delete("/api/datasets/{dataset_id}")
def delete_dataset(dataset_id: int, db: Session = Depends(get_db)):
    try:
        return dataset_intake.delete_dataset(db, dataset_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.post("/api/datasets/{dataset_id}/upload-chunk")
def upload_chunk(
    dataset_id: int,
    files: List[UploadFile] = File(...),
    labels_json: Optional[str] = Form(default=None),
    db: Session = Depends(get_db),
):
    try:
        return dataset_intake.ingest_upload_files(db, dataset_id, files, labels_json)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))
    except Exception as exc:
        raise HTTPException(status_code=500, detail=f"Upload failed: {exc}")


@app.post("/api/datasets/{dataset_id}/complete-upload")
def complete_upload(dataset_id: int, db: Session = Depends(get_db)):
    try:
        return dataset_intake.complete_upload(db, dataset_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.post("/api/datasets/{dataset_id}/reset")
def reset_dataset_processing(dataset_id: int, db: Session = Depends(get_db)):
    try:
        return dataset_intake.reset_processing(db, dataset_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.get("/api/datasets/{dataset_id}/images")
def list_dataset_images(
    dataset_id: int,
    page: int = Query(1, ge=1),
    page_size: int = Query(50, ge=1, le=200),
    status: Optional[str] = None,
    predicted_class: Optional[str] = None,
    search: Optional[str] = None,
    db: Session = Depends(get_db),
):
    q = db.query(WaferImage).filter(WaferImage.dataset_id == dataset_id)
    if status:
        q = q.filter(WaferImage.status == status)
    if predicted_class:
        q = q.filter(WaferImage.predicted_class == predicted_class)
    if search:
        q = q.filter(WaferImage.filename.ilike(f"%{search}%"))

    total = q.count()
    items = q.order_by(WaferImage.id.desc()).offset((page - 1) * page_size).limit(page_size).all()
    return {
        "total": total,
        "page": page,
        "page_size": page_size,
        "items": [
            {
                "id": img.id,
                "dataset_id": img.dataset_id,
                "filename": img.filename,
                "status": img.status,
                "predicted_class": img.predicted_class,
                "ground_truth_label": img.ground_truth_label,
                "confidence_score": img.confidence_score,
                "inference_latency_ms": img.inference_latency_ms,
                "inference_mode": img.inference_mode,
                "error_message": img.error_message,
                "processed_at": img.processed_at.isoformat() if img.processed_at else None,
            }
            for img in items
        ],
    }


@app.get("/api/images/{image_id}")
def get_image_detail(image_id: int, db: Session = Depends(get_db)):
    img = db.query(WaferImage).filter(WaferImage.id == image_id).first()
    if not img:
        raise HTTPException(status_code=404, detail="Image not found")
    return {
        "id": img.id,
        "dataset_id": img.dataset_id,
        "filename": img.filename,
        "format": img.format,
        "file_size_bytes": img.file_size_bytes,
        "status": img.status,
        "predicted_class": img.predicted_class,
        "ground_truth_label": img.ground_truth_label,
        "confidence_score": img.confidence_score,
        "inference_latency_ms": img.inference_latency_ms,
        "inference_mode": img.inference_mode,
        "error_message": img.error_message,
        "job_id": img.job_id,
        "created_at": img.created_at.isoformat() if img.created_at else None,
        "processed_at": img.processed_at.isoformat() if img.processed_at else None,
    }


@app.get("/api/images/{image_id}/raw")
def get_image_raw(image_id: int, db: Session = Depends(get_db)):
    img = db.query(WaferImage).filter(WaferImage.id == image_id).first()
    if not img:
        raise HTTPException(status_code=404, detail="Image not found")
    data = dataset_intake.read_image_bytes(img.object_key)
    if img.format == "npy":
        png_bytes = dataset_intake.render_npy_preview_png(data)
        return Response(content=png_bytes, media_type="image/png")
    media_type = f"image/{'jpeg' if img.format in {'jpg', 'jpeg'} else img.format}"
    return Response(content=data, media_type=media_type)


@app.get("/api/jobs")
def list_jobs(dataset_id: Optional[int] = None, db: Session = Depends(get_db)):
    return job_scheduler.list_jobs(db, dataset_id)


@app.post("/api/jobs", status_code=201)
def create_job(payload: JobCreate, db: Session = Depends(get_db)):
    try:
        return job_scheduler.create_and_start(
            db,
            dataset_id=payload.dataset_id,
            inference_mode=payload.inference_mode,
            batch_size=payload.batch_size,
            max_images=payload.max_images,
            image_ids=payload.image_ids,
        )
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))
    except ConnectionError as exc:
        raise HTTPException(status_code=503, detail=str(exc))
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))


@app.post("/api/jobs/{job_id}/pause")
def pause_job(job_id: int, db: Session = Depends(get_db)):
    try:
        return job_scheduler.pause(db, job_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.post("/api/jobs/{job_id}/resume")
def resume_job(job_id: int, db: Session = Depends(get_db)):
    try:
        return job_scheduler.resume(db, job_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.post("/api/jobs/{job_id}/cancel")
def cancel_job(job_id: int, db: Session = Depends(get_db)):
    try:
        return job_scheduler.cancel(db, job_id)
    except LookupError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.get("/api/events")
async def sse_events(request: Request):
    queue = job_scheduler.broadcaster.subscribe()

    async def event_stream():
        try:
            yield f"data: {json.dumps({'type': 'connected'})}\n\n"
            while not job_scheduler.broadcaster.is_closing:
                if await request.is_disconnected():
                    break
                try:
                    msg = await asyncio.wait_for(queue.get(), timeout=2.0)
                    if msg is None:
                        break
                    yield f"data: {json.dumps(msg)}\n\n"
                except asyncio.TimeoutError:
                    yield ": keepalive\n\n"
        finally:
            job_scheduler.broadcaster.unsubscribe(queue)

    return StreamingResponse(
        event_stream(),
        media_type="text/event-stream",
        headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"},
    )
