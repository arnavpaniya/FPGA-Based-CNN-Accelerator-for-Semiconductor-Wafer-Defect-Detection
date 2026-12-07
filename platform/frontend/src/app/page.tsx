"use client";

import { useCallback, useEffect, useState } from "react";
import { BarChart3, Cpu, Database, LayoutDashboard, PlayCircle } from "lucide-react";
import { platformClient } from "../lib/platformClient";
import { DatasetsPage } from "../components/DatasetsPage";
import { InferencePage } from "../components/InferencePage";
import { OverviewPage } from "../components/OverviewPage";
import { ResultsPage } from "../components/ResultsPage";
import { ProgressBar } from "../components/ui";
import type { DashboardSummary, Dataset, FPGAStatus, InferenceJob } from "../types";

type Tab = "overview" | "datasets" | "inference" | "results";

const NAV_ITEMS: { id: Tab; label: string; hint: string; icon: React.ComponentType<{ className?: string }> }[] = [
  { id: "overview", label: "Dashboard", hint: "Throughput & class mix", icon: LayoutDashboard },
  { id: "datasets", label: "Datasets", hint: "Create lots & upload", icon: Database },
  { id: "inference", label: "Inference", hint: "Launch & control jobs", icon: PlayCircle },
  { id: "results", label: "Results", hint: "Inspect predictions", icon: BarChart3 },
];

const PAGE_TITLES: Record<Tab, { title: string; subtitle: string }> = {
  overview: {
    title: "Dashboard",
    subtitle: "Processing throughput, FPGA link and defect class distribution",
  },
  datasets: {
    title: "Datasets",
    subtitle: "Create wafer lots and stream image folders into object storage",
  },
  inference: {
    title: "Inference control",
    subtitle: "Queue batch classification on the PYNQ-Z2 or the software mock",
  },
  results: {
    title: "Results & inspection",
    subtitle: "Browse per-wafer predictions, filter by class and inspect details",
  },
};

function isTab(v: string): v is Tab {
  return v === "overview" || v === "datasets" || v === "inference" || v === "results";
}

