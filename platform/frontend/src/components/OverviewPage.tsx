"use client";

import {
  Activity,
  AlertTriangle,
  CheckCircle2,
  Cpu,
  Database,
  FlaskConical,
  Gauge,
  Layers,
  PlayCircle,
} from "lucide-react";
import type { DashboardSummary } from "../types";
import { CLASS_DESCRIPTIONS, classColor, formatDuration, isWaferClass } from "../lib/waferClasses";
import { ModeBadge, ProgressBar, StatusPill, WaferGlyph } from "./ui";

type NavTarget = "overview" | "datasets" | "inference" | "results";

export function OverviewPage({
  summary,
  onNavigate,
}: {
  summary: DashboardSummary | null;
  onNavigate?: (tab: NavTarget) => void;
}) {
  if (!summary) {
    return (
      <div className="space-y-6" aria-busy="true">
        <div className="panel h-16 animate-pulse" />
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
          {[0, 1, 2, 3].map((i) => (
            <div key={i} className="panel h-28 animate-pulse" />
          ))}
        </div>
        <div className="panel flex h-72 items-center justify-center text-sm text-slate-500">
          Loading dashboard telemetry…
        </div>
      </div>
    );
  }

  const fpga = summary.fpga_status;
  const { fpga_pynq_z2: hwCount, software_mock: mockCount } = summary.mode_breakdown;
  const hasMockOnly = mockCount > 0 && hwCount === 0;
  const modeTotal = hwCount + mockCount;
  const outcomes = summary.successful_inferences + summary.failed_inferences;
  const successRate = outcomes > 0 ? (summary.successful_inferences / outcomes) * 100 : null;
  const throughput = summary.avg_latency_ms > 0 ? 1000 / summary.avg_latency_ms : null;
  const classTotal = summary.class_distribution.reduce((acc, c) => acc + c.count, 0);
  const maxClass = Math.max(1, ...summary.class_distribution.map((c) => c.count));
  const job = summary.active_job;
  const jobPct = job && job.total_target > 0 ? (job.processed_count / job.total_target) * 100 : 0;

  return (
    <div className="flex h-full min-h-0 flex-col gap-4">
      {/* Hardware transparency banner: always say where results came from */}
      <div
        className={`panel flex shrink-0 flex-wrap items-center justify-between gap-4 rounded-2xl px-4 py-2.5 ${
          fpga.connected ? "border-hw-500/40" : "border-mock-500/50"
        }`}
      >
        <div className="flex items-center gap-3">
          <div
            className={`flex h-8 w-8 items-center justify-center rounded-lg ${
              fpga.connected ? "bg-hw-500/15 text-hw-700" : "bg-mock-500/15 text-mock-700"
            }`}
          >
            {fpga.connected ? <Cpu className="h-4 w-4" /> : <FlaskConical className="h-4 w-4" />}
          </div>
          <div>
            <div className="text-sm font-medium text-slate-900">
              {fpga.connected
                ? `PYNQ-Z2 connected · ${fpga.board} @ ${fpga.clock_mhz} MHz`
                : `PYNQ-Z2 bridge offline · ${fpga.bridge_url}`}
            </div>
            <div className="text-xs text-slate-600">
              {hasMockOnly
                ? "Current results were generated in Software Mock Test Mode, not on FPGA hardware."
                : `Hardware FPGA predictions: ${hwCount.toLocaleString()} · Software mock predictions: ${mockCount.toLocaleString()}`}
            </div>
          </div>
        </div>
        <span
          className={`rounded-full px-2.5 py-1 text-2xs font-semibold uppercase tracking-wider ${
            fpga.connected ? "bg-hw-500/15 text-hw-700" : "bg-mock-500/15 text-mock-700"
          }`}
        >
          {fpga.connected ? (fpga.bitstream_loaded ? "Bitstream loaded" : "Bridge ready") : "Mock fallback available"}
        </span>
      </div>

      {/* KPIs */}
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <KpiCard
          icon={<Database className="h-4 w-4" />}
          label="Images uploaded"
          value={summary.total_uploaded.toLocaleString()}
          foot={
            <span>
              <span className="text-slate-700">{summary.pending_processing.toLocaleString()}</span> pending
            </span>
          }
        />
        <KpiCard
          icon={<Layers className="h-4 w-4" />}
          label="Images processed"
          value={summary.total_processed.toLocaleString()}
          foot={
            <div className="flex items-center gap-2">
              <div className="flex-1">
                <ProgressBar size="sm" value={summary.progress_pct} />
              </div>
              <span className="font-mono text-slate-700">{summary.progress_pct}%</span>
            </div>
          }
        />
        <KpiCard
          icon={<CheckCircle2 className="h-4 w-4" />}
          label="Successful / failed"
          value={
            <>
              {summary.successful_inferences.toLocaleString()}
              <span className="text-slate-400"> / </span>
              <span className={summary.failed_inferences > 0 ? "text-rose-700" : ""}>
                {summary.failed_inferences.toLocaleString()}
              </span>
            </>
          }
          foot={
            successRate != null ? (
              <span>
                <span className="text-hw-700">{successRate.toFixed(1)}%</span> success rate
              </span>
            ) : (
              "No inference outcomes yet"
            )
          }
        />
        <KpiCard
          icon={<Gauge className="h-4 w-4" />}
          label="Avg inference latency"
          value={
            <>
              {summary.avg_latency_ms.toFixed(2)}
              <span className="ml-1 text-base font-medium text-slate-500">ms</span>
            </>
          }
          foot={
            <span>
              {throughput != null ? `≈ ${Math.round(throughput).toLocaleString()} img/s · ` : ""}
              total {formatDuration(summary.total_processing_time_ms)}
            </span>
          }
        />
      </div>

      <div className="grid min-h-0 flex-1 grid-cols-1 gap-5 xl:grid-cols-3">
        {/* Class distribution */}
        <section className="panel flex min-h-0 flex-col xl:col-span-2">
          <div className="panel-header shrink-0">
            <div>
              <h2 className="panel-title">Defect class distribution</h2>
              <p className="text-xs text-slate-500">WM-811K · 48×48 grayscale · quantized CNN output</p>
            </div>
            {summary.failed_inferences > 0 ? (
              <span className="inline-flex items-center gap-1.5 rounded-md bg-rose-500/10 px-2 py-1 text-2xs font-medium text-rose-700">
                <AlertTriangle className="h-3.5 w-3.5" />
                {summary.failed_inferences.toLocaleString()} failed / unclassified
              </span>
            ) : (
              <span className="font-mono text-xs text-slate-500">{classTotal.toLocaleString()} classified</span>
            )}
          </div>
          <ul className="min-h-0 flex-1 divide-y divide-slate-900/[0.04] overflow-y-auto px-5 py-2">
            {summary.class_distribution.map((cls) => {
              const pct = classTotal > 0 ? (cls.count / classTotal) * 100 : 0;
              const color = classColor(cls.name);
              return (
                <li key={cls.name} className="grid grid-cols-[minmax(0,11rem)_1fr_auto] items-center gap-4 py-2">
                  <div className="flex min-w-0 items-center gap-2.5">
                    <WaferGlyph name={cls.name} size={22} />
                    <div className="min-w-0">
                      <div className="truncate text-sm text-slate-800">{cls.name}</div>
                      <div className="truncate text-2xs text-slate-500">
                        {isWaferClass(cls.name) ? CLASS_DESCRIPTIONS[cls.name] : ""}
                      </div>
                    </div>
                  </div>
                  <div className="h-2 overflow-hidden rounded-full bg-slate-900/[0.04]">
                    <div
                      className="h-full rounded-full transition-all duration-500"
                      style={{ width: `${(cls.count / maxClass) * 100}%`, backgroundColor: color }}
                    />
                  </div>
                  <div className="w-24 text-right font-mono text-xs tabular-nums">
                    <span className="text-slate-800">{cls.count.toLocaleString()}</span>
                    <span className="ml-2 text-slate-500">{pct.toFixed(1)}%</span>
                  </div>
                </li>
              );
            })}
          </ul>
        </section>

        <div className="flex min-h-0 flex-col gap-5 overflow-y-auto">
          {/* Active job */}
          <section className="panel">
            <div className="panel-header">
              <h2 className="panel-title flex items-center gap-2">
                <Activity className="h-4 w-4 text-accent-600" />
                Active job
              </h2>
              {job && <StatusPill status={job.status} />}
            </div>
            {job ? (
              <div className="space-y-3 p-5">
                <div className="flex items-baseline justify-between">
                  <span className="font-mono text-sm text-slate-900">Job #{job.id}</span>
                  <ModeBadge mode={job.inference_mode} />
                </div>
                <ProgressBar value={jobPct} />
                <div className="flex justify-between font-mono text-xs text-slate-600">
                  <span>
                    {job.processed_count.toLocaleString()} / {job.total_target.toLocaleString()}
                  </span>
                  <span>{jobPct.toFixed(0)}%</span>
                </div>
                {job.current_filename && (
                  <div className="truncate rounded-md bg-white/70 px-2.5 py-1.5 font-mono text-2xs text-slate-600">
                    → {job.current_filename}
                  </div>
                )}
              </div>
            ) : (
              <div className="space-y-3 p-5 text-sm text-slate-600">
                <p>No job is running. Queue a batch to classify pending wafers.</p>
                {onNavigate && (
                  <button type="button" onClick={() => onNavigate("inference")} className="btn-secondary btn-sm">
                    <PlayCircle className="h-3.5 w-3.5 text-accent-600" />
                    Go to inference
                  </button>
                )}
              </div>
            )}
          </section>

          {/* Execution mix */}
          <section className="panel">
            <div className="panel-header">
              <h2 className="panel-title">Execution target mix</h2>
              <span className="font-mono text-xs text-slate-500">{modeTotal.toLocaleString()} preds</span>
            </div>
            <div className="space-y-4 p-5">
              <div className="flex h-2.5 overflow-hidden rounded-full bg-slate-900/[0.05]">
                {modeTotal > 0 && (
                  <>
                    <div className="h-full bg-hw-400" style={{ width: `${(hwCount / modeTotal) * 100}%` }} />
                    <div className="h-full bg-mock-400" style={{ width: `${(mockCount / modeTotal) * 100}%` }} />
                  </>
                )}
              </div>
              <dl className="grid grid-cols-2 gap-3">
                <MixStat color="bg-hw-400" label="FPGA PYNQ-Z2" value={hwCount} total={modeTotal} />
                <MixStat color="bg-mock-400" label="Software mock" value={mockCount} total={modeTotal} />
              </dl>
            </div>
          </section>
        </div>
      </div>
    </div>
  );
}

