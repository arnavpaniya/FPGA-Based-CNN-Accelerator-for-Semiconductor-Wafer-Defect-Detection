"use client";

import { useRef, useState } from "react";
import { ChevronDown, Database, FolderUp, HardDrive, Plus, RotateCcw, Trash2, UploadCloud } from "lucide-react";
import { platformClient, type ChunkUploadProgress } from "../lib/platformClient";
import { formatBytes } from "../lib/waferClasses";
import type { Dataset } from "../types";
import { EmptyState, ErrorBanner, ProgressBar, StatusPill } from "./ui";

export function DatasetsPage({
  datasets,
  onRefresh,
}: {
  datasets: Dataset[];
  onRefresh: () => void;
}) {
  const [name, setName] = useState("");
  const [description, setDescription] = useState("");
  const [creating, setCreating] = useState(false);
  const [selectedDatasetId, setSelectedDatasetId] = useState<number | null>(null);
  const [uploading, setUploading] = useState(false);
  const [uploadStats, setUploadStats] = useState<ChunkUploadProgress | null>(null);
  const [error, setError] = useState<string | null>(null);

  const fileInputRef = useRef<HTMLInputElement>(null);
  const folderInputRef = useRef<HTMLInputElement>(null);

  const activeTargetId = selectedDatasetId ?? datasets[0]?.id ?? null;
  const totalImages = datasets.reduce((acc, d) => acc + d.total_images, 0);
  const totalBytes = datasets.reduce((acc, d) => acc + d.storage_bytes, 0);

  async function handleCreate(e: React.FormEvent) {
    e.preventDefault();
    if (!name.trim()) return;
    setCreating(true);
    setError(null);
    try {
      const ds = await platformClient.createDataset(name.trim(), description.trim());
      setName("");
      setDescription("");
      setSelectedDatasetId(ds.id);
      onRefresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setCreating(false);
    }
  }

  async function handleChunkedUpload(fileList: FileList | null) {
    if (!fileList || fileList.length === 0) return;
    if (!activeTargetId) {
      setError("Create or select a dataset first.");
      return;
    }

    setError(null);
    setUploading(true);
    try {
      await platformClient.uploadDatasetFiles(activeTargetId, fileList, setUploadStats);
      onRefresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setUploading(false);
      if (fileInputRef.current) fileInputRef.current.value = "";
      if (folderInputRef.current) folderInputRef.current.value = "";
    }
  }

  async function runAction(fn: () => Promise<unknown>) {
    setError(null);
    try {
      await fn();
      onRefresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    }
  }

  const uploadPct =
    uploadStats && uploadStats.totalChunks > 0
      ? Math.round((uploadStats.chunksDone / uploadStats.totalChunks) * 100)
      : 0;

  return (
    <div className="flex h-full min-h-0 flex-col gap-5">
      {error && <ErrorBanner message={error} onDismiss={() => setError(null)} />}

      <div className="grid grid-cols-1 gap-6 lg:grid-cols-5">
        {/* Create dataset */}
        <form onSubmit={handleCreate} className="panel lg:col-span-2">
          <div className="panel-header">
            <h2 className="panel-title">New dataset</h2>
            <span className="eyebrow">Step 1</span>
          </div>
          <div className="space-y-4 p-5">
            <div>
              <label htmlFor="ds-name" className="field-label">
                Dataset name
              </label>
              <input
                id="ds-name"
                type="text"
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="e.g. WM-811K Batch 01"
                className="field"
                required
              />
            </div>
            <div>
              <label htmlFor="ds-desc" className="field-label">
                Description <span className="text-slate-400">(optional)</span>
              </label>
              <input
                id="ds-desc"
                type="text"
                value={description}
                onChange={(e) => setDescription(e.target.value)}
                placeholder="Lot / wafer notes"
                className="field"
              />
            </div>
            <button type="submit" disabled={creating} className="btn-primary">
              <Plus className="h-4 w-4" />
              {creating ? "Creating…" : "Create dataset"}
            </button>
          </div>
        </form>

        {/* Chunked upload */}
        <section className="panel lg:col-span-3">
          <div className="panel-header">
            <h2 className="panel-title">Bulk upload</h2>
            <span className="eyebrow">Step 2 · 100 files / chunk</span>
          </div>
          <div className="space-y-4 p-5">
            <div>
              <label htmlFor="ds-target" className="field-label">
                Target dataset
              </label>
              <div className="relative">
                <select
                  id="ds-target"
                  value={activeTargetId ?? ""}
                  onChange={(e) => setSelectedDatasetId(Number(e.target.value))}
                  className="h-10 w-full appearance-none rounded-xl border border-slate-300 bg-gradient-to-b from-white to-slate-100 pl-3.5 pr-9 text-sm font-medium text-slate-800 shadow-[0_1px_2px_rgba(15,23,42,0.08),inset_0_1px_0_rgba(255,255,255,0.95)] transition hover:border-slate-400 focus:border-accent-500 focus:outline-none focus:ring-2 focus:ring-accent-500/20"
                >
                  {datasets.length === 0 && <option value="">Create a dataset first</option>}
                  {datasets.map((d) => (
                    <option key={d.id} value={d.id}>
                      #{d.id} — {d.name} ({d.total_images.toLocaleString()} imgs)
                    </option>
                  ))}
                </select>
                <ChevronDown className="pointer-events-none absolute right-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-500" />
              </div>
            </div>

            <input
              ref={fileInputRef}
              type="file"
              multiple
              accept=".png,.jpg,.jpeg,.bmp,.tif,.tiff,.webp,.npy"
              className="hidden"
              onChange={(e) => handleChunkedUpload(e.target.files)}
            />
            <input
              ref={folderInputRef}
              type="file"
              multiple
              // @ts-expect-error webkitdirectory is standard in Chromium/WebKit/Firefox
              webkitdirectory=""
              className="hidden"
              onChange={(e) => handleChunkedUpload(e.target.files)}
            />

            <div className="flex flex-col items-center gap-3 rounded-lg border border-dashed border-slate-900/10 bg-white/40 px-4 py-6 text-center">
              <UploadCloud className="h-7 w-7 text-accent-600" />
              <div className="text-xs text-slate-600">
                PNG, JPG, BMP, TIFF, WebP or <span className="font-mono">.npy</span> wafer maps · streams 100,000+ files
                without loading them into memory
              </div>
              <div className="flex flex-wrap justify-center gap-2">
                <button
                  type="button"
                  disabled={uploading || !activeTargetId}
                  onClick={() => fileInputRef.current?.click()}
                  className="btn-secondary"
                >
                  <UploadCloud className="h-4 w-4 text-accent-600" />
                  Select image files
                </button>
                <button
                  type="button"
                  disabled={uploading || !activeTargetId}
                  onClick={() => folderInputRef.current?.click()}
                  className="btn-secondary"
                >
                  <FolderUp className="h-4 w-4 text-accent-600" />
                  Upload folder
                </button>
              </div>
            </div>

            {uploadStats && (
              <div className="space-y-2 rounded-lg border border-slate-900/[0.06] bg-white/60 p-3">
                <div className="flex justify-between font-mono text-xs text-slate-600">
                  <span>
                    {uploading ? "Uploading" : "Done"} · chunk {uploadStats.chunksDone}/{uploadStats.totalChunks}
                  </span>
                  <span>
                    <span className="text-slate-800">{uploadStats.uploadedFiles.toLocaleString()}</span> /{" "}
                    {uploadStats.totalFiles.toLocaleString()} files
                    {uploadStats.rejectedFiles > 0 && (
                      <span className="text-mock-700"> · {uploadStats.rejectedFiles} skipped</span>
                    )}
                  </span>
                </div>
                <ProgressBar value={uploadPct} tone={uploading ? "accent" : "hw"} />
              </div>
            )}
          </div>
        </section>
      </div>

      {/* Dataset list */}
      <section className="panel flex min-h-0 flex-1 flex-col">
        <div className="panel-header shrink-0">
          <h2 className="panel-title">Managed datasets</h2>
          <span className="font-mono text-xs text-slate-500">
            {datasets.length} sets · {totalImages.toLocaleString()} imgs · {formatBytes(totalBytes)}
          </span>
        </div>
        {datasets.length === 0 ? (
          <div className="flex flex-1 items-center justify-center">
            <EmptyState
              icon={<Database className="h-5 w-5" />}
              title="No datasets yet"
              hint="Create a dataset above, then upload a folder of wafer map images to start classifying."
            />
          </div>
        ) : (
          <div className="min-h-0 flex-1 overflow-auto">
            <table className="w-full text-left text-sm">
              <thead className="border-b border-slate-900/[0.06] bg-white/40">
                <tr className="text-2xs uppercase tracking-wider text-slate-500">
                  <th className="px-5 py-2.5 font-semibold">Dataset</th>
                  <th className="px-5 py-2.5 font-semibold">Status</th>
                  <th className="px-5 py-2.5 text-right font-semibold">Images</th>
                  <th className="w-56 px-5 py-2.5 font-semibold">Processed</th>
                  <th className="px-5 py-2.5 text-right font-semibold">Storage</th>
                  <th className="px-5 py-2.5 text-right font-semibold">Actions</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-slate-900/[0.04]">
                {datasets.map((d) => {
                  const pct = d.total_images > 0 ? (d.processed_images / d.total_images) * 100 : 0;
                  return (
                    <tr key={d.id} className="transition hover:bg-slate-900/[0.02]">
                      <td className="px-5 py-3">
                        <div className="flex items-baseline gap-2">
                          <span className="font-mono text-2xs text-slate-400">#{d.id}</span>
                          <span className="font-medium text-slate-900">{d.name}</span>
                        </div>
                        {d.description && <div className="text-xs text-slate-500">{d.description}</div>}
                      </td>
                      <td className="px-5 py-3">
                        <StatusPill status={d.status} />
                      </td>
                      <td className="px-5 py-3 text-right font-mono text-slate-800 tabular-nums">
                        {d.total_images.toLocaleString()}
                      </td>
                      <td className="px-5 py-3">
                        <div className="flex items-center gap-3">
                          <div className="flex-1">
                            <ProgressBar size="sm" value={pct} tone={pct >= 100 ? "hw" : "accent"} />
                          </div>
                          <span className="w-20 text-right font-mono text-xs text-slate-600 tabular-nums">
                            {d.processed_images.toLocaleString()}
                            {d.failed_images > 0 && <span className="text-rose-700"> ·{d.failed_images}✕</span>}
                          </span>
                        </div>
                      </td>
                      <td className="px-5 py-3 text-right text-slate-600">
                        <span className="inline-flex items-center gap-1.5 font-mono text-xs">
                          <HardDrive className="h-3.5 w-3.5 text-slate-400" />
                          {formatBytes(d.storage_bytes)}
                        </span>
                      </td>
                      <td className="whitespace-nowrap px-5 py-3 text-right">
                        <div className="inline-flex gap-2">
                          <button
                            type="button"
                            onClick={() => runAction(() => platformClient.resetDataset(d.id))}
                            title="Clear predictions and restart processing"
                            className="btn-secondary btn-sm"
                          >
                            <RotateCcw className="h-3.5 w-3.5" />
                            Reset
                          </button>
                          <button
                            type="button"
                            onClick={() => {
                              if (
                                window.confirm(
                                  `Delete dataset "${d.name}" and its ${d.total_images.toLocaleString()} images? This cannot be undone.`
                                )
                              ) {
                                runAction(() => platformClient.deleteDataset(d.id));
                              }
                            }}
                            title="Delete dataset"
                            className="btn-danger btn-sm"
                          >
                            <Trash2 className="h-3.5 w-3.5" />
                            Delete
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
