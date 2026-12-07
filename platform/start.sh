#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND_DIR="$ROOT_DIR/platform/backend"
FRONTEND_DIR="$ROOT_DIR/platform/frontend"

# Mode selection:
#   ./platform/start.sh                  -> software-only mode (no PYNQ-Z2 board required)
#   ./platform/start.sh --board          -> connect to PYNQ-Z2 at 192.168.2.99:9000
#   ./platform/start.sh --board 10.0.0.5 -> connect to PYNQ-Z2 at custom IP:9000
if [ "${1:-}" = "--board" ]; then
  BOARD_IP="${2:-192.168.2.99}"
  export WAFER_FPGA_BRIDGE_URL="http://${BOARD_IP}:9000"
else
  export WAFER_FPGA_BRIDGE_URL="${WAFER_FPGA_BRIDGE_URL:-}"
fi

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

if [ -n "$WAFER_FPGA_BRIDGE_URL" ]; then
  echo "[mode] Hardware mode — PYNQ-Z2 bridge: $WAFER_FPGA_BRIDGE_URL"
else
  echo "[mode] Software-only mode (no board attached — zero timeout)"
fi

echo "[start] FastAPI backend  -> http://localhost:$BACKEND_PORT"
(cd "$BACKEND_DIR" && .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port "$BACKEND_PORT" --reload --timeout-graceful-shutdown 1) &
BACKEND_PID=$!

echo "[start] Next.js dashboard -> http://localhost:$FRONTEND_PORT"
(cd "$FRONTEND_DIR" && npx next dev -p "$FRONTEND_PORT") &
FRONTEND_PID=$!

cleanup() {
  echo ""
  echo "[stop] Shutting down backend and frontend..."
  kill "$BACKEND_PID" "$FRONTEND_PID" 2>/dev/null || true
}
trap cleanup INT TERM EXIT

wait
