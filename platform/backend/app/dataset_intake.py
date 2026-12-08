import io
import json
import shutil
import uuid
from pathlib import Path
from typing import BinaryIO, Callable, Dict, Iterable, List, Optional, Tuple
import numpy as np
from PIL import Image
from sqlalchemy import func
from sqlalchemy.orm import Session

from .config import ALLOWED_EXTENSIONS, WAFER_CLASSES, settings
from .models import Dataset, WaferImage

_CLASS_LOOKUP = {c.lower(): c for c in WAFER_CLASSES}


class StorageAdapter:
    """Internal seam for storing raw wafer images outside PostgreSQL/SQLite."""

    def __init__(self) -> None:
        self.backend = settings.storage_backend
        self.root = Path(settings.local_storage_dir).resolve()
        self.root.mkdir(parents=True, exist_ok=True)
        self._s3 = None
        if self.backend == "s3":
            import boto3

            self._s3 = boto3.client(
                "s3",
                endpoint_url=settings.s3_endpoint_url or None,
                aws_access_key_id=settings.s3_access_key or None,
                aws_secret_access_key=settings.s3_secret_key or None,
            )

    def put_bytes(self, object_key: str, data: bytes) -> int:
        if self.backend == "s3" and self._s3 is not None:
            self._s3.put_object(Bucket=settings.s3_bucket, Key=object_key, Body=data)
            return len(data)
        target = self._resolve_local(object_key)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        return len(data)

    def put_stream(self, object_key: str, file_obj: BinaryIO, chunk_size: int = 4 * 1024 * 1024) -> int:
        """Stream a file-like object to storage without loading the entire payload into RAM."""
        if hasattr(file_obj, "seek"):
            file_obj.seek(0)
        if self.backend == "s3" and self._s3 is not None:
            self._s3.upload_fileobj(file_obj, settings.s3_bucket, object_key)
            return file_obj.tell() if hasattr(file_obj, "tell") else 0
        target = self._resolve_local(object_key)
        target.parent.mkdir(parents=True, exist_ok=True)
        written = 0
        with target.open("wb") as out:
            while True:
                buf = file_obj.read(chunk_size)
                if not buf:
                    break
                out.write(buf)
                written += len(buf)
        return written

    def get_bytes(self, object_key: str) -> bytes:
        if self.backend == "s3" and self._s3 is not None:
            resp = self._s3.get_object(Bucket=settings.s3_bucket, Key=object_key)
            return resp["Body"].read()
        return self._resolve_local(object_key).read_bytes()

    def delete_prefix(self, prefix: str) -> None:
        if self.backend == "s3" and self._s3 is not None:
            paginator = self._s3.get_paginator("list_objects_v2")
            for page in paginator.paginate(Bucket=settings.s3_bucket, Prefix=prefix):
                objs = [{"Key": o["Key"]} for o in page.get("Contents", [])]
                if objs:
                    self._s3.delete_objects(Bucket=settings.s3_bucket, Delete={"Objects": objs})
            return
        target_dir = self._resolve_local(prefix)
        if target_dir.exists() and target_dir.is_dir():
            shutil.rmtree(target_dir, ignore_errors=True)

    def _resolve_local(self, object_key: str) -> Path:
        candidate = (self.root / object_key).resolve()
        if not str(candidate).startswith(str(self.root)):
            raise ValueError(f"Invalid object_key escapes storage root: {object_key}")
        return candidate