function KpiCard({
  icon,
  label,
  value,
  foot,
}: {
  icon: React.ReactNode;
  label: string;
  value: React.ReactNode;
  foot: React.ReactNode;
}) {
  return (
    <div className="panel p-4">
      <div className="flex items-center justify-between">
        <span className="eyebrow">{label}</span>
        <span className="flex h-7 w-7 items-center justify-center rounded-md bg-accent-500/10 text-accent-600">{icon}</span>
      </div>
      <div className="mt-2 font-mono text-[1.75rem] font-semibold leading-tight tracking-tight text-slate-900 tabular-nums">
        {value}
      </div>
      <div className="mt-2 text-xs text-slate-500">{foot}</div>
    </div>
  );
}

function MixStat({ color, label, value, total }: { color: string; label: string; value: number; total: number }) {
  return (
    <div>
      <dt className="flex items-center gap-1.5 text-2xs text-slate-500">
        <span className={`h-2 w-2 rounded-sm ${color}`} />
        {label}
      </dt>
      <dd className="mt-0.5 font-mono text-sm text-slate-800">
        {value.toLocaleString()}
        <span className="ml-1.5 text-xs text-slate-500">
          {total > 0 ? `${((value / total) * 100).toFixed(0)}%` : "—"}
        </span>
      </dd>
    </div>
  );
}