export default function HomePage() {
  const [tab, setTabState] = useState<Tab>("overview");
  const [datasets, setDatasets] = useState<Dataset[]>([]);
  const [selectedDatasetId, setSelectedDatasetId] = useState<number | null>(null);
  const [summary, setSummary] = useState<DashboardSummary | null>(null);
  const [jobs, setJobs] = useState<InferenceJob[]>([]);

  // Keep the active page in the URL hash so a reload stays on the same page.
  useEffect(() => {
    const fromHash = window.location.hash.replace("#", "");
    if (isTab(fromHash)) setTabState(fromHash);
    const onHash = () => {
      const h = window.location.hash.replace("#", "");
      if (isTab(h)) setTabState(h);
    };
    window.addEventListener("hashchange", onHash);
    return () => window.removeEventListener("hashchange", onHash);
  }, []);

  const setTab = (t: Tab) => {
    setTabState(t);
    if (window.location.hash !== `#${t}`) history.replaceState(null, "", `#${t}`);
  };

  const refreshAll = useCallback(async () => {
    try {
      const [dsList, sum, jobList] = await Promise.all([
        platformClient.listDatasets(),
        platformClient.getSummary(selectedDatasetId),
        platformClient.listJobs(selectedDatasetId),
      ]);
      setDatasets(dsList);
      setSummary(sum);
      setJobs(jobList);
    } catch {
      // Backend might be starting up
    }
  }, [selectedDatasetId]);

  useEffect(() => {
    refreshAll();
  }, [refreshAll]);

  useEffect(() => {
    const timers: ReturnType<typeof setTimeout>[] = [];
    const unsubscribe = platformClient.subscribeEvents((updatedJob) => {
      setJobs((prev) => {
        const idx = prev.findIndex((j) => j.id === updatedJob.id);
        if (idx === -1) return [updatedJob, ...prev];
        const next = [...prev];
        next[idx] = updatedJob;
        return next;
      });
      if (updatedJob.status === "completed" || updatedJob.status === "cancelled" || updatedJob.status === "failed") {
        refreshAll();
        // The terminal event can arrive before the backend has committed the final
        // dataset/summary rows; refresh once more shortly after so totals settle.
        timers.push(setTimeout(refreshAll, 750));
      } else {
        platformClient.getSummary(selectedDatasetId).then(setSummary).catch(() => {});
      }
    });
    return () => {
      unsubscribe();
      timers.forEach(clearTimeout);
    };
  }, [refreshAll, selectedDatasetId]);

  const fpga = summary?.fpga_status ?? null;
  // Prefer the SSE-updated jobs list (live) over the summary snapshot, which can lag.
  const activeJob =
    jobs.find((j) => j.status === "running" || j.status === "paused" || j.status === "queued") ??
    (summary?.active_job && !jobs.some((j) => j.id === summary.active_job!.id) ? summary.active_job : null);
  const page = PAGE_TITLES[tab];

  return (
    <div className="flex min-h-screen">
      {/* ---------- Sidebar (desktop) ---------- */}
      <aside className="sticky top-0 hidden h-screen w-64 shrink-0 flex-col border-r border-slate-900/[0.06] bg-white/60 backdrop-blur-xl lg:flex">
        <Brand />

        <nav className="flex flex-col gap-0.5 px-3 py-4" aria-label="Main">
          <div className="eyebrow px-3 pb-2">Workspace</div>
          {NAV_ITEMS.map((item) => {
            const Icon = item.icon;
            const active = tab === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setTab(item.id)}
                aria-current={active ? "page" : undefined}
                className={`group relative flex items-center gap-3 rounded-lg px-3 py-2 text-left transition ${
                  active
                    ? "bg-accent-500/10 text-slate-900"
                    : "text-slate-600 hover:bg-slate-900/[0.04] hover:text-slate-800"
                }`}
              >
                {active && <span className="absolute inset-y-1.5 left-0 w-0.5 rounded-full bg-accent-400" />}
                <Icon className={`h-4 w-4 ${active ? "text-accent-600" : "text-slate-500 group-hover:text-slate-700"}`} />
                <span className="flex flex-col">
                  <span className="text-sm font-medium">{item.label}</span>
                  <span className="text-2xs text-slate-500">{item.hint}</span>
                </span>
              </button>
            );
          })}
        </nav>

        {activeJob && (
          <button
            type="button"
            onClick={() => setTab("inference")}
            className="mx-3 rounded-lg border border-accent-500/20 bg-accent-500/[0.06] p-3 text-left transition hover:border-accent-500/40"
          >
            <div className="flex items-center justify-between text-2xs">
              <span className="font-semibold uppercase tracking-wider text-accent-700">
                Job #{activeJob.id} · {activeJob.status}
              </span>
              <span className="font-mono text-slate-600">
                {activeJob.total_target > 0
                  ? Math.round((activeJob.processed_count / activeJob.total_target) * 100)
                  : 0}
                %
              </span>
            </div>
            <div className="mt-2">
              <ProgressBar
                size="sm"
                value={activeJob.total_target > 0 ? (activeJob.processed_count / activeJob.total_target) * 100 : 0}
              />
            </div>
            <div className="mt-1.5 truncate font-mono text-2xs text-slate-500">
              {activeJob.current_filename ?? "waiting for batch…"}
            </div>
          </button>
        )}

        <div className="mt-auto p-3">
          <FpgaCard fpga={fpga} />
        </div>
      </aside>

      {/* ---------- Main column ---------- */}
      <div className="flex min-w-0 flex-1 flex-col">
        {/* Mobile header + nav */}
        <div className="border-b border-slate-900/[0.06] bg-white/90 backdrop-blur-xl lg:hidden">
          <div className="flex items-center justify-between gap-3 pr-4">
            <Brand compact />
            <LinkPill fpga={fpga} compact />
          </div>
          <nav className="flex gap-1 overflow-x-auto px-3 pb-2" aria-label="Main">
            {NAV_ITEMS.map((item) => {
              const Icon = item.icon;
              const active = tab === item.id;
              return (
                <button
                  key={item.id}
                  type="button"
                  onClick={() => setTab(item.id)}
                  aria-current={active ? "page" : undefined}
                  className={`inline-flex shrink-0 items-center gap-2 rounded-md px-3 py-1.5 text-sm transition ${
                    active ? "bg-accent-500/15 text-accent-700" : "text-slate-600 hover:text-slate-800"
                  }`}
                >
                  <Icon className="h-4 w-4" />
                  {item.label}
                </button>
              );
            })}
          </nav>
        </div>

        {/* Page header */}
        <header className="sticky top-0 z-30 border-b border-slate-900/[0.06] bg-white/55 backdrop-blur-xl">
          <div className="mx-auto flex max-w-[1400px] flex-wrap items-center justify-between gap-4 px-5 py-4 sm:px-8">
            <div className="min-w-0">
              <h1 className="text-lg font-semibold tracking-tight text-slate-900">{page.title}</h1>
              <p className="truncate text-xs text-slate-600">{page.subtitle}</p>
            </div>
            <div className="flex items-center gap-3">
              <label className="flex items-center gap-2 text-xs text-slate-500">
                <span className="hidden sm:inline">Scope</span>
                <select
                  value={selectedDatasetId ?? ""}
                  onChange={(e) => setSelectedDatasetId(e.target.value ? Number(e.target.value) : null)}
                  className="field w-auto py-1.5 pr-8 text-xs"
                  aria-label="Dataset scope for dashboard and jobs"
                >
                  <option value="">All datasets</option>
                  {datasets.map((d) => (
                    <option key={d.id} value={d.id}>
                      #{d.id} — {d.name}
                    </option>
                  ))}
                </select>
              </label>
              <div className="hidden lg:block">
                <LinkPill fpga={fpga} />
              </div>
            </div>
          </div>
        </header>

        <main className="mx-auto w-full max-w-[1400px] flex-1 px-5 py-6 sm:px-8">
          {tab === "overview" && <OverviewPage summary={summary} onNavigate={setTab} />}
          {tab === "datasets" && <DatasetsPage datasets={datasets} onRefresh={refreshAll} />}
          {tab === "inference" && (
            <InferencePage
              datasets={datasets}
              jobs={jobs}
              fpgaStatus={summary?.fpga_status ?? null}
              onRefresh={refreshAll}
            />
          )}
          {tab === "results" && <ResultsPage datasets={datasets} summary={summary} />}
        </main>

        <footer className="border-t border-slate-900/[0.06] bg-white/50 backdrop-blur-md">
          <div className="mx-auto flex max-w-[1400px] flex-wrap items-center justify-between gap-2 px-5 py-3 text-2xs text-slate-500 sm:px-8">
            <span>Xilinx Zynq-7000 XC7Z020 · PYNQ-Z2 · 48×48 INT8 CNN · WM-811K (9 classes)</span>
            <span className="font-mono">Dataset → FastAPI → Object Storage → Batch Queue → PYNQ-Z2 Bridge → Dashboard</span>
          </div>
        </footer>
      </div>
    </div>
  );
}

