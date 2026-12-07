"use client";

import { AlertTriangle, X } from "lucide-react";
import { classColor, isWaferClass } from "../lib/waferClasses";
import type { InferenceJob } from "../types";

/* ---------- Wafer map glyph: a tiny schematic of each defect pattern ---------- */

export function WaferGlyph({
  name,
  size = 20,
  className = "",
}: {
  name: string | null | undefined;
  size?: number;
  className?: string;
}) {
  const c = classColor(name);
  const k = isWaferClass(name) ? name : null;
  return (
    <svg
      viewBox="0 0 24 24"
      width={size}
      height={size}
      aria-hidden="true"
      className={`shrink-0 ${className}`}
    >
      <circle cx="12" cy="12" r="10.5" fill="#e2e8f0" stroke={c} strokeOpacity={0.9} strokeWidth="1" />
      <path d="M10 1.7 L12 3.2 L14 1.7" fill="none" stroke={c} strokeOpacity={0.4} strokeWidth="0.8" />
      {k === "Center" && <circle cx="12" cy="12" r="3.4" fill={c} />}
      {k === "Edge-Loc" && (
        <path d="M18.6 5.4 A9.6 9.6 0 0 1 21.4 12 L17.6 12 A5.8 5.8 0 0 0 16 8 Z" fill={c} />
      )}
      {k === "Edge-Ring" && <circle cx="12" cy="12" r="9" fill="none" stroke={c} strokeWidth="2.2" />}
      {k === "Loc" && <circle cx="8" cy="14.5" r="2.6" fill={c} />}
      {k === "Scratch" && (
        <path d="M6 17.5 L17.5 6.5" stroke={c} strokeWidth="1.8" strokeLinecap="round" />
      )}
      {k === "Random" && (
        <g fill={c}>
          <circle cx="7" cy="9" r="1" />
          <circle cx="13" cy="6.5" r="1" />
          <circle cx="16.5" cy="12" r="1" />
          <circle cx="9.5" cy="15.5" r="1" />
          <circle cx="14" cy="17" r="1" />
          <circle cx="11" cy="11" r="1" />
          <circle cx="6" cy="13.5" r="1" />
        </g>
      )}
      {k === "Donut" && <circle cx="12" cy="12" r="5.5" fill="none" stroke={c} strokeWidth="2.4" />}
      {k === "Near-full" && <circle cx="12" cy="12" r="8.6" fill={c} fillOpacity={0.85} />}
    </svg>
  );
}

export function ClassBadge({ name, fallback }: { name: string | null; fallback?: string }) {
  if (!name) {
    return (
      <span className="inline-flex items-center rounded-md bg-slate-900/[0.06] px-1.5 py-0.5 text-2xs font-medium capitalize text-slate-600">
        {fallback ?? "—"}
      </span>
    );
  }
  const c = classColor(name);
  return (
    <span
      className="inline-flex items-center gap-1 rounded-md px-1.5 py-0.5 text-2xs font-semibold"
      style={{ backgroundColor: `${c}2b`, color: "#1e293b" }}
    >
      <WaferGlyph name={name} size={12} />
      {name}
    </span>
  );
}

/* ---------- Status & mode ---------- */

const STATUS_STYLES: Record<string, string> = {
  queued: "bg-slate-500/15 text-slate-700 ring-slate-400/20",
  running: "bg-accent-500/15 text-accent-700 ring-accent-400/30",
  processing: "bg-accent-500/15 text-accent-700 ring-accent-400/30",
  paused: "bg-mock-500/15 text-mock-700 ring-mock-400/25",
  completed: "bg-hw-500/15 text-hw-700 ring-hw-400/25",
  success: "bg-hw-500/15 text-hw-700 ring-hw-400/25",
  ready: "bg-hw-500/15 text-hw-700 ring-hw-400/25",
  cancelled: "bg-slate-500/15 text-slate-600 ring-slate-400/20",
  failed: "bg-rose-500/15 text-rose-700 ring-rose-400/25",
  unclassified: "bg-rose-500/10 text-rose-700 ring-rose-400/20",
  pending: "bg-slate-500/15 text-slate-600 ring-slate-400/20",
};

export function StatusPill({ status }: { status: string }) {
  const live = status === "running" || status === "processing";
  return (
    <span
      className={`inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-2xs font-semibold capitalize ring-1 ring-inset ${
        STATUS_STYLES[status] ?? "bg-slate-500/15 text-slate-700 ring-slate-400/20"
      }`}
    >
      {live && <span className="h-1.5 w-1.5 animate-pulse rounded-full bg-current" />}
      {status}
    </span>
  );
}

export function ModeBadge({ mode }: { mode: InferenceJob["inference_mode"] | null }) {
  if (!mode) return <span className="text-slate-500">—</span>;
  const hw = mode === "fpga_pynq_z2";
  return (
    <span
      className={`inline-flex items-center gap-1 rounded-md px-1.5 py-0.5 text-2xs font-semibold ${
        hw ? "bg-hw-500/15 text-hw-700" : "bg-mock-500/15 text-mock-700"
      }`}
    >
      {hw ? "FPGA · PYNQ-Z2" : "Software mock"}
    </span>
  );
}

/* ---------- Data display ---------- */

export function ProgressBar({
  value,
  tone = "accent",
  size = "md",
}: {
  value: number;
  tone?: "accent" | "hw" | "mock";
  size?: "sm" | "md";
}) {
  const fill = {
    accent: "bg-gradient-to-r from-accent-600 to-accent-400",
    hw: "bg-hw-400",
    mock: "bg-mock-400",
  }[tone];
  return (
    <div
      className={`w-full overflow-hidden rounded-full bg-slate-900/[0.06] ${size === "sm" ? "h-1.5" : "h-2"}`}
      role="progressbar"
      aria-valuenow={Math.round(value)}
      aria-valuemin={0}
      aria-valuemax={100}
    >
      <div
        className={`h-full rounded-full transition-all duration-500 ${fill}`}
        style={{ width: `${Math.max(0, Math.min(100, value))}%` }}
      />
    </div>
  );
}

export function EmptyState({
  icon,
  title,
  hint,
}: {
  icon: React.ReactNode;
  title: string;
  hint?: string;
}) {
  return (
    <div className="flex flex-col items-center justify-center gap-2 px-6 py-12 text-center">
      <div className="flex h-10 w-10 items-center justify-center rounded-full bg-slate-900/[0.05] text-slate-500">
        {icon}
      </div>
      <div className="text-sm font-medium text-slate-700">{title}</div>
      {hint && <div className="max-w-sm text-xs text-slate-500">{hint}</div>}
    </div>
  );
}

export function ErrorBanner({ message, onDismiss }: { message: string; onDismiss: () => void }) {
  return (
    <div className="flex items-start gap-3 rounded-lg border border-rose-500/30 bg-rose-50 px-4 py-3 text-sm text-rose-800">
      <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-rose-600" />
      <span className="flex-1">{message}</span>
      <button
        type="button"
        onClick={onDismiss}
        aria-label="Dismiss error"
        className="rounded p-0.5 text-rose-500 hover:bg-rose-500/10 hover:text-rose-800"
      >
        <X className="h-4 w-4" />
      </button>
    </div>
  );
}
