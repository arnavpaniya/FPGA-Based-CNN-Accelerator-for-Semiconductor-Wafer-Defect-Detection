"use client";

import { useEffect, useState } from "react";
import { ChevronDown, ChevronLeft, ChevronRight, ImageOff, Search, X } from "lucide-react";
import { PieChart, Pie, Cell, Tooltip, ResponsiveContainer } from "recharts";
import { platformClient } from "../lib/platformClient";
import { classColor } from "../lib/waferClasses";
import { WAFER_CLASSES, type DashboardSummary, type Dataset, type WaferImageItem } from "../types";
import { ClassBadge, EmptyState, ModeBadge, StatusPill, WaferGlyph } from "./ui";

const PAGE_SIZE = 24;

export function ResultsPage({
  datasets,
  summary,
}: {
  datasets: Dataset[];
  summary: DashboardSummary | null;
}) {
  const [datasetId, setDatasetId] = useState<number | null>(datasets[0]?.id ?? null);
  const [statusFilter, setStatusFilter] = useState<string>("");
  const [classFilter, setClassFilter] = useState<string>("");
  const [search, setSearch] = useState<string>("");
  const [page, setPage] = useState(1);
  const [total, setTotal] = useState(0);
  const [items, setItems] = useState<WaferImageItem[]>([]);
  const [inspected, setInspected] = useState<WaferImageItem | null>(null);

  const activeDsId = datasetId ?? datasets[0]?.id ?? null;

  useEffect(() => {
    if (!activeDsId) {
      setItems([]);
      setTotal(0);
      return;
    }
    let cancelled = false;
    platformClient
      .listImages({
        datasetId: activeDsId,
        page,
        pageSize: PAGE_SIZE,
        status: statusFilter || undefined,
        predictedClass: classFilter || undefined,
        search: search.trim() || undefined,
      })
      .then((res) => {
        if (!cancelled) {
          setItems(res.items);
          setTotal(res.total);
        }
      })
      .catch(() => {});
    return () => {
      cancelled = true;
    };
  }, [activeDsId, page, statusFilter, classFilter, search, summary?.total_processed]);

  useEffect(() => {
    if (!inspected) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setInspected(null);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [inspected]);

  const distribution = summary?.class_distribution ?? WAFER_CLASSES.map((n) => ({ name: n, count: 0 }));
  const nonZeroClasses = distribution.filter((c) => c.count > 0);
  const classTotal = distribution.reduce((acc, c) => acc + c.count, 0);
  const totalPages = Math.max(1, Math.ceil(total / PAGE_SIZE));
  const hasFilters = !!(statusFilter || classFilter || search);

  return (
    <div className="min-h-0 flex-1 space-y-6 overflow-y-auto pr-1">
      {/* Class summary */}
      <div className="grid grid-cols-1 gap-6 lg:grid-cols-3">
        <section className="panel lg:col-span-2">
          <div className="panel-header">
            <div>
              <h2 className="panel-title">Predictions per defect class</h2>
              <p className="text-xs text-slate-500">Click a class to filter the gallery</p>
            </div>
            {classFilter && (
              <button
                type="button"
                onClick={() => {
                  setClassFilter("");
                  setPage(1);
                }}
                className="btn-secondary btn-sm"
              >
                <X className="h-3.5 w-3.5" />
                Clear class
              </button>
            )}
          </div>
          <div className="grid grid-cols-2 gap-2 p-4 sm:grid-cols-3 xl:grid-cols-5">
            {distribution.map((cls) => {
              const active = classFilter === cls.name;
              const color = classColor(cls.name);
              return (
                <button
                  key={cls.name}
                  type="button"
                  aria-pressed={active}
                  onClick={() => {
                    setClassFilter(active ? "" : cls.name);
                    setPage(1);
                  }}
                  className={`group flex items-center gap-2.5 rounded-lg border p-2.5 text-left transition ${
                    active ? "bg-slate-900/[0.06]" : "border-slate-900/[0.06] bg-white/40 hover:border-slate-900/15"
                  } ${cls.count === 0 && !active ? "opacity-55" : ""}`}
                  style={active ? { borderColor: color } : undefined}
                >
                  <WaferGlyph name={cls.name} size={28} />
                  <div className="min-w-0">
                    <div className="truncate text-xs text-slate-600">{cls.name}</div>
                    <div className="font-mono text-base font-semibold text-slate-900 tabular-nums">
                      {cls.count.toLocaleString()}
                    </div>
                  </div>
                </button>
              );
            })}
          </div>
        </section>

        <section className="panel">
          <div className="panel-header">
            <h2 className="panel-title">Class share</h2>
            <span className="font-mono text-xs text-slate-500">{classTotal.toLocaleString()} total</span>
          </div>
          {nonZeroClasses.length === 0 ? (
            <div className="flex h-56 items-center justify-center text-xs text-slate-500">No predictions recorded yet</div>
          ) : (
            <div className="flex items-center gap-4 p-4">
              <div className="relative h-44 w-44 shrink-0">
                <ResponsiveContainer width="100%" height="100%">
                  <PieChart>
                    <Pie
                      data={nonZeroClasses}
                      dataKey="count"
                      nameKey="name"
                      cx="50%"
                      cy="50%"
                      innerRadius={52}
                      outerRadius={80}
                      paddingAngle={1.5}
                      stroke="none"
                    >
                      {nonZeroClasses.map((entry) => (
                        <Cell key={entry.name} fill={classColor(entry.name)} />
                      ))}
                    </Pie>
                    <Tooltip
                      contentStyle={{
                        backgroundColor: "#ffffff",
                        border: "1px solid rgba(15,23,42,0.12)",
                        borderRadius: "8px",
                        fontSize: "12px",
                      }}
                      itemStyle={{ color: "#1e293b" }}
                    />
                  </PieChart>
                </ResponsiveContainer>
                <div className="pointer-events-none absolute inset-0 flex flex-col items-center justify-center">
                  <span className="font-mono text-lg font-semibold text-slate-900">{nonZeroClasses.length}</span>
                  <span className="text-2xs text-slate-500">classes seen</span>
                </div>
              </div>
              <ul className="min-w-0 flex-1 space-y-1">
                {[...nonZeroClasses]
                  .sort((a, b) => b.count - a.count)
                  .map((c) => (
                    <li key={c.name} className="flex items-center justify-between gap-2 text-xs">
                      <span className="flex min-w-0 items-center gap-1.5 text-slate-700">
                        <span className="h-2 w-2 shrink-0 rounded-sm" style={{ backgroundColor: classColor(c.name) }} />
                        <span className="truncate">{c.name}</span>
                      </span>
                      <span className="font-mono text-slate-500">{((c.count / classTotal) * 100).toFixed(0)}%</span>
                    </li>
                  ))}
              </ul>
            </div>
          )}
        </section>
      </div>

      {/* Filters */}
      <div className="panel flex flex-wrap items-center gap-2.5 rounded-2xl p-3">
        <div className="relative">
          <select
            value={activeDsId ?? ""}
            onChange={(e) => {
              setDatasetId(Number(e.target.value));
              setPage(1);
            }}
            className="h-9 appearance-none rounded-xl border border-slate-300 bg-gradient-to-b from-white to-slate-100 pl-3.5 pr-8 text-xs font-medium text-slate-800 shadow-[0_1px_2px_rgba(15,23,42,0.08),inset_0_1px_0_rgba(255,255,255,0.95)] transition hover:border-slate-400 focus:border-accent-500 focus:outline-none focus:ring-2 focus:ring-accent-500/20"
            aria-label="Dataset"
          >
            {datasets.length === 0 && <option value="">No datasets</option>}
            {datasets.map((d) => (
              <option key={d.id} value={d.id}>
                #{d.id} — {d.name}
              </option>
            ))}
          </select>
          <ChevronDown className="pointer-events-none absolute right-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-slate-500" />
        </div>

        <div className="relative">
          <select
            value={statusFilter}
            onChange={(e) => {
              setStatusFilter(e.target.value);
              setPage(1);
            }}
            className="h-9 appearance-none rounded-xl border border-slate-300 bg-gradient-to-b from-white to-slate-100 pl-3.5 pr-8 text-xs font-medium text-slate-800 shadow-[0_1px_2px_rgba(15,23,42,0.08),inset_0_1px_0_rgba(255,255,255,0.95)] transition hover:border-slate-400 focus:border-accent-500 focus:outline-none focus:ring-2 focus:ring-accent-500/20"
            aria-label="Status filter"
          >
            <option value="">All statuses</option>
            <option value="success">Success</option>
            <option value="failed">Failed</option>
            <option value="unclassified">Unclassified</option>
            <option value="pending">Pending</option>
          </select>
          <ChevronDown className="pointer-events-none absolute right-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-slate-500" />
        </div>

        <div className="relative">
          <select
            value={classFilter}
            onChange={(e) => {
              setClassFilter(e.target.value);
              setPage(1);
            }}
            className="h-9 appearance-none rounded-xl border border-slate-300 bg-gradient-to-b from-white to-slate-100 pl-3.5 pr-8 text-xs font-medium text-slate-800 shadow-[0_1px_2px_rgba(15,23,42,0.08),inset_0_1px_0_rgba(255,255,255,0.95)] transition hover:border-slate-400 focus:border-accent-500 focus:outline-none focus:ring-2 focus:ring-accent-500/20"
            aria-label="Class filter"
          >
            <option value="">All 9 classes</option>
            {WAFER_CLASSES.map((c) => (
              <option key={c} value={c}>
                {c}
              </option>
            ))}
          </select>
          <ChevronDown className="pointer-events-none absolute right-2.5 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-slate-500" />
        </div>

        <div className="relative min-w-[200px] flex-1">
          <Search className="pointer-events-none absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2 text-slate-500" />
          <input
            type="text"
            value={search}
            onChange={(e) => {
              setSearch(e.target.value);
              setPage(1);
            }}
            placeholder="Filter by filename…"
            className="field h-9 pl-9 text-xs"
            aria-label="Filter by filename"
          />
        </div>

        <span className="inline-flex h-9 items-center rounded-xl border border-slate-200/90 bg-slate-100/90 px-3 font-mono text-xs text-slate-600 shadow-[inset_0_1px_2px_rgba(15,23,42,0.06)]">
          {total.toLocaleString()} images
        </span>
      </div>

      {/* Gallery */}
      {items.length === 0 ? (
        <div className="panel">
          <EmptyState
            icon={<ImageOff className="h-5 w-5" />}
            title={activeDsId ? "No images match the current filter" : "No dataset selected"}
            hint={
              hasFilters
                ? "Try clearing the status, class or filename filter."
                : activeDsId
                ? "Upload images to this dataset on the Datasets page."
                : "Create a dataset and upload wafer maps to see predictions here."
            }
          />
        </div>
      ) : (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-6">
          {items.map((img) => {
            const color = img.predicted_class ? classColor(img.predicted_class) : null;
            return (
              <button
                key={img.id}
                type="button"
                onClick={() => setInspected(img)}
                className="group overflow-hidden rounded-xl border border-slate-900/[0.07] bg-white/80 text-left transition hover:-translate-y-0.5 hover:border-accent-500/50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-accent-400/60"
              >
                <div className="relative flex aspect-square w-full items-center justify-center overflow-hidden bg-slate-900">
                  <img
                    src={platformClient.imageRawUrl(img.id)}
                    alt={img.filename}
                    loading="lazy"
                    className="h-full w-full object-contain transition [image-rendering:pixelated] group-hover:scale-105"
                  />
                  {color && <span className="absolute inset-x-0 bottom-0 h-0.5" style={{ backgroundColor: color }} />}
                </div>
                <div className="space-y-1.5 p-2.5">
                  <div className="truncate font-mono text-2xs text-slate-600" title={img.filename}>
                    {img.filename}
                  </div>
                  <div className="flex items-center justify-between gap-1">
                    {img.predicted_class ? (
                      <ClassBadge name={img.predicted_class} />
                    ) : (
                      <StatusPill status={img.status} />
                    )}
                    {img.confidence_score != null ? (
                      <span className="font-mono text-2xs text-slate-500">{(img.confidence_score * 100).toFixed(0)}%</span>
                    ) : img.inference_latency_ms != null ? (
                      <span className="font-mono text-2xs text-slate-500">{img.inference_latency_ms.toFixed(1)}ms</span>
                    ) : null}
                  </div>
                </div>
              </button>
            );
          })}
        </div>
      )}

      {/* Pagination */}
      {total > 0 && (
        <div className="flex items-center justify-between text-xs text-slate-600">
          <span className="font-mono">
            Page {page} / {totalPages} · {total.toLocaleString()} images
          </span>
          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={page <= 1}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              className="btn-secondary btn-sm"
            >
              <ChevronLeft className="h-4 w-4" /> Prev
            </button>
            <button
              type="button"
              disabled={page >= totalPages}
              onClick={() => setPage((p) => p + 1)}
              className="btn-secondary btn-sm"
            >
              Next <ChevronRight className="h-4 w-4" />
            </button>
          </div>
        </div>
      )}

      {/* Inspection modal */}
      {inspected && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40 p-4 backdrop-blur-sm"
          onClick={() => setInspected(null)}
        >
          <div
            role="dialog"
            aria-modal="true"
            aria-labelledby="inspect-title"
            className="w-full max-w-3xl overflow-hidden rounded-2xl border border-slate-900/10 bg-white shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          >
            <div className="panel-header">
              <div className="min-w-0">
                <h3 id="inspect-title" className="panel-title">
                  Wafer inspection
                </h3>
                <p className="truncate font-mono text-xs text-slate-500">{inspected.filename}</p>
              </div>
              <button
                type="button"
                onClick={() => setInspected(null)}
                aria-label="Close"
                className="rounded-lg p-1.5 text-slate-600 hover:bg-slate-900/[0.06] hover:text-slate-900"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <div className="grid grid-cols-1 gap-6 p-5 sm:grid-cols-2">
              <div className="flex aspect-square items-center justify-center rounded-xl border border-slate-900/[0.06] bg-slate-900 p-4">
                <img
                  src={platformClient.imageRawUrl(inspected.id)}
                  alt={inspected.filename}
                  className="h-full w-full object-contain [image-rendering:pixelated]"
                />
              </div>

              <div className="space-y-4">
                <div className="rounded-xl border border-slate-900/[0.06] bg-white/50 p-4">
                  <div className="eyebrow">Predicted defect class</div>
                  <div className="mt-2 flex items-center gap-3">
                    <WaferGlyph name={inspected.predicted_class} size={36} />
                    <span
                      className="text-xl font-semibold"
                      style={{ color: inspected.predicted_class ? "#0f172a" : "#94a3b8" }}
                    >
                      {inspected.predicted_class ?? "—"}
                    </span>
                  </div>
                  {inspected.confidence_score != null && (
                    <div className="mt-3">
                      <div className="mb-1 flex justify-between text-2xs text-slate-500">
                        <span>Confidence</span>
                        <span className="font-mono text-slate-700">{(inspected.confidence_score * 100).toFixed(1)}%</span>
                      </div>
                      <div className="h-1.5 overflow-hidden rounded-full bg-slate-900/[0.06]">
                        <div
                          className="h-full rounded-full"
                          style={{
                            width: `${inspected.confidence_score * 100}%`,
                            backgroundColor: classColor(inspected.predicted_class),
                          }}
                        />
                      </div>
                    </div>
                  )}
                </div>

                <dl className="space-y-0 text-sm">
                  <DetailRow label="Image ID" value={`#${inspected.id}`} />
                  <DetailRow label="Dataset ID" value={`#${inspected.dataset_id}`} />
                  <DetailRow label="Ground-truth label" value={inspected.ground_truth_label ?? "Not provided"} />
                  <DetailRow label="Inference status">
                    <StatusPill status={inspected.status} />
                  </DetailRow>
                  <DetailRow label="Execution mode">
                    <ModeBadge mode={inspected.inference_mode} />
                  </DetailRow>
                  <DetailRow
                    label="Inference latency"
                    value={inspected.inference_latency_ms != null ? `${inspected.inference_latency_ms.toFixed(3)} ms` : "—"}
                  />
                </dl>
                {inspected.error_message && (
                  <div className="rounded-lg border border-rose-500/30 bg-rose-50 p-2.5 text-xs text-rose-800">
                    {inspected.error_message}
                  </div>
                )}
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

function DetailRow({ label, value, children }: { label: string; value?: string; children?: React.ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-3 border-b border-slate-900/[0.05] py-2">
      <dt className="text-xs text-slate-500">{label}</dt>
      <dd className="truncate font-mono text-xs text-slate-800">{children ?? value}</dd>
    </div>
  );
}
