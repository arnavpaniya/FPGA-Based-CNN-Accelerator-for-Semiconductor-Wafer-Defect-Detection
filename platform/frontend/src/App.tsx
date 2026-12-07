import { useCallback, useEffect, useState } from "react";
import { BarChart3, Cpu, Database, LayoutDashboard, PlayCircle } from "lucide-react";
import { api } from "./api";
import { DatasetsPage } from "./components/DatasetsPage";
import { InferencePage } from "./components/InferencePage";
import { OverviewPage } from "./components/OverviewPage";
import { ResultsPage } from "./components/ResultsPage";
import type { DashboardSummary, Dataset, InferenceJob } from "./types";

type Tab = "overview" | "datasets" | "inference" | "results";

export default function App() {
  const [tab, setTab] = useState<Tab>("overview");
  const [datasets, setDatasets] = useState<Dataset[]>([]);
  const [selectedDatasetId, setSelectedDatasetId] = useState<number | null>(null);
  const [summary, setSummary] = useState<DashboardSummary | null>(null);
  const [jobs, setJobs] = useState<InferenceJob[]>([]);

  const refreshAll = useCallback(async () => {
    try {
      const [dsList, sum, jobList] = await Promise.all([
        api.listDatasets(),
        api.getSummary(selectedDatasetId),
        api.listJobs(selectedDatasetId),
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

  // Live SSE stream for real-time job & dashboard updates without polling/reloading
  useEffect(() => {
    const es = new EventSource("/api/events");
    es.onmessage = (ev) => {
      try {
        const msg = JSON.parse(ev.data);
        if (msg.type === "job_update") {
          refreshAll();
        }
      } catch {
        // ignore keepalives
      }
    };
    return () => es.close();
  }, [refreshAll]);

  const navItems: { id: Tab; label: string; icon: React.ReactNode }[] = [
    { id: "overview", label: "Dashboard", icon: <LayoutDashboard className="h-4 w-4" /> },
    { id: "datasets", label: "Datasets", icon: <Database className="h-4 w-4" /> },
    { id: "inference", label: "Inference Control", icon: <PlayCircle className="h-4 w-4" /> },
    { id: "results", label: "Results & Inspection", icon: <BarChart3 className="h-4 w-4" /> },
  ];

  return (
    <div className="min-h-screen bg-slate-950 text-slate-100 flex flex-col">
      {/* Header */}
      <header className="border-b border-slate-800 bg-slate-900/80 backdrop-blur">
        <div className="mx-auto flex max-w-7xl flex-wrap items-center justify-between gap-4 px-6 py-4">
          <div className="flex items-center gap-3">
            <div className="flex h-9 w-9 items-center justify-center rounded-lg bg-sky-500/20 text-sky-400">
              <Cpu className="h-5 w-5" />
            </div>
            <div>
              <h1 className="text-base font-bold tracking-tight text-slate-100">
                PYNQ-Z2 Wafer Defect Detection
              </h1>
              <p className="text-xs text-slate-400">
                XC7Z020 CNN Accelerator · 48×48 Quantized · 9-Class WM-811K
              </p>
            </div>
          </div>

          <div className="flex items-center gap-3">
            <select
              value={selectedDatasetId ?? ""}
              onChange={(e) => setSelectedDatasetId(e.target.value ? Number(e.target.value) : null)}
              className="rounded-lg border border-slate-700 bg-slate-950 px-3 py-1.5 text-xs text-slate-200"
            >
              <option value="">All Datasets</option>
              {datasets.map((d) => (
                <option key={d.id} value={d.id}>
                  #{d.id} — {d.name}
                </option>
              ))}
            </select>

            <span
              className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1 text-xs font-medium ${
                summary?.fpga_status.connected
                  ? "bg-emerald-500/20 text-emerald-300"
                  : "bg-amber-500/20 text-amber-300"
              }`}
            >
              <span
                className={`h-2 w-2 rounded-full ${
                  summary?.fpga_status.connected ? "bg-emerald-400" : "bg-amber-400"
                }`}
              />
              {summary?.fpga_status.connected ? "FPGA Connected" : "FPGA Offline (Mock Mode)"}
            </span>
          </div>
        </div>

        {/* Navigation */}
        <nav className="mx-auto flex max-w-7xl gap-1 px-6">
          {navItems.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => setTab(item.id)}
              className={`inline-flex items-center gap-2 border-b-2 px-4 py-2.5 text-sm font-medium transition ${
                tab === item.id
                  ? "border-sky-400 text-sky-400"
                  : "border-transparent text-slate-400 hover:text-slate-200"
              }`}
            >
              {item.icon}
              {item.label}
            </button>
          ))}
        </nav>
      </header>

      {/* Main Content */}
      <main className="mx-auto w-full max-w-7xl flex-1 px-6 py-6">
        {tab === "overview" && <OverviewPage summary={summary} />}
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
    </div>
  );
}
