#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND_DIR="$ROOT_DIR/platform/backend"
FRONTEND_DIR="$ROOT_DIR/platform/frontend"

export WAFER_FPGA_BRIDGE_URL="${WAFER_FPGA_BRIDGE_URL:-http://192.168.2.99:9000}"

find_free_port() {
  local port=$1
  while lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; do
    port=$((port + 1))
  done
  echo "$port"
}

BACKEND_PORT="$(find_free_port 8000)"
FRONTEND_PORT="$(find_free_port 3000)"
export NEXT_PUBLIC_BACKEND_URL="http://127.0.0.1:$BACKEND_PORT"

if [ ! -d "$BACKEND_DIR/.venv" ]; then
  echo "[setup] Creating Python venv and installing backend dependencies..."
  python3 -m venv "$BACKEND_DIR/.venv"
  "$BACKEND_DIR/.venv/bin/pip" install -r "$BACKEND_DIR/requirements.txt"
fi

if [ ! -d "$FRONTEND_DIR/node_modules" ]; then
  echo "[setup] Installing Next.js frontend dependencies..."
  (cd "$FRONTEND_DIR" && npm install)
fi

echo "[start] Starting FastAPI backend on http://localhost:$BACKEND_PORT (FPGA bridge: $WAFER_FPGA_BRIDGE_URL)"
(cd "$BACKEND_DIR" && .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port "$BACKEND_PORT" --reload --timeout-graceful-shutdown 1) &
BACKEND_PID=$!

echo "[start] Starting Next.js dashboard on http://localhost:$FRONTEND_PORT"
(cd "$FRONTEND_DIR" && npx next dev -p "$FRONTEND_PORT") &
FRONTEND_PID=$!

cleanup() {
  echo ""
  echo "[stop] Shutting down backend and frontend..."
  kill "$BACKEND_PID" "$FRONTEND_PID" 2>/dev/null || true
}
trap cleanup INT TERM EXIT

wait
