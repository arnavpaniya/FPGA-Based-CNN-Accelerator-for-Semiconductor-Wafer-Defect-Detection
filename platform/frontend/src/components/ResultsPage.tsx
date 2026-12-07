"use client";

import { useEffect, useState } from "react";
import { ChevronLeft, ChevronRight, Search, X } from "lucide-react";
import { PieChart, Pie, Cell, Tooltip, ResponsiveContainer, Legend } from "recharts";
import { platformClient } from "../lib/platformClient";
import { WAFER_CLASSES, type DashboardSummary, type Dataset, type WaferImageItem } from "../types";

const COLORS = [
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
        pageSize: 24,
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

  const nonZeroClasses = (summary?.class_distribution ?? []).filter((c) => c.count > 0);
  const totalPages = Math.max(1, Math.ceil(total / 24));

  return (
    <div className="space-y-6">
      {/* Summary & Pie Chart */}
      <div className="grid grid-cols-1 gap-6 lg:grid-cols-3">
        <div className="rounded-xl border border-slate-800 bg-slate-900/70 p-5 lg:col-span-2">
          <h3 className="mb-3 text-base font-semibold text-slate-100">Predictions per Defect Class</h3>
          <div className="grid grid-cols-3 gap-2.5 sm:grid-cols-5">
            {(summary?.class_distribution ?? WAFER_CLASSES.map((n) => ({ name: n, count: 0 }))).map(
              (cls, idx) => (
                <button
                  key={cls.name}
                  type="button"
                  onClick={() => {
                    setClassFilter(classFilter === cls.name ? "" : cls.name);
                    setPage(1);
                  }}
                  className={`rounded-lg border p-3 text-left transition ${
                    classFilter === cls.name
                      ? "border-sky-500 bg-sky-950/40"
                      : "border-slate-800 bg-slate-950/60 hover:border-slate-700"
                  }`}
                >
                  <div className="flex items-center gap-1.5 text-xs text-slate-400">
                    <span
                      className="inline-block h-2 w-2 rounded-full"
                      style={{ backgroundColor: COLORS[idx % COLORS.length] }}
                    />
                    {cls.name}
                  </div>
                  <div className="mt-1 font-mono text-lg font-bold text-slate-100">
                    {cls.count.toLocaleString()}
                  </div>
                </button>
              )
            )}
          </div>
        </div>

        <div className="rounded-xl border border-slate-800 bg-slate-900/70 p-5">
          <h3 className="mb-2 text-base font-semibold text-slate-100">Class Share</h3>
          <div className="h-52 w-full">
            {nonZeroClasses.length === 0 ? (
              <div className="flex h-full items-center justify-center text-xs text-slate-500">
                No predictions recorded yet
              </div>
            ) : (
              <ResponsiveContainer width="100%" height="100%">
                <PieChart>
                  <Pie
                    data={nonZeroClasses}
                    dataKey="count"
                    nameKey="name"
                    cx="50%"
                    cy="50%"
                    innerRadius={38}
                    outerRadius={68}
                  >
                    {nonZeroClasses.map((entry, idx) => (
                      <Cell
                        key={entry.name}
                        fill={COLORS[WAFER_CLASSES.indexOf(entry.name as (typeof WAFER_CLASSES)[number]) % COLORS.length] || COLORS[idx % COLORS.length]}
                      />
                    ))}
                  </Pie>
                  <Tooltip
                    contentStyle={{
                      backgroundColor: "#0f172a",
                      borderColor: "#334155",
                      borderRadius: "8px",
                    }}
                  />
                  <Legend wrapperStyle={{ fontSize: "11px" }} />
                </PieChart>
              </ResponsiveContainer>
            )}
          </div>
        </div>
      </div>

      {/* Filters */}
      <div className="flex flex-wrap items-center gap-3 rounded-xl border border-slate-800 bg-slate-900/70 p-4">
        <select
          value={activeDsId ?? ""}
          onChange={(e) => {
            setDatasetId(Number(e.target.value));
            setPage(1);
          }}
          className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
        >
          {datasets.map((d) => (
            <option key={d.id} value={d.id}>
              #{d.id} — {d.name}
            </option>
          ))}
        </select>

        <select
          value={statusFilter}
          onChange={(e) => {
            setStatusFilter(e.target.value);
            setPage(1);
          }}
          className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
        >
          <option value="">All Statuses</option>
          <option value="success">Success</option>
          <option value="failed">Failed</option>
          <option value="unclassified">Unclassified</option>
          <option value="pending">Pending</option>
        </select>

        <select
          value={classFilter}
          onChange={(e) => {
            setClassFilter(e.target.value);
            setPage(1);
          }}
          className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
        >
          <option value="">All 9 Classes</option>
          {WAFER_CLASSES.map((c) => (
            <option key={c} value={c}>
              {c}
            </option>
          ))}
        </select>

        <div className="relative flex-1 min-w-[200px]">
          <Search className="absolute left-3 top-2.5 h-4 w-4 text-slate-500" />
          <input
            type="text"
            value={search}
            onChange={(e) => {
              setSearch(e.target.value);
              setPage(1);
            }}
            placeholder="Filter by filename..."
            className="w-full rounded-lg border border-slate-700 bg-slate-950 pl-9 pr-3 py-2 text-sm text-slate-100"
          />
        </div>
      </div>

      {/* Image Predictions Grid */}
      <div className="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-6">
        {items.length === 0 ? (
          <div className="col-span-full rounded-xl border border-slate-800 bg-slate-900/50 p-10 text-center text-sm text-slate-500">
            No images match the current filter.
          </div>
        ) : (
          items.map((img) => (
            <button
              key={img.id}
              type="button"
              onClick={() => setInspected(img)}
              className="group rounded-xl border border-slate-800 bg-slate-900/70 p-2.5 text-left transition hover:border-sky-500/60"
            >
              <div className="aspect-square w-full overflow-hidden rounded-lg bg-slate-950 flex items-center justify-center">
                <img
                  src={platformClient.imageRawUrl(img.id)}
                  alt={img.filename}
                  loading="lazy"
                  className="h-full w-full object-contain group-hover:scale-105 transition"
                />
              </div>
              <div className="mt-2 truncate text-xs font-medium text-slate-200">{img.filename}</div>
              <div className="mt-1 flex items-center justify-between text-[11px]">
                <span className="rounded bg-slate-800 px-1.5 py-0.5 font-medium text-sky-300">
                  {img.predicted_class ?? img.status}
                </span>
                {img.inference_latency_ms != null && (
                  <span className="font-mono text-slate-400">{img.inference_latency_ms.toFixed(1)}ms</span>
                )}
              </div>
            </button>
          ))
        )}
      </div>

      {/* Pagination */}
      {total > 0 && (
        <div className="flex items-center justify-between text-xs text-slate-400">
          <span>
            Showing page {page} of {totalPages} ({total.toLocaleString()} images)
          </span>
          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={page <= 1}
              onClick={() => setPage((p) => Math.max(1, p - 1))}
              className="inline-flex items-center gap-1 rounded-md border border-slate-700 px-2.5 py-1 text-slate-200 disabled:opacity-40"
            >
              <ChevronLeft className="h-4 w-4" /> Prev
            </button>
            <button
              type="button"
              disabled={page >= totalPages}
              onClick={() => setPage((p) => p + 1)}
              className="inline-flex items-center gap-1 rounded-md border border-slate-700 px-2.5 py-1 text-slate-200 disabled:opacity-40"
            >
              Next <ChevronRight className="h-4 w-4" />
            </button>
          </div>
        </div>
      )}

      {/* Image Inspection Modal (Page 5) */}
      {inspected && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 p-4">
          <div className="w-full max-w-2xl rounded-2xl border border-slate-700 bg-slate-900 p-6 shadow-2xl">
            <div className="mb-4 flex items-center justify-between">
              <h3 className="text-lg font-semibold text-slate-100">Wafer Image Inspection</h3>
              <button
                type="button"
                onClick={() => setInspected(null)}
                className="rounded-lg p-1 text-slate-400 hover:bg-slate-800 hover:text-slate-100"
              >
                <X className="h-5 w-5" />
              </button>
            </div>

            <div className="grid grid-cols-1 gap-6 sm:grid-cols-2">
              <div className="flex aspect-square items-center justify-center rounded-xl border border-slate-800 bg-slate-950 p-4">
                <img
                  src={platformClient.imageRawUrl(inspected.id)}
                  alt={inspected.filename}
                  className="max-h-full max-w-full object-contain"
                />
              </div>

              <div className="space-y-3 text-sm">
                <DetailRow label="Image ID" value={`#${inspected.id}`} />
                <DetailRow label="Dataset ID" value={`#${inspected.dataset_id}`} />
                <DetailRow label="Filename" value={inspected.filename} />
                <DetailRow
                  label="Predicted Defect Class"
                  value={inspected.predicted_class ?? "—"}
                  highlight
                />
                <DetailRow
                  label="Ground-Truth Label"
                  value={inspected.ground_truth_label ?? "Not provided"}
                />
                <DetailRow label="Inference Status" value={inspected.status} />
                <DetailRow
                  label="Execution Mode"
                  value={
                    inspected.inference_mode === "fpga_pynq_z2"
                      ? "PYNQ-Z2 FPGA Hardware"
                      : inspected.inference_mode === "software_mock"
                      ? "Software Mock Test"
                      : "—"
                  }
                />
                <DetailRow
                  label="Confidence Score"
                  value={
                    inspected.confidence_score != null
                      ? `${(inspected.confidence_score * 100).toFixed(1)}%`
                      : "—"
                  }
                />
                <DetailRow
                  label="Inference Latency"
                  value={
                    inspected.inference_latency_ms != null
                      ? `${inspected.inference_latency_ms.toFixed(3)} ms`
                      : "—"
                  }
                />
                {inspected.error_message && (
                  <div className="rounded-lg border border-rose-500/40 bg-rose-950/30 p-2.5 text-xs text-rose-200">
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

function DetailRow({
  label,
  value,
  highlight = false,
}: {
  label: string;
  value: string;
  highlight?: boolean;
}) {
  return (
    <div className="flex items-center justify-between border-b border-slate-800/80 pb-2">
      <span className="text-xs text-slate-400">{label}</span>
      <span className={`font-mono text-xs ${highlight ? "font-bold text-sky-400" : "text-slate-100"}`}>
        {value}
      </span>
    </div>
  );
}
