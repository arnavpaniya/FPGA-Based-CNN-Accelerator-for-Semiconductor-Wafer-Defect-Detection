"use client";

import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { AlertTriangle, Check, ChevronDown, X } from "lucide-react";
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

export interface SelectOption {
  value: string;
  label: string;
}

export function SelectField({
  id,
  value,
  options,
  onChange,
  placeholder = "Select…",
  ariaLabel,
  className = "w-full",
  size = "md",
}: {
  id?: string;
  value: string;
  options: SelectOption[];
  onChange: (value: string) => void;
  placeholder?: string;
  ariaLabel?: string;
  className?: string;
  size?: "sm" | "md";
}) {
  const [open, setOpen] = useState(false);
  const [coords, setCoords] = useState<{ top: number; left: number; width: number }>({
    top: 0,
    left: 0,
    width: 200,
  });
  const btnRef = useRef<HTMLButtonElement>(null);
  const menuRef = useRef<HTMLDivElement>(null);

  const selected = options.find((o) => o.value === value);

  useEffect(() => {
    if (!open) return;
    const updatePos = () => {
      if (!btnRef.current) return;
      const rect = btnRef.current.getBoundingClientRect();
      setCoords({ top: rect.bottom + 6, left: rect.left, width: rect.width });
    };
    updatePos();

    const onDown = (e: MouseEvent) => {
      const target = e.target as Node;
      if (btnRef.current?.contains(target) || menuRef.current?.contains(target)) return;
      setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("mousedown", onDown);
    window.addEventListener("keydown", onKey);
    window.addEventListener("resize", updatePos);
    window.addEventListener("scroll", updatePos, true);
    return () => {
      window.removeEventListener("mousedown", onDown);
      window.removeEventListener("keydown", onKey);
      window.removeEventListener("resize", updatePos);
      window.removeEventListener("scroll", updatePos, true);
    };
  }, [open]);

  const heightCls = size === "sm" ? "h-9 text-xs" : "h-10 text-sm";

  return (
    <>
      <button
        ref={btnRef}
        id={id}
        type="button"
        aria-label={ariaLabel}
        aria-expanded={open}
        onClick={() => setOpen((v) => !v)}
        className={`relative flex items-center justify-between gap-2 rounded-xl border border-slate-300 bg-gradient-to-b from-white to-slate-100 pl-3.5 pr-3 font-medium text-slate-800 shadow-[0_1px_2px_rgba(15,23,42,0.08),inset_0_1px_0_rgba(255,255,255,0.95)] transition hover:border-slate-400 focus:border-accent-500 focus:outline-none focus:ring-2 focus:ring-accent-500/20 ${heightCls} ${className}`}
      >
        <span className="truncate text-left">{selected ? selected.label : placeholder}</span>
        <ChevronDown
          className={`h-4 w-4 shrink-0 text-slate-500 transition-transform ${open ? "rotate-180" : ""}`}
        />
      </button>

      {open &&
        typeof document !== "undefined" &&
        createPortal(
          <div
            ref={menuRef}
            style={{ top: coords.top, left: coords.left, minWidth: coords.width }}
            className="fixed z-50 max-h-64 overflow-y-auto rounded-xl border border-slate-300 bg-white p-1.5 shadow-[0_14px_30px_-6px_rgba(15,23,42,0.22),inset_0_1px_0_rgba(255,255,255,0.95)]"
          >
            {options.length === 0 ? (
              <div className="px-3 py-2 text-xs text-slate-500">{placeholder}</div>
            ) : (
              options.map((opt) => {
                const isSelected = opt.value === value;
                return (
                  <button
                    key={opt.value}
                    type="button"
                    onClick={() => {
                      onChange(opt.value);
                      setOpen(false);
                    }}
                    className={`flex w-full items-center justify-between gap-2 rounded-lg px-3 py-2 text-left text-xs font-medium transition ${
                      isSelected
                        ? "bg-accent-600 text-white shadow-sm"
                        : "text-slate-700 hover:bg-slate-100"
                    }`}
                  >
                    <span className="truncate">{opt.label}</span>
                    {isSelected && <Check className="h-3.5 w-3.5 shrink-0" />}
                  </button>
                );
              })
            )}
          </div>,
          document.body
        )}
    </>
  );
}
