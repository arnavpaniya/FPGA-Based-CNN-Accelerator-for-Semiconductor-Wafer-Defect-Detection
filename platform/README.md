# FPGA Wafer Defect Detection Web Platform

End-to-end web dashboard, scalable chunked-upload backend, and PYNQ-Z2 FPGA bridge for the custom 48×48 9-class Wafer CNN Accelerator.

## Directory Structure
- `backend/` — FastAPI server, SQLAlchemy metadata models (PostgreSQL / SQLite), object-storage abstraction (Local / S3-MinIO), 48×48 preprocessing, batch worker, and SSE live updates.
- `frontend/` — Next.js (App Router) + Tailwind CSS + Recharts dashboard (Overview, Datasets with 100k+ chunked upload, Inference Control, Results & Image Inspection).
- `fpga_bridge/` — Separate Python service that runs on the PYNQ-Z2 ARM Linux board (`AXI DMA` + `Overlay` interface).
- `docker-compose.yml` — Optional PostgreSQL + MinIO (S3) + Redis stack for production 100k+ scale.

## Quick Local Start (Phase 1 & 2)

### 1. Backend
```bash
cd platform/backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --reload --port 8000 --timeout-graceful-shutdown 1
```

### 2. Frontend
```bash
cd platform/frontend
npm install
npm run dev
```
Open `http://localhost:3000`.

### 3. Connect Real PYNQ-Z2 Hardware (Phase 3 & 4)
See [`fpga_bridge/README.md`](fpga_bridge/README.md) to run `bridge_server.py` on the PYNQ-Z2 board, then set:
```bash
export WAFER_FPGA_BRIDGE_URL=http://<PYNQ_BOARD_IP>:9000
```
