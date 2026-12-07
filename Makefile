.PHONY: sim sim-input-memory sim-compute sim-post-processing start start-board backend frontend test build clean

# --- RTL simulation (Icarus Verilog) ---
sim: sim-input-memory sim-compute sim-post-processing

sim-input-memory:
	./hw/input_memory/run_tests.sh

sim-compute:
	./hw/compute/run_tests.sh

sim-post-processing:
	./hw/post_processing/run_tests.sh

# --- Web platform ---

start:
	./platform/start.sh

start-board:
	./platform/start.sh --board

backend:
	cd platform/backend && .venv/bin/uvicorn app.main:app --reload --port 8000 --timeout-graceful-shutdown 1

frontend:
	cd platform/frontend && npm run dev

test:
	cd platform/backend && .venv/bin/python -m pytest -v tests/test_api.py

build:
	cd platform/frontend && npm run build

clean:
	rm -rf platform/frontend/.next platform/frontend/dist platform/backend/.pytest_cache
	find . -name ".DS_Store" -delete
