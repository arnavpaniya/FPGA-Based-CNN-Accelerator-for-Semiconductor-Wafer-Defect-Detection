from datetime import datetime, timezone
from sqlalchemy import (
    Column,
    Integer,
    String,
    Float,
    DateTime,
    ForeignKey,
    Index,
    Text,
    create_engine,
)
from sqlalchemy.orm import declarative_base, relationship, sessionmaker

from .config import settings

Base = declarative_base()


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class Dataset(Base):
    __tablename__ = "datasets"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(255), nullable=False)
    description = Column(Text, default="")
    status = Column(String(32), default="uploading", index=True)  # uploading | ready | processing | completed
    total_images = Column(Integer, default=0)
    processed_images = Column(Integer, default=0)
    failed_images = Column(Integer, default=0)
    storage_bytes = Column(Integer, default=0)
    created_at = Column(DateTime(timezone=True), default=utcnow)
    updated_at = Column(DateTime(timezone=True), default=utcnow, onupdate=utcnow)

    images = relationship("WaferImage", back_populates="dataset", cascade="all, delete-orphan")
    jobs = relationship("InferenceJob", back_populates="dataset", cascade="all, delete-orphan")


class WaferImage(Base):
    __tablename__ = "wafer_images"

    id = Column(Integer, primary_key=True, index=True)
    dataset_id = Column(Integer, ForeignKey("datasets.id", ondelete="CASCADE"), nullable=False, index=True)
    filename = Column(String(512), nullable=False)
    object_key = Column(String(1024), nullable=False, unique=True)
    file_size_bytes = Column(Integer, default=0)
    format = Column(String(16), default="png")

    # Ground-truth label from dataset (kept strictly separate from FPGA predictions)
    ground_truth_label = Column(String(64), nullable=True, index=True)

    # Inference state & results
    status = Column(String(32), default="pending", index=True)  # pending | processing | success | failed | unclassified
    predicted_class = Column(String(64), nullable=True, index=True)
    confidence_score = Column(Float, nullable=True)
    inference_latency_ms = Column(Float, nullable=True)
    inference_mode = Column(String(32), nullable=True)  # "fpga_pynq_z2" | "software_mock"
    error_message = Column(Text, nullable=True)
    job_id = Column(Integer, ForeignKey("inference_jobs.id", ondelete="SET NULL"), nullable=True, index=True)

    created_at = Column(DateTime(timezone=True), default=utcnow)
    processed_at = Column(DateTime(timezone=True), nullable=True)

    dataset = relationship("Dataset", back_populates="images")

    __table_args__ = (
        Index("ix_wafer_images_dataset_status", "dataset_id", "status"),
        Index("ix_wafer_images_dataset_pred", "dataset_id", "predicted_class"),
    )


class InferenceJob(Base):
    __tablename__ = "inference_jobs"

    id = Column(Integer, primary_key=True, index=True)
    dataset_id = Column(Integer, ForeignKey("datasets.id", ondelete="CASCADE"), nullable=False, index=True)
    status = Column(String(32), default="queued", index=True)  # queued | running | paused | completed | cancelled | failed
    inference_mode = Column(String(32), default="software_mock")  # "software_mock" | "fpga_pynq_z2"
    batch_size = Column(Integer, default=64)
    total_target = Column(Integer, default=0)
    processed_count = Column(Integer, default=0)
    success_count = Column(Integer, default=0)
    failed_count = Column(Integer, default=0)
    current_image_id = Column(Integer, nullable=True)
    current_filename = Column(String(512), nullable=True)
    avg_latency_ms = Column(Float, default=0.0)
    total_elapsed_ms = Column(Float, default=0.0)
    subset_filter = Column(Text, nullable=True)  # JSON string for optional subset selection
    error_message = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=utcnow)
    started_at = Column(DateTime(timezone=True), nullable=True)
    completed_at = Column(DateTime(timezone=True), nullable=True)

    dataset = relationship("Dataset", back_populates="jobs")


connect_args = {"check_same_thread": False} if settings.database_url.startswith("sqlite") else {}
engine = create_engine(settings.database_url, connect_args=connect_args, pool_pre_ping=True)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


def init_db() -> None:
    Base.metadata.create_all(bind=engine)


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
