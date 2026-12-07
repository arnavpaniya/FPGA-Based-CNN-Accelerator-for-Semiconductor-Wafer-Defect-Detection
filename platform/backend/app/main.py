import asyncio
import json
import uuid
from contextlib import asynccontextmanager
from typing import List, Optional

from fastapi import Depends, FastAPI, File, Form, HTTPException, Query, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response, StreamingResponse
from pydantic import BaseModel, Field
from sqlalchemy import func
from sqlalchemy.orm import Session

from .config import WAFER_CLASSES, settings
from .fpga_client import FPGABridgeClient
from .models import Dataset, InferenceJob, WaferImage, get_db, init_db
from .preprocessing import validate_filename
from .storage import storage
from .worker import broadcaster, job_manager


@asynccontextmanager
async def lifespan(_app: FastAPI):
    init_db()
    broadcaster.bind_loop(asyncio.get_running_loop())
    yield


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
    return FPGABridgeClient().check_health()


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
    total_elapsed_ms = (
        job_q.with_entities(func.sum(InferenceJob.total_elapsed_ms)).scalar() or 0.0
    )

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
    active_job = job_q.filter(InferenceJob.status.in_(["running", "paused", "queued"])).order_by(InferenceJob.id.desc()).first()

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
        "fpga_status": FPGABridgeClient().check_health(),
        "active_job": job_manager._serialize_job(active_job) if active_job else None,
    }


@app.get("/api/datasets")
def list_datasets(db: Session = Depends(get_db)):
    datasets = db.query(Dataset).order_by(Dataset.created_at.desc()).all()
    return [
        {
            "id": d.id,
            "name": d.name,
            "description": d.description,
            "status": d.status,
            "total_images": d.total_images,
            "processed_images": d.processed_images,
            "failed_images": d.failed_images,
            "storage_bytes": d.storage_bytes,
            "created_at": d.created_at.isoformat() if d.created_at else None,
        }
        for d in datasets
    ]


@app.post("/api/datasets", status_code=201)
def create_dataset(payload: DatasetCreate, db: Session = Depends(get_db)):
    ds = Dataset(name=payload.name.strip(), description=payload.description.strip(), status="uploading")
    db.add(ds)
    db.commit()
    db.refresh(ds)
    return {
        "id": ds.id,
        "name": ds.name,
        "description": ds.description,
        "status": ds.status,
        "total_images": ds.total_images,
        "processed_images": ds.processed_images,
        "failed_images": ds.failed_images,
        "storage_bytes": ds.storage_bytes,
        "created_at": ds.created_at.isoformat() if ds.created_at else None,
    }


@app.delete("/api/datasets/{dataset_id}")
def delete_dataset(dataset_id: int, db: Session = Depends(get_db)):
    ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
    if not ds:
        raise HTTPException(status_code=404, detail="Dataset not found")
    storage.delete_prefix(f"datasets/{dataset_id}")
    db.delete(ds)
    db.commit()
    return {"deleted": True, "dataset_id": dataset_id}


@app.post("/api/datasets/{dataset_id}/upload-chunk")
async def upload_chunk(
    dataset_id: int,
    files: List[UploadFile] = File(...),
    labels_json: Optional[str] = Form(default=None),
    db: Session = Depends(get_db),
):
    ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
    if not ds:
        raise HTTPException(status_code=404, detail="Dataset not found")

    ground_truth_map = {}
    if labels_json:
        try:
            ground_truth_map = json.loads(labels_json)
        except json.JSONDecodeError:
            ground_truth_map = {}

    accepted = 0
    rejected = []
    added_bytes = 0
    records = []

    for f in files:
        fname = f.filename or f"wafer_{uuid.uuid4().hex[:8]}.png"
        try:
            ext = validate_filename(fname)
        except ValueError as exc:
            rejected.append({"filename": fname, "reason": str(exc)})
            continue

        raw = await f.read()
        key = f"datasets/{dataset_id}/{uuid.uuid4().hex}_{fname.replace('/', '_')}"
        size = storage.put_bytes(key, raw)
        added_bytes += size
        accepted += 1

        records.append(
            WaferImage(
                dataset_id=dataset_id,
                filename=fname,
                object_key=key,
                file_size_bytes=size,
                format=ext,
                ground_truth_label=ground_truth_map.get(fname),
                status="pending",
            )
        )

    if records:
        db.bulk_save_objects(records)
        ds.total_images += accepted
        ds.storage_bytes += added_bytes
        if ds.status == "completed":
            ds.status = "ready"
        db.commit()

    return {
        "dataset_id": dataset_id,
        "accepted": accepted,
        "rejected": rejected,
        "total_images": ds.total_images,
        "storage_bytes": ds.storage_bytes,
    }


@app.post("/api/datasets/{dataset_id}/complete-upload")
def complete_upload(dataset_id: int, db: Session = Depends(get_db)):
    ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
    if not ds:
        raise HTTPException(status_code=404, detail="Dataset not found")
    ds.status = "ready" if ds.total_images > 0 else "uploading"
    db.commit()
    return {"dataset_id": ds.id, "status": ds.status, "total_images": ds.total_images}


