"use client";

import { useState } from "react";
import { Cpu, Pause, Play, Square, FlaskConical } from "lucide-react";
import { platformClient } from "../lib/platformClient";
import type { Dataset, FPGAStatus, InferenceJob } from "../types";

export function InferencePage({
  datasets,
  jobs,
  fpgaStatus,
  onRefresh,
}: {
  datasets: Dataset[];
  jobs: InferenceJob[];
  fpgaStatus: FPGAStatus | null;
  onRefresh: () => void;
}) {
  const [datasetId, setDatasetId] = useState<number | null>(datasets[0]?.id ?? null);
  const [mode, setMode] = useState<"software_mock" | "fpga_pynq_z2">("software_mock");
  const [batchSize, setBatchSize] = useState(64);
  const [maxImages, setMaxImages] = useState<string>("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const selectedId = datasetId ?? datasets[0]?.id ?? null;

  async function handleStart(e: React.FormEvent) {
    e.preventDefault();
    if (!selectedId) {
      setError("Please select a dataset first.");
      return;
    }
    setSubmitting(true);
    setError(null);
    try {
      await platformClient.createJob({
        dataset_id: selectedId,
        inference_mode: mode,
        batch_size: batchSize,
        max_images: maxImages.trim() ? Number(maxImages) : undefined,
      });
      onRefresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setSubmitting(false);
    }
  }

  return (
    <div className="space-y-6">
      {error && (
        <div className="rounded-lg border border-rose-500/40 bg-rose-950/40 px-4 py-3 text-sm text-rose-200">
          {error}
        </div>
      )}

      {/* Launch Job Card */}
      <form
        onSubmit={handleStart}
        className="rounded-xl border border-slate-800 bg-slate-900/70 p-5 space-y-4"
      >
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h3 className="text-base font-semibold text-slate-100">Start Batch Inference Job</h3>
          <span
            className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-medium ${
              fpgaStatus?.connected
                ? "bg-emerald-500/20 text-emerald-300"
                : "bg-slate-800 text-slate-300"
            }`}
          >
            <Cpu className="h-3.5 w-3.5" />
            {fpgaStatus?.connected ? "PYNQ-Z2 Online" : "PYNQ-Z2 Offline"}
          </span>
        </div>

        <div className="grid grid-cols-1 gap-4 md:grid-cols-4">
          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">Dataset</label>
            <select
              value={selectedId ?? ""}
              onChange={(e) => setDatasetId(Number(e.target.value))}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
            >
              {datasets.map((d) => (
                <option key={d.id} value={d.id}>
                  #{d.id} — {d.name} ({d.total_images - d.processed_images} pending)
                </option>
              ))}
            </select>
          </div>

          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">Execution Target</label>
            <select
              value={mode}
              onChange={(e) => setMode(e.target.value as "software_mock" | "fpga_pynq_z2")}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
            >
              <option value="software_mock">Software Mock Test (Phase 2)</option>
              <option value="fpga_pynq_z2">PYNQ-Z2 FPGA Bridge (Hardware)</option>
            </select>
          </div>

          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">Batch Size</label>
            <input
              type="number"
              min={1}
              max={2048}
              value={batchSize}
              onChange={(e) => setBatchSize(Number(e.target.value))}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
            />
          </div>

          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">
              Subset Limit (optional)
            </label>
            <input
              type="number"
              min={1}
              placeholder="All pending"
              value={maxImages}
              onChange={(e) => setMaxImages(e.target.value)}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
            />
          </div>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3 pt-1">
          <div className="flex items-center gap-2 text-xs text-slate-400">
            <FlaskConical className="h-4 w-4 text-amber-400" />
            {mode === "software_mock"
              ? "Software Mock Test runs on CPU and is explicitly tagged as mock in all results."
              : "Streams 48×48 batches to the PYNQ-Z2 Python bridge over AXI DMA."}
          </div>
          <button
            type="submit"
            disabled={submitting || !selectedId}
            className="inline-flex items-center gap-2 rounded-lg bg-indigo-600 px-4 py-2 text-sm font-medium text-white hover:bg-indigo-500 disabled:opacity-50"
          >
            <Play className="h-4 w-4" />
            {submitting ? "Starting..." : "Start Inference"}
          </button>
        </div>
      </form>

      {/* Jobs Table */}
      <div className="rounded-xl border border-slate-800 bg-slate-900/70 overflow-hidden">
        <div className="border-b border-slate-800 px-5 py-3.5">
          <h3 className="text-base font-semibold text-slate-100">Inference Jobs Queue</h3>
        </div>
        <div className="divide-y divide-slate-800">
          {jobs.length === 0 ? (
            <div className="p-8 text-center text-sm text-slate-500">
              No inference jobs have been started yet.
            </div>
          ) : (
            jobs.map((job) => {
              const pct =
                job.total_target > 0
                  ? Math.round((job.processed_count / job.total_target) * 100)
                  : 0;
              return (
                <div key={job.id} className="p-5 space-y-3">
                  <div className="flex flex-wrap items-center justify-between gap-3">
                    <div className="flex items-center gap-3">
                      <span className="font-mono text-sm font-semibold text-slate-100">
                        Job #{job.id}
                      </span>
                      <span className="rounded-full bg-slate-800 px-2.5 py-0.5 text-xs text-slate-200">
                        {job.status}
                      </span>
                      <span
                        className={`rounded-full px-2.5 py-0.5 text-xs font-medium ${
                          job.inference_mode === "fpga_pynq_z2"
                            ? "bg-emerald-500/20 text-emerald-300"
                            : "bg-amber-500/20 text-amber-300"
                        }`}
                      >
                        {job.inference_mode === "fpga_pynq_z2" ? "FPGA PYNQ-Z2" : "Software Mock"}
                      </span>
                      <span className="text-xs text-slate-400">
                        Dataset #{job.dataset_id} · Batch {job.batch_size}
                      </span>
                    </div>

                    <div className="flex items-center gap-2">
                      {job.status === "running" && (
                        <button
                          type="button"
                          onClick={async () => {
                            await platformClient.pauseJob(job.id);
                            onRefresh();
                          }}
                          className="inline-flex items-center gap-1 rounded-md border border-slate-700 px-2.5 py-1 text-xs text-slate-200 hover:bg-slate-800"
                        >
                          <Pause className="h-3.5 w-3.5" />
                          Pause
                        </button>
                      )}
                      {job.status === "paused" && (
                        <button
                          type="button"
                          onClick={async () => {
                            await platformClient.resumeJob(job.id);
                            onRefresh();
                          }}
                          className="inline-flex items-center gap-1 rounded-md border border-sky-500/50 px-2.5 py-1 text-xs text-sky-300 hover:bg-sky-950/40"
                        >
                          <Play className="h-3.5 w-3.5" />
                          Resume
                        </button>
                      )}
                      {(job.status === "running" || job.status === "paused" || job.status === "queued") && (
                        <button
                          type="button"
                          onClick={async () => {
                            await platformClient.cancelJob(job.id);
                            onRefresh();
                          }}
                          className="inline-flex items-center gap-1 rounded-md border border-rose-500/40 px-2.5 py-1 text-xs text-rose-300 hover:bg-rose-950/40"
                        >
                          <Square className="h-3.5 w-3.5" />
                          Cancel
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="h-2 w-full overflow-hidden rounded-full bg-slate-800">
                    <div
                      className="h-full bg-indigo-500 transition-all duration-300"
                      style={{ width: `${pct}%` }}
                    />
                  </div>

                  <div className="flex flex-wrap items-center justify-between text-xs text-slate-400">
                    <span>
                      {job.processed_count.toLocaleString()} / {job.total_target.toLocaleString()} ({pct}%) ·
                      Success: {job.success_count.toLocaleString()} · Failed: {job.failed_count.toLocaleString()}
                    </span>
                    <span>
                      Avg latency: {job.avg_latency_ms.toFixed(2)} ms
                      {job.current_filename ? ` · Current: ${job.current_filename}` : ""}
                    </span>
                  </div>
                </div>
              );
            })
          )}
        </div>
      </div>
    </div>
  );
}