class DatasetIntake:
    """Deep module owning Wafer Dataset lifecycle, chunked ingestion, storage, and counter invariants."""

    def __init__(self, storage: Optional[StorageAdapter] = None) -> None:
        self.storage = storage or StorageAdapter()

    @staticmethod
    def validate_extension(filename: str) -> str:
        ext = Path(filename).suffix.lower()
        if ext not in ALLOWED_EXTENSIONS:
            raise ValueError(f"Unsupported image format '{ext}' for {filename}")
        return ext.lstrip(".")

    @staticmethod
    def infer_ground_truth_from_path(filepath: str) -> Optional[str]:
        """Extract WM-811K ground-truth class from parent folder name (e.g. 'Center/wafer_1.png')."""
        parts = Path(filepath).parts[:-1]
        for part in reversed(parts):
            matched = _CLASS_LOOKUP.get(part.strip().lower())
            if matched:
                return matched
        return None

    @staticmethod
    def render_npy_preview_png(raw_bytes: bytes) -> bytes:
        """Render a WM-811K .npy wafer map ({0,1,2} or uint8) to a PNG for browser inspection."""
        arr = np.load(io.BytesIO(raw_bytes), allow_pickle=False)
        if arr.ndim == 3:
            arr = arr[:, :, 0]
        if arr.max() <= 2:
            # Map WM-811K categorical states: 0=background(0), 1=normal die(110), 2=defect die(255)
            vis = np.zeros(arr.shape, dtype=np.uint8)
            vis[arr == 1] = 110
            vis[arr >= 2] = 255
        else:
            vis = arr.astype(np.uint8)
        buf = io.BytesIO()
        Image.fromarray(vis).save(buf, format="PNG")
        return buf.getvalue()

    @staticmethod
    def serialize_dataset(d: Dataset) -> dict:
        return {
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

    def list_datasets(self, db: Session) -> List[dict]:
        rows = db.query(Dataset).order_by(Dataset.created_at.desc()).all()
        return [self.serialize_dataset(d) for d in rows]

    def create_dataset(self, db: Session, name: str, description: str = "") -> dict:
        ds = Dataset(name=name.strip(), description=description.strip(), status="uploading")
        db.add(ds)
        db.commit()
        db.refresh(ds)
        return self.serialize_dataset(ds)

    def ingest_chunk(
        self,
        db: Session,
        dataset_id: int,
        files: List[Tuple[str, bytes]],
        labels_json: Optional[str] = None,
    ) -> dict:
        return self._ingest_entries(
            db,
            dataset_id,
            [(fname, (lambda data: lambda key: self.storage.put_bytes(key, data))(raw)) for fname, raw in files],
            labels_json,
        )

    def ingest_upload_files(
        self,
        db: Session,
        dataset_id: int,
        files: Iterable,
        labels_json: Optional[str] = None,
    ) -> dict:
        return self._ingest_entries(
            db,
            dataset_id,
            [
                (f.filename or "", (lambda file_obj: lambda key: self.storage.put_stream(key, file_obj))(f.file))
                for f in files
            ],
            labels_json,
        )

    def _ingest_entries(
        self,
        db: Session,
        dataset_id: int,
        entries: List[Tuple[str, Callable[[str], int]]],
        labels_json: Optional[str] = None,
    ) -> dict:
        ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
        if not ds:
            raise LookupError("Dataset not found")

        ground_truth_map: Dict[str, str] = {}
        if labels_json:
            try:
                ground_truth_map = json.loads(labels_json)
            except json.JSONDecodeError:
                ground_truth_map = {}

        accepted = 0
        rejected = []
        added_bytes = 0
        records: List[WaferImage] = []

        for fname, writer in entries:
            safe_name = fname or f"wafer_{uuid.uuid4().hex[:8]}.png"
            try:
                ext = self.validate_extension(safe_name)
            except ValueError as exc:
                rejected.append({"filename": safe_name, "reason": str(exc)})
                continue

            sanitized = safe_name.replace("/", "_").replace("\\", "_")
            key = f"datasets/{dataset_id}/{uuid.uuid4().hex}_{sanitized}"
            size = writer(key)
            added_bytes += size
            accepted += 1
            gt_label = ground_truth_map.get(safe_name) or self.infer_ground_truth_from_path(safe_name)
            records.append(
                WaferImage(
                    dataset_id=dataset_id,
                    filename=safe_name,
                    object_key=key,
                    file_size_bytes=size,
                    format=ext,
                    ground_truth_label=gt_label,
                    status="pending",
                )
            )

        if records:
            db.bulk_save_objects(records)
            db.flush()
            # Recompute totals from wafer_images to avoid lost-update races across concurrent upload chunks
            total_count, total_bytes = (
                db.query(
                    func.count(WaferImage.id),
                    func.coalesce(func.sum(WaferImage.file_size_bytes), 0),
                )
                .filter(WaferImage.dataset_id == dataset_id)
                .one()
            )
            ds.total_images = int(total_count)
            ds.storage_bytes = int(total_bytes)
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

    def complete_upload(self, db: Session, dataset_id: int) -> dict:
        ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
        if not ds:
            raise LookupError("Dataset not found")
        total_count, total_bytes = (
            db.query(
                func.count(WaferImage.id),
                func.coalesce(func.sum(WaferImage.file_size_bytes), 0),
            )
            .filter(WaferImage.dataset_id == dataset_id)
            .one()
        )
        ds.total_images = int(total_count)
        ds.storage_bytes = int(total_bytes)
        ds.status = "ready" if ds.total_images > 0 else "uploading"
        db.commit()
        return {"dataset_id": ds.id, "status": ds.status, "total_images": ds.total_images}

    def reset_processing(self, db: Session, dataset_id: int) -> dict:
        ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
        if not ds:
            raise LookupError("Dataset not found")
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

    def delete_dataset(self, db: Session, dataset_id: int) -> dict:
        ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
        if not ds:
            raise LookupError("Dataset not found")
        self.storage.delete_prefix(f"datasets/{dataset_id}")
        db.delete(ds)
        db.commit()
        return {"deleted": True, "dataset_id": dataset_id}

    def sync_counters(self, db: Session, dataset_id: int, mark_completed_if_done: bool = False) -> None:
        ds = db.query(Dataset).filter(Dataset.id == dataset_id).first()
        if not ds:
            return
        ds.processed_images = (
            db.query(func.count(WaferImage.id))
            .filter(WaferImage.dataset_id == dataset_id, WaferImage.status != "pending")
            .scalar()
            or 0
        )
        ds.failed_images = (
            db.query(func.count(WaferImage.id))
            .filter(WaferImage.dataset_id == dataset_id, WaferImage.status == "failed")
            .scalar()
            or 0
        )
        if mark_completed_if_done:
            pending_left = (
                db.query(func.count(WaferImage.id))
                .filter(WaferImage.dataset_id == dataset_id, WaferImage.status == "pending")
                .scalar()
                or 0
            )
            ds.status = "completed" if pending_left == 0 else "ready"

    def read_image_bytes(self, object_key: str) -> bytes:
        return self.storage.get_bytes(object_key)


dataset_intake = DatasetIntake()
