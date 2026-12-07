"use client";

import { useState } from "react";
import { ChevronDown, Cpu, FlaskConical, ListChecks, Pause, Play, Square } from "lucide-react";
import { platformClient } from "../lib/platformClient";
import type { Dataset, FPGAStatus, InferenceJob } from "../types";
import { EmptyState, ErrorBanner, ModeBadge, ProgressBar, StatusPill } from "./ui";

type Mode = "software_mock" | "fpga_pynq_z2";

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
  const [mode, setMode] = useState<Mode>("software_mock");
  const [batchSize, setBatchSize] = useState(64);
  const [maxImages, setMaxImages] = useState<string>("");
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const selectedId = datasetId ?? datasets[0]?.id ?? null;
  const selectedDataset = datasets.find((d) => d.id === selectedId) ?? null;
  const pending = selectedDataset ? selectedDataset.total_images - selectedDataset.processed_images : 0;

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

  async function jobAction(fn: () => Promise<unknown>) {
    setError(null);
    try {
      await fn();
      onRefresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
  }

  const activeCount = jobs.filter((j) => j.status === "running" || j.status === "paused" || j.status === "queued").length;

  return (
    <div className="min-h-0 flex-1 space-y-6 overflow-y-auto pr-1">
      {error && <ErrorBanner message={error} onDismiss={() => setError(null)} />}

      {/* Launch job */}
      <form onSubmit={handleStart} className="panel">
        <div className="panel-header">
          <h2 className="panel-title">Start batch inference</h2>
          <span
            className={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-2xs font-semibold ring-1 ring-inset ${
              fpgaStatus?.connected
                ? "bg-hw-500/10 text-hw-700 ring-hw-400/25"
                : "bg-slate-900/[0.04] text-slate-600 ring-slate-900/10"
            }`}
          >
            <Cpu className="h-3.5 w-3.5" />
            {fpgaStatus?.connected ? "PYNQ-Z2 online" : "PYNQ-Z2 offline"}
          </span>
        </div>

        <div className="grid grid-cols-1 gap-6 p-5 lg:grid-cols-2">
          {/* Execution target */}
          <fieldset>
            <legend className="field-label">Execution target</legend>
            <div className="grid grid-cols-1 gap-3 sm:grid-cols-2" role="radiogroup">
              <TargetOption
                selected={mode === "software_mock"}
                onSelect={() => setMode("software_mock")}
                icon={<FlaskConical className="h-4 w-4" />}
                tone="mock"
                title="Software mock test"
                detail="Runs on CPU; every result is tagged as mock."
              />
              <TargetOption
                selected={mode === "fpga_pynq_z2"}
                onSelect={() => setMode("fpga_pynq_z2")}
                icon={<Cpu className="h-4 w-4" />}
                tone="hw"
                title="PYNQ-Z2 FPGA bridge"
                detail={
                  fpgaStatus?.connected
                    ? `Streams 48×48 batches over AXI DMA · ${fpgaStatus.clock_mhz} MHz`
                    : "Bridge currently offline"
                }
              />
            </div>
          </fieldset>

          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <div className="sm:col-span-2">
              <label htmlFor="job-dataset" className="field-label">
                Dataset
              </label>
              <div className="relative">
                <select
                  id="job-dataset"
                  value={selectedId ?? ""}
                  onChange={(e) => setDatasetId(Number(e.target.value))}
                  className="h-10 w-full appearance-none rounded-xl border border-slate-300 bg-gradient-to-b from-white to-slate-100 pl-3.5 pr-9 text-sm font-medium text-slate-800 shadow-[0_1px_2px_rgba(15,23,42,0.08),inset_0_1px_0_rgba(255,255,255,0.95)] transition hover:border-slate-400 focus:border-accent-500 focus:outline-none focus:ring-2 focus:ring-accent-500/20"
                >
                  {datasets.length === 0 && <option value="">No datasets yet</option>}
                  {datasets.map((d) => (
                    <option key={d.id} value={d.id}>
                      #{d.id} — {d.name} ({d.total_images - d.processed_images} pending)
                    </option>
                  ))}
                </select>
                <ChevronDown className="pointer-events-none absolute right-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-500" />
              </div>
            </div>
            <div>
              <label htmlFor="job-batch" className="field-label">
                Batch size
              </label>
              <input
                id="job-batch"
                type="number"
                min={1}
                max={2048}
                value={batchSize}
                onChange={(e) => setBatchSize(Number(e.target.value))}
                className="field font-mono"
              />
            </div>
            <div>
              <label htmlFor="job-limit" className="field-label">
                Subset limit <span className="text-slate-400">(optional)</span>
              </label>
              <input
                id="job-limit"
                type="number"
                min={1}
                placeholder="All pending"
                value={maxImages}
                onChange={(e) => setMaxImages(e.target.value)}
                className="field font-mono"
              />
            </div>
          </div>
        </div>

        <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slate-900/[0.06] px-5 py-3.5">
          <div className="text-xs text-slate-600">
            {selectedDataset ? (
              <>
                Will classify{" "}
                <span className="font-mono text-slate-800">
                  {(maxImages.trim() ? Math.min(Number(maxImages) || 0, pending) : pending).toLocaleString()}
                </span>{" "}
                pending images from <span className="text-slate-800">{selectedDataset.name}</span> on{" "}
                <span className={mode === "fpga_pynq_z2" ? "text-hw-700" : "text-mock-700"}>
                  {mode === "fpga_pynq_z2" ? "FPGA hardware" : "software mock"}
                </span>
                .
              </>
            ) : (
              "Create a dataset on the Datasets page first."
            )}
          </div>
          <button type="submit" disabled={submitting || !selectedId} className="btn-primary">
            <Play className="h-4 w-4" />
            {submitting ? "Starting…" : "Start inference"}
          </button>
        </div>
      </form>

      {/* Jobs queue */}
      <section className="panel overflow-hidden">
        <div className="panel-header">
          <h2 className="panel-title">Job queue</h2>
          <span className="font-mono text-xs text-slate-500">
            {jobs.length} total · {activeCount} active
          </span>
        </div>
        {jobs.length === 0 ? (
          <EmptyState
            icon={<ListChecks className="h-5 w-5" />}
            title="No inference jobs yet"
            hint="Jobs you start above appear here with live progress streamed from the backend."
          />
        ) : (
          <ul className="divide-y divide-slate-900/[0.05]">
            {jobs.map((job) => {
              const pct = job.total_target > 0 ? Math.round((job.processed_count / job.total_target) * 100) : 0;
              const live = job.status === "running" || job.status === "paused" || job.status === "queued";
              return (
                <li key={job.id} className={`space-y-3 px-5 py-4 ${live ? "bg-accent-500/[0.03]" : ""}`}>
                  <div className="flex flex-wrap items-center justify-between gap-3">
                    <div className="flex flex-wrap items-center gap-2.5">
                      <span className="font-mono text-sm font-semibold text-slate-900">Job #{job.id}</span>
                      <StatusPill status={job.status} />
                      <ModeBadge mode={job.inference_mode} />
                      <span className="text-xs text-slate-500">
                        Dataset #{job.dataset_id} · batch {job.batch_size}
                      </span>
                    </div>

                    <div className="flex items-center gap-2">
                      {job.status === "running" && (
                        <button
                          type="button"
                          onClick={() => jobAction(() => platformClient.pauseJob(job.id))}
                          className="btn-secondary btn-sm"
                        >
                          <Pause className="h-3.5 w-3.5" />
                          Pause
                        </button>
                      )}
                      {job.status === "paused" && (
                        <button
                          type="button"
                          onClick={() => jobAction(() => platformClient.resumeJob(job.id))}
                          className="btn-secondary btn-sm border-accent-500/40 text-accent-700"
                        >
                          <Play className="h-3.5 w-3.5" />
                          Resume
                        </button>
                      )}
                      {live && (
                        <button
                          type="button"
                          onClick={() => jobAction(() => platformClient.cancelJob(job.id))}
                          className="btn-danger btn-sm"
                        >
                          <Square className="h-3.5 w-3.5" />
                          Cancel
                        </button>
                      )}
                    </div>
                  </div>

                  <div className="flex items-center gap-3">
                    <div className="flex-1">
                      <ProgressBar
                        value={pct}
                        tone={job.status === "completed" ? "hw" : job.status === "paused" ? "mock" : "accent"}
                      />
                    </div>
                    <span className="w-10 text-right font-mono text-xs text-slate-700">{pct}%</span>
                  </div>

                  <dl className="grid grid-cols-2 gap-x-6 gap-y-1 text-xs sm:grid-cols-5">
                    <JobStat label="Processed" value={`${job.processed_count.toLocaleString()} / ${job.total_target.toLocaleString()}`} />
                    <JobStat label="Success" value={job.success_count.toLocaleString()} tone="text-hw-700" />
                    <JobStat
                      label="Failed"
                      value={job.failed_count.toLocaleString()}
                      tone={job.failed_count > 0 ? "text-rose-700" : undefined}
                    />
                    <JobStat label="Avg latency" value={`${job.avg_latency_ms.toFixed(2)} ms`} />
                    <JobStat label="Current" value={job.current_filename ?? "—"} truncate />
                  </dl>
                </li>
              );
            })}
          </ul>
        )}
      </section>
    </div>
  );
}

function TargetOption({
  selected,
  onSelect,
  icon,
  tone,
  title,
  detail,
}: {
  selected: boolean;
  onSelect: () => void;
  icon: React.ReactNode;
  tone: "hw" | "mock";
  title: string;
  detail: string;
}) {
  const ring =
    tone === "hw"
      ? "border-hw-400/60 bg-hw-500/[0.08]"
      : "border-mock-400/60 bg-mock-500/[0.08]";
  const iconTone = tone === "hw" ? "bg-hw-500/15 text-hw-700" : "bg-mock-500/15 text-mock-700";
  return (
    <button
      type="button"
      role="radio"
      aria-checked={selected}
      onClick={onSelect}
      className={`flex items-start gap-3 rounded-lg border p-3 text-left transition focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-accent-400/60 ${
        selected ? ring : "border-slate-900/[0.08] bg-white/40 hover:border-slate-900/20"
      }`}
    >
      <span className={`mt-0.5 flex h-7 w-7 shrink-0 items-center justify-center rounded-md ${iconTone}`}>{icon}</span>
      <span className="min-w-0">
        <span className="flex items-center gap-2 text-sm font-medium text-slate-900">
          {title}
          <span
            className={`h-3 w-3 rounded-full border ${
              selected ? "border-4 border-accent-500 bg-white" : "border-slate-600"
            }`}
          />
        </span>
        <span className="mt-0.5 block text-xs text-slate-600">{detail}</span>
      </span>
    </button>
  );
}

function JobStat({
  label,
  value,
  tone,
  truncate = false,
}: {
  label: string;
  value: string;
  tone?: string;
  truncate?: boolean;
}) {
  return (
    <div className="min-w-0">
      <dt className="text-2xs text-slate-500">{label}</dt>
      <dd className={`font-mono ${tone ?? "text-slate-700"} ${truncate ? "truncate" : ""}`} title={truncate ? value : undefined}>
        {value}
      </dd>
    </div>
  );
}