function Brand({ compact = false }: { compact?: boolean }) {
  return (
    <div className={`flex items-center gap-3 ${compact ? "px-4 py-3" : "border-b border-slate-900/[0.06] px-5 py-5"}`}>
      <div className="relative flex h-9 w-9 items-center justify-center rounded-lg bg-gradient-to-br from-accent-400/25 to-accent-600/10 text-accent-700 ring-1 ring-inset ring-accent-400/30">
        <Cpu className="h-5 w-5" />
      </div>
      <div className="min-w-0">
        <div className="text-sm font-semibold tracking-tight text-slate-900">Wafer CNN Accelerator</div>
        <div className="truncate font-mono text-2xs text-slate-500">XC7Z020 · INT8 · WM-811K</div>
      </div>
    </div>
  );
}

function LinkPill({ fpga, compact = false }: { fpga: FPGAStatus | null; compact?: boolean }) {
  const state = !fpga ? "unknown" : fpga.connected ? "online" : "offline";
  const styles = {
    unknown: "bg-slate-500/10 text-slate-600 ring-slate-400/20",
    online: "bg-hw-500/10 text-hw-700 ring-hw-400/25",
    offline: "bg-mock-500/10 text-mock-700 ring-mock-400/25",
  }[state];
  const dot = { unknown: "bg-slate-500", online: "bg-hw-400", offline: "bg-mock-400" }[state];
  const label = {
    unknown: "Checking FPGA…",
    online: "FPGA online",
    offline: compact ? "Mock mode" : "FPGA offline · mock mode",
  }[state];
  return (
    <span className={`inline-flex items-center gap-2 whitespace-nowrap rounded-full px-3 py-1 text-xs font-medium ring-1 ring-inset ${styles}`}>
      <span className="relative flex h-2 w-2">
        {state === "online" && <span className="absolute inline-flex h-full w-full animate-ping rounded-full bg-hw-400 opacity-60" />}
        <span className={`relative inline-flex h-2 w-2 rounded-full ${dot}`} />
      </span>
      {label}
    </span>
  );
}

function FpgaCard({ fpga }: { fpga: FPGAStatus | null }) {
  const rows: [string, string][] = fpga
    ? [
        ["Board", fpga.board],
        ["Fabric clock", `${fpga.clock_mhz} MHz`],
        ["Bitstream", fpga.bitstream_loaded ? "Loaded" : "Not loaded"],
        ["Bridge", fpga.bridge_url.replace(/^https?:\/\//, "")],
      ]
    : [];
  return (
    <div className="rounded-lg border border-slate-900/[0.06] bg-white/70 p-3">
      <div className="mb-2 flex items-center justify-between">
        <span className="eyebrow">Hardware link</span>
        <span
          className={`h-2 w-2 rounded-full ${
            !fpga ? "bg-slate-600" : fpga.connected ? "bg-hw-400" : "bg-mock-400"
          }`}
        />
      </div>
      {fpga ? (
        <dl className="space-y-1">
          {rows.map(([k, v]) => (
            <div key={k} className="flex items-center justify-between gap-2 text-2xs">
              <dt className="text-slate-500">{k}</dt>
              <dd className="truncate font-mono text-slate-700" title={v}>
                {v}
              </dd>
            </div>
          ))}
          {!fpga.connected && fpga.error && (
            <div className="pt-1 text-2xs text-mock-700">Bridge: {fpga.error}</div>
          )}
        </dl>
      ) : (
        <div className="text-2xs text-slate-500">Waiting for backend…</div>
      )}
    </div>
  );
}