@app.post("/api/datasets/{dataset_id}/reset")
def reset_dataset_processing(dataset_id: int, db: Session = Depends(get_db)):
    ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
    if not ds:
        raise HTTPException(status_code=404, detail="Dataset not found")
    db.query(WaferImage).filter(WaferImage.dataset_id == dataset_id).update(
        {
            WaferImage.status: "pending",
            WaferImage.predicted_class: None,
            WaferImage.confidence_score: None,
            WaferImage.inference_latency_ms: None,
            WaferImage.inference_mode: None,
            WaferImage.error_message: None,
            WaferImage.job_id: None,
            WaferImage.processed_at: None,
        }
    )
    ds.processed_images = 0
    ds.failed_images = 0
    ds.status = "ready" if ds.total_images > 0 else "uploading"
    db.commit()
    return {"dataset_id": dataset_id, "status": ds.status}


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
    items = (
        q.order_by(WaferImage.id.desc())
        .offset((page - 1) * page_size)
        .limit(page_size)
        .all()
    )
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
    data = storage.get_bytes(img.object_key)
    media_type = f"image/{'jpeg' if img.format in {'jpg', 'jpeg'} else img.format}"
    if img.format == "npy":
        media_type = "application/octet-stream"
    return Response(content=data, media_type=media_type)


@app.get("/api/jobs")
def list_jobs(dataset_id: Optional[int] = None, db: Session = Depends(get_db)):
    q = db.query(InferenceJob)
    if dataset_id is not None:
        q = q.filter(InferenceJob.dataset_id == dataset_id)
    jobs = q.order_by(InferenceJob.id.desc()).limit(50).all()
    return [job_manager._serialize_job(j) for j in jobs]


@app.post("/api/jobs", status_code=201)
def create_job(payload: JobCreate, db: Session = Depends(get_db)):
    ds = db.query(Dataset).filter(Dataset.id == payload.dataset_id).first()
    if not ds:
        raise HTTPException(status_code=404, detail="Dataset not found")

    if payload.inference_mode == "fpga_pynq_z2":
        fpga = FPGABridgeClient().check_health()
        if not fpga["connected"]:
            raise HTTPException(
                status_code=503,
                detail=f"PYNQ-Z2 FPGA bridge is offline at {fpga['bridge_url']}. Start the board bridge or select Software Mock Test.",
            )

    pending_q = db.query(WaferImage).filter(
        WaferImage.dataset_id == payload.dataset_id,
        WaferImage.status == "pending",
    )
    if payload.image_ids:
        pending_q = pending_q.filter(WaferImage.id.in_(payload.image_ids))
    pending_count = pending_q.count()
    if pending_count == 0:
        raise HTTPException(status_code=400, detail="No pending images available for inference in this dataset")

    target = min(pending_count, payload.max_images) if payload.max_images else pending_count
    subset_json = json.dumps({"image_ids": payload.image_ids, "max_images": payload.max_images})

    job = InferenceJob(
        dataset_id=payload.dataset_id,
        status="queued",
        inference_mode=payload.inference_mode,
        batch_size=payload.batch_size,
        total_target=target,
        subset_filter=subset_json,
    )
    db.add(job)
    db.commit()
    db.refresh(job)

    job_manager.start_job(job.id)
    return job_manager._serialize_job(job)


@app.post("/api/jobs/{job_id}/pause")
def pause_job(job_id: int, db: Session = Depends(get_db)):
    job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
    if not job:
        raise HTTPException(status_code=404, detail="Job not found")
    job_manager.pause_job(job_id)
    return {"job_id": job_id, "action": "pause_requested"}


@app.post("/api/jobs/{job_id}/resume")
def resume_job(job_id: int, db: Session = Depends(get_db)):
    job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
    if not job:
        raise HTTPException(status_code=404, detail="Job not found")
    job_manager.resume_job(job_id)
    return {"job_id": job_id, "action": "resume_requested"}


@app.post("/api/jobs/{job_id}/cancel")
def cancel_job(job_id: int, db: Session = Depends(get_db)):
    job = db.query(InferenceJob).filter(InferenceJob.id == job_id).first()
    if not job:
        raise HTTPException(status_code=404, detail="Job not found")
    job_manager.cancel_job(job_id)
    return {"job_id": job_id, "action": "cancel_requested"}


@app.get("/api/events")
async def sse_events():
    queue = broadcaster.subscribe()

    async def event_stream():
        try:
            yield f"data: {json.dumps({'type': 'connected'})}\n\n"
            while True:
                try:
                    msg = await asyncio.wait_for(queue.get(), timeout=15.0)
                    yield f"data: {json.dumps(msg)}\n\n"
                except asyncio.TimeoutError:
                    yield ": keepalive\n\n"
        finally:
            broadcaster.unsubscribe(queue)

    return StreamingResponse(event_stream(), media_type="text/event-stream")
