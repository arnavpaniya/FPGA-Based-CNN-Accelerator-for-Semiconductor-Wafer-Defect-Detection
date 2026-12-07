import { useRef, useState } from "react";
import { FolderUp, Plus, RotateCcw, Trash2, UploadCloud, HardDrive } from "lucide-react";
import { api } from "../api";
import type { Dataset } from "../types";

const CHUNK_SIZE = 100;
const MAX_CONCURRENT_CHUNKS = 3;

function formatBytes(bytes: number): string {
  if (bytes === 0) return "0 B";
  const units = ["B", "KB", "MB", "GB"];
  const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
  return `${(bytes / Math.pow(1024, i)).toFixed(1)} ${units[i]}`;
}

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
  const [uploadStats, setUploadStats] = useState<{
    totalFiles: number;
    uploadedFiles: number;
    rejectedFiles: number;
    chunksDone: number;
    totalChunks: number;
  } | null>(null);
  const [error, setError] = useState<string | null>(null);

  const fileInputRef = useRef<HTMLInputElement>(null);
  const folderInputRef = useRef<HTMLInputElement>(null);

  const activeTargetId = selectedDatasetId ?? datasets[0]?.id ?? null;

  async function handleCreate(e: React.FormEvent) {
    e.preventDefault();
    if (!name.trim()) return;
    setCreating(true);
    setError(null);
    try {
      const ds = await api.createDataset(name.trim(), description.trim());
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
    const totalFiles = fileList.length;
    const totalChunks = Math.ceil(totalFiles / CHUNK_SIZE);
    let uploadedFiles = 0;
    let rejectedFiles = 0;
    let chunksDone = 0;

    setUploadStats({ totalFiles, uploadedFiles: 0, rejectedFiles: 0, chunksDone: 0, totalChunks });

    try {
      // Build chunk index ranges without copying all File bytes into memory
      const chunkIndices: number[] = [];
      for (let i = 0; i < totalChunks; i++) chunkIndices.push(i);

      let cursor = 0;
      const worker = async () => {
        while (cursor < chunkIndices.length) {
          const idx = chunkIndices[cursor++];
          const start = idx * CHUNK_SIZE;
          const end = Math.min(start + CHUNK_SIZE, totalFiles);
          const slice: File[] = [];
          for (let j = start; j < end; j++) {
            const f = fileList.item(j);
            if (f) slice.push(f);
          }
          const res = await api.uploadChunk(activeTargetId, slice);
          uploadedFiles += res.accepted;
          rejectedFiles += res.rejected.length;
          chunksDone += 1;
          setUploadStats({ totalFiles, uploadedFiles, rejectedFiles, chunksDone, totalChunks });
        }
      };

      const workers = Array.from({ length: Math.min(MAX_CONCURRENT_CHUNKS, totalChunks) }, () => worker());
      await Promise.all(workers);
      await api.completeUpload(activeTargetId);
      onRefresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setUploading(false);
      if (fileInputRef.current) fileInputRef.current.value = "";
      if (folderInputRef.current) folderInputRef.current.value = "";
    }
  }

  return (
    <div className="space-y-6">
      {error && (
        <div className="rounded-lg border border-rose-500/40 bg-rose-950/40 px-4 py-3 text-sm text-rose-200">
          {error}
        </div>
      )}

      {/* Create Dataset + Chunked Upload */}
      <div className="grid grid-cols-1 gap-6 lg:grid-cols-2">
        <form
          onSubmit={handleCreate}
          className="rounded-xl border border-slate-800 bg-slate-900/70 p-5 space-y-4"
        >
          <h3 className="text-base font-semibold text-slate-100">Create New Dataset</h3>
          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">Dataset Name</label>
            <input
              type="text"
              value={name}
              onChange={(e) => setName(e.target.value)}
              placeholder="e.g. WM-811K Batch 01"
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-sky-500 focus:outline-none"
              required
            />
          </div>
          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">Description</label>
            <input
              type="text"
              value={description}
              onChange={(e) => setDescription(e.target.value)}
              placeholder="Optional lot / wafer notes"
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100 focus:border-sky-500 focus:outline-none"
            />
          </div>
          <button
            type="submit"
            disabled={creating}
            className="inline-flex items-center gap-2 rounded-lg bg-sky-600 px-4 py-2 text-sm font-medium text-white hover:bg-sky-500 disabled:opacity-50"
          >
            <Plus className="h-4 w-4" />
            {creating ? "Creating..." : "Create Dataset"}
          </button>
        </form>

        <div className="rounded-xl border border-slate-800 bg-slate-900/70 p-5 space-y-4">
          <div className="flex items-center justify-between">
            <h3 className="text-base font-semibold text-slate-100">
              Chunked Bulk Upload (100,000+ Ready)
            </h3>
            <span className="text-xs text-slate-400">{CHUNK_SIZE} files/chunk</span>
          </div>
          <div>
            <label className="block text-xs font-medium text-slate-400 mb-1">Target Dataset</label>
            <select
              value={activeTargetId ?? ""}
              onChange={(e) => setSelectedDatasetId(Number(e.target.value))}
              className="w-full rounded-lg border border-slate-700 bg-slate-950 px-3 py-2 text-sm text-slate-100"
            >
              {datasets.length === 0 && <option value="">Create a dataset first</option>}
              {datasets.map((d) => (
                <option key={d.id} value={d.id}>
                  #{d.id} — {d.name} ({d.total_images.toLocaleString()} imgs)
                </option>
              ))}
            </select>
          </div>

          <div className="flex flex-wrap gap-3">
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

            <button
              type="button"
              disabled={uploading || !activeTargetId}
              onClick={() => fileInputRef.current?.click()}
              className="inline-flex items-center gap-2 rounded-lg border border-slate-700 bg-slate-800 px-4 py-2 text-sm font-medium text-slate-100 hover:bg-slate-700 disabled:opacity-50"
            >
              <UploadCloud className="h-4 w-4 text-sky-400" />
              Select Image Files
            </button>

            <button
              type="button"
              disabled={uploading || !activeTargetId}
              onClick={() => folderInputRef.current?.click()}
              className="inline-flex items-center gap-2 rounded-lg border border-slate-700 bg-slate-800 px-4 py-2 text-sm font-medium text-slate-100 hover:bg-slate-700 disabled:opacity-50"
            >
              <FolderUp className="h-4 w-4 text-indigo-400" />
              Upload Folder (100k+)
            </button>
          </div>

          {uploadStats && (
            <div className="rounded-lg border border-slate-800 bg-slate-950 p-3 space-y-2">
              <div className="flex justify-between text-xs text-slate-300">
                <span>
                  Chunk {uploadStats.chunksDone} / {uploadStats.totalChunks}
                </span>
                <span>
                  {uploadStats.uploadedFiles.toLocaleString()} / {uploadStats.totalFiles.toLocaleString()} uploaded
                  {uploadStats.rejectedFiles > 0 ? ` (${uploadStats.rejectedFiles} skipped)` : ""}
                </span>
              </div>
              <div className="h-2 w-full overflow-hidden rounded-full bg-slate-800">
                <div
                  className="h-full bg-sky-500 transition-all"
                  style={{
                    width: `${Math.round((uploadStats.chunksDone / uploadStats.totalChunks) * 100)}%`,
                  }}
                />
              </div>
            </div>
          )}
        </div>
      </div>

      {/* Dataset List */}
      <div className="rounded-xl border border-slate-800 bg-slate-900/70 overflow-hidden">
        <div className="border-b border-slate-800 px-5 py-3.5 flex items-center justify-between">
          <h3 className="text-base font-semibold text-slate-100">Managed Datasets</h3>
          <span className="text-xs text-slate-400">{datasets.length} datasets</span>
        </div>
        <div className="overflow-x-auto">
          <table className="w-full text-left text-sm">
            <thead className="border-b border-slate-800 bg-slate-950/60 text-xs uppercase text-slate-400">
              <tr>
                <th className="px-5 py-3">Dataset</th>
                <th className="px-5 py-3">Status</th>
                <th className="px-5 py-3">Images</th>
                <th className="px-5 py-3">Processed</th>
                <th className="px-5 py-3">Storage</th>
                <th className="px-5 py-3 text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-slate-800">
              {datasets.length === 0 ? (
                <tr>
                  <td colSpan={6} className="px-5 py-8 text-center text-slate-500">
                    No datasets created yet. Create one above and upload wafer images.
                  </td>
                </tr>
              ) : (
                datasets.map((d) => (
                  <tr key={d.id} className="hover:bg-slate-800/40">
                    <td className="px-5 py-3.5">
                      <div className="font-medium text-slate-100">{d.name}</div>
                      {d.description && <div className="text-xs text-slate-400">{d.description}</div>}
                    </td>
                    <td className="px-5 py-3.5">
                      <span className="rounded-full bg-slate-800 px-2.5 py-0.5 text-xs font-medium text-slate-200">
                        {d.status}
                      </span>
                    </td>
                    <td className="px-5 py-3.5 font-mono text-slate-200">
                      {d.total_images.toLocaleString()}
                    </td>
                    <td className="px-5 py-3.5 font-mono text-slate-300">
                      {d.processed_images.toLocaleString()}
                    </td>
                    <td className="px-5 py-3.5 text-slate-300">
                      <span className="inline-flex items-center gap-1.5">
                        <HardDrive className="h-3.5 w-3.5 text-slate-400" />
                        {formatBytes(d.storage_bytes)}
                      </span>
                    </td>
                    <td className="px-5 py-3.5 text-right space-x-2">
                      <button
                        type="button"
                        onClick={async () => {
                          await api.resetDataset(d.id);
                          onRefresh();
                        }}
                        title="Reset & restart processing"
                        className="inline-flex items-center gap-1 rounded-md border border-slate-700 px-2.5 py-1 text-xs text-slate-200 hover:bg-slate-800"
                      >
                        <RotateCcw className="h-3.5 w-3.5" />
                        Reset
                      </button>
                      <button
                        type="button"
                        onClick={async () => {
                          await api.deleteDataset(d.id);
                          onRefresh();
                        }}
                        title="Delete dataset"
                        className="inline-flex items-center gap-1 rounded-md border border-rose-500/40 px-2.5 py-1 text-xs text-rose-300 hover:bg-rose-950/50"
                      >
                        <Trash2 className="h-3.5 w-3.5" />
                        Delete
                      </button>
                    </td>
                  </tr>
                ))
              )}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
