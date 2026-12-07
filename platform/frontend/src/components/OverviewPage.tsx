"use client";

import {
  Activity,
  CheckCircle2,
  Clock,
  Cpu,
  Database,
  Layers,
  AlertTriangle,
  Gauge,
} from "lucide-react";
import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
  CartesianGrid,
  Cell,
} from "recharts";
import type { DashboardSummary } from "../types";

const CLASS_COLORS = [
  "#64748b",
  "#38bdf8",
  "#818cf8",
  "#a78bfa",
  "#f472b6",
  "#fb7185",
  "#fb923c",
  "#facc15",
  "#ef4444",
];

function formatDuration(ms: number): string {
  if (ms < 1000) return `${ms.toFixed(0)} ms`;
  const s = ms / 1000;
  if (s < 60) return `${s.toFixed(2)} s`;
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${m}m ${rem.toFixed(1)}s`;
}

export function OverviewPage({ summary }: { summary: DashboardSummary | null }) {
  if (!summary) {
    return (
      <div className="rounded-xl border border-slate-800 bg-slate-900/60 p-8 text-center text-slate-400">
        Loading dashboard telemetry...
      </div>
    );
  }

  const fpga = summary.fpga_status;
  const hasMockOnly =
    summary.mode_breakdown.software_mock > 0 && summary.mode_breakdown.fpga_pynq_z2 === 0;

  return (
    <div className="space-y-6">
      {/* Mode / Hardware Transparency Banner (Rule 8) */}
      <div
        className={`flex flex-wrap items-center justify-between gap-4 rounded-xl border p-4 ${
          fpga.connected
            ? "border-emerald-500/40 bg-emerald-950/30"
            : "border-amber-500/40 bg-amber-950/25"
        }`}
      >
        <div className="flex items-center gap-3">
          <Cpu className={`h-5 w-5 ${fpga.connected ? "text-emerald-400" : "text-amber-400"}`} />
          <div>
            <div className="text-sm font-semibold text-slate-100">
              {fpga.connected
                ? `PYNQ-Z2 FPGA Connected (${fpga.board} @ ${fpga.clock_mhz} MHz)`
                : `PYNQ-Z2 FPGA Bridge Offline (${fpga.bridge_url})`}
            </div>
            <div className="text-xs text-slate-300">
              {hasMockOnly
                ? "Current results were generated using Software Mock Test Mode (not real FPGA hardware)."
                : `Hardware FPGA predictions: ${summary.mode_breakdown.fpga_pynq_z2.toLocaleString()} | Software Mock predictions: ${summary.mode_breakdown.software_mock.toLocaleString()}`}
            </div>
          </div>
        </div>
        <span
          className={`rounded-full px-3 py-1 text-xs font-medium ${
            fpga.connected
              ? "bg-emerald-500/20 text-emerald-300"
              : "bg-amber-500/20 text-amber-300"
          }`}
        >
          {fpga.connected ? (fpga.bitstream_loaded ? "Bitstream Loaded" : "Bridge Ready") : "Mock Fallback Available"}
        </span>
      </div>

      {/* KPI Grid */}
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <KpiCard
          icon={<Database className="h-5 w-5 text-sky-400" />}
          label="Total Images Uploaded"
          value={summary.total_uploaded.toLocaleString()}
          sub={`${summary.pending_processing.toLocaleString()} pending`}
        />
        <KpiCard
          icon={<Layers className="h-5 w-5 text-indigo-400" />}
          label="Total Images Processed"
          value={summary.total_processed.toLocaleString()}
          sub={`${summary.progress_pct}% complete`}
        />
        <KpiCard
          icon={<CheckCircle2 className="h-5 w-5 text-emerald-400" />}
          label="Successful / Failed"
          value={`${summary.successful_inferences.toLocaleString()} / ${summary.failed_inferences.toLocaleString()}`}
          sub="Inference outcomes"
        />
        <KpiCard
          icon={<Gauge className="h-5 w-5 text-amber-400" />}
          label="Avg Inference Latency"
          value={`${summary.avg_latency_ms.toFixed(2)} ms`}
          sub={`Total time: ${formatDuration(summary.total_processing_time_ms)}`}
        />
      </div>

      {/* Processing Progress */}
      <div className="rounded-xl border border-slate-800 bg-slate-900/70 p-5">
        <div className="mb-2 flex items-center justify-between text-sm">
          <span className="flex items-center gap-2 font-medium text-slate-200">
            <Activity className="h-4 w-4 text-sky-400" />
            Overall Processing Progress
          </span>
          <span className="font-mono text-slate-300">
            {summary.total_processed.toLocaleString()} / {summary.total_uploaded.toLocaleString()} ({summary.progress_pct}%)
          </span>
        </div>
        <div className="h-3 w-full overflow-hidden rounded-full bg-slate-800">
          <div
            className="h-full rounded-full bg-gradient-to-r from-sky-500 to-indigo-500 transition-all duration-300"
            style={{ width: `${Math.min(100, summary.progress_pct)}%` }}
          />
        </div>
        {summary.active_job && (
          <div className="mt-3 flex flex-wrap items-center gap-4 text-xs text-slate-400">
            <span className="flex items-center gap-1">
              <Clock className="h-3.5 w-3.5 text-sky-400" />
              Active Job #{summary.active_job.id} ({summary.active_job.status.toUpperCase()})
            </span>
            <span>Mode: {summary.active_job.inference_mode}</span>
            {summary.active_job.current_filename && (
              <span className="truncate max-w-xs">Current: {summary.active_job.current_filename}</span>
            )}
          </div>
        )}
      </div>

      {/* Class Distribution Chart */}
      <div className="rounded-xl border border-slate-800 bg-slate-900/70 p-5">
        <div className="mb-4 flex items-center justify-between">
          <div>
            <h3 className="text-base font-semibold text-slate-100">9-Class Wafer Defect Distribution</h3>
            <p className="text-xs text-slate-400">WM-811K 48×48 grayscale quantized CNN output classes</p>
          </div>
          {summary.failed_inferences > 0 && (
            <span className="flex items-center gap-1.5 rounded-md bg-rose-500/15 px-2.5 py-1 text-xs text-rose-300">
              <AlertTriangle className="h-3.5 w-3.5" />
              {summary.failed_inferences} failed/unclassified
            </span>
          )}
        </div>
        <div className="h-72 w-full">
          <ResponsiveContainer width="100%" height="100%">
            <BarChart data={summary.class_distribution} margin={{ top: 10, right: 16, left: 0, bottom: 10 }}>
              <CartesianGrid strokeDasharray="3 3" stroke="#1e293b" />
              <XAxis dataKey="name" stroke="#94a3b8" fontSize={12} />
              <YAxis stroke="#94a3b8" fontSize={12} allowDecimals={false} />
              <Tooltip
                contentStyle={{
                  backgroundColor: "#0f172a",
                  borderColor: "#334155",
                  borderRadius: "8px",
                  color: "#f1f5f9",
                }}
              />
              <Bar dataKey="count" radius={[6, 6, 0, 0]}>
                {summary.class_distribution.map((_, idx) => (
                  <Cell key={idx} fill={CLASS_COLORS[idx % CLASS_COLORS.length]} />
                ))}
              </Bar>
            </BarChart>
          </ResponsiveContainer>
        </div>
      </div>
    </div>
  );
}

function KpiCard({
  icon,
  label,
  value,
  sub,
}: {
  icon: React.ReactNode;
  label: string;
  value: string;
  sub: string;
}) {
  return (
    <div className="rounded-xl border border-slate-800/90 bg-slate-900/75 p-4 shadow-sm backdrop-blur">
      <div className="flex items-center justify-between">
        <span className="text-xs font-medium uppercase tracking-wider text-slate-400">{label}</span>
        {icon}
      </div>
      <div className="mt-2 text-2xl font-bold tracking-tight text-slate-100 tabular-nums">{value}</div>
      <div className="mt-1 text-xs text-slate-400">{sub}</div>
    </div>
  );
}
