# Platform Domain Context

This document defines the canonical domain vocabulary and architectural seams for the **FPGA CNN Accelerator** web platform (`platform/`).

## Domain Vocabulary
- **Wafer Dataset**: A named collection of wafer map images (100 to 100,000+ images) stored in object storage with metadata tracked in SQL.
- **Wafer Image**: A single wafer map file (`.png`, `.jpg`, `.jpeg`, `.bmp`, `.tif`, `.tiff`, `.webp`, `.npy`) preprocessed to `48×48` grayscale `uint8` before inference.
- **Ground-Truth Label**: Optional dataset-provided label, kept strictly separate from model predictions.
- **Defect Classes (9)**: `None`, `Center`, `Edge-Loc`, `Edge-Ring`, `Loc`, `Scratch`, `Random`, `Donut`, `Near-full`.
- **Inference Job**: A resumable, cancellable batch execution over pending images in a Wafer Dataset.
- **Execution Mode**: Explicitly distinguishes `software_mock` (CPU heuristic test mode) from `fpga_pynq_z2` (real PYNQ-Z2 hardware bridge).

## Deep Modules & Seams
1. **Wafer Dataset Intake (`backend/app/dataset_intake.py`)**: Owns dataset lifecycle, chunked ingestion, format validation, object-storage adapters (`local`, `s3`), counter invariants, reset, and deletion.
2. **Accelerator Inference Runner (`backend/app/inference_runner.py`)**: Owns `48×48` preprocessing, retry/backoff, health gating, and the `AcceleratorAdapter` seam (`SoftwareMockAdapter`, `PynqBridgeAdapter`).
3. **Batch Job Scheduler (`backend/app/job_scheduler.py`)**: Owns job queueing, pause/resume/cancel state transitions, startup recovery of interrupted jobs, and SSE event broadcasting.
4. **Frontend Platform Client (`frontend/src/lib/platformClient.ts`)**: Owns concurrent chunked uploads, SSE live-sync, and typed API requests.
