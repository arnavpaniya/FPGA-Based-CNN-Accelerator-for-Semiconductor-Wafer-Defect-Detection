import type { DashboardSummary, Dataset, FPGAStatus, InferenceJob, WaferImageItem } from "../types";

const BASE = "/api";
const DEFAULT_CHUNK_SIZE = 100;
const DEFAULT_CHUNK_MAX_BYTES = 32 * 1024 * 1024;
const DEFAULT_CONCURRENCY = 3;

function getDirectApiBase(): string {
  const configured = process.env.NEXT_PUBLIC_BACKEND_URL;
  if (configured) {
    return `${configured.replace(/\/$/, "")}/api`;
  }
  if (typeof window !== "undefined") {
    return `${window.location.protocol}//${window.location.hostname}:8000/api`;
  }
  return BASE;
}

export interface ChunkUploadProgress {
  totalFiles: number;
  uploadedFiles: number;
  rejectedFiles: number;
  chunksDone: number;
  totalChunks: number;
}

async function jsonFetch<T>(url: string, init?: RequestInit, base: string = BASE): Promise<T> {
  const res = await fetch(`${base}${url}`, init);
  if (!res.ok) {
    const text = await res.text();
    let msg = text;
    try {
      const parsed = JSON.parse(text);
      msg = parsed.detail || text;
    } catch {
      // keep raw text
    }
    throw new Error(msg || `HTTP ${res.status}`);
  }
  return res.json();
}

export const platformClient = {
  getSummary: (datasetId?: number | null) =>
    jsonFetch<DashboardSummary>(
      datasetId ? `/dashboard/summary?dataset_id=${datasetId}` : "/dashboard/summary"
    ),

  getFpgaStatus: () => jsonFetch<FPGAStatus>("/fpga/status"),
  listDatasets: () => jsonFetch<Dataset[]>("/datasets"),

  createDataset: (name: string, description: string) =>
    jsonFetch<Dataset>("/datasets", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name, description }),
    }),

  deleteDataset: (id: number) =>
    jsonFetch<{ deleted: boolean }>(`/datasets/${id}`, { method: "DELETE" }),

  resetDataset: (id: number) =>
    jsonFetch<{ status: string }>(`/datasets/${id}/reset`, { method: "POST" }),

  /**
   * Streams a FileList of up to 100,000+ files in bounded chunks without copying all bytes into RAM.
   */
  uploadDatasetFiles: async (
    datasetId: number,
    fileList: FileList,
    onProgress: (progress: ChunkUploadProgress) => void,
    chunkSize = DEFAULT_CHUNK_SIZE,
    concurrency = DEFAULT_CONCURRENCY,
    maxChunkBytes = DEFAULT_CHUNK_MAX_BYTES
  ): Promise<ChunkUploadProgress> => {
    const totalFiles = fileList.length;
    const chunks: Array<[number, number]> = [];
    let i = 0;
    while (i < totalFiles) {
      const start = i;
      let bytes = 0;
      while (i < totalFiles && i - start < chunkSize) {
        const f = fileList.item(i);
        const size = f ? f.size : 0;
        if (i > start && bytes + size > maxChunkBytes) {
          break;
        }
        bytes += size;
        i++;
      }
      chunks.push([start, i]);
    }

    const totalChunks = chunks.length;
    let uploadedFiles = 0;
    let rejectedFiles = 0;
    let chunksDone = 0;

    onProgress({ totalFiles, uploadedFiles, rejectedFiles, chunksDone, totalChunks });

    const uploadBase = getDirectApiBase();
    let cursor = 0;
    const runWorker = async () => {
      while (cursor < totalChunks) {
        const idx = cursor++;
        const [start, end] = chunks[idx];
        const form = new FormData();
        for (let j = start; j < end; j++) {
          const f = fileList.item(j);
          if (f) form.append("files", f, f.webkitRelativePath || f.name);
        }
        const res = await jsonFetch<{ accepted: number; rejected: { filename: string }[] }>(
          `/datasets/${datasetId}/upload-chunk`,
          { method: "POST", body: form },
          uploadBase
        );
        uploadedFiles += res.accepted;
        rejectedFiles += res.rejected.length;
        chunksDone += 1;
        onProgress({ totalFiles, uploadedFiles, rejectedFiles, chunksDone, totalChunks });
      }
    };

    const workers = Array.from({ length: Math.min(concurrency, totalChunks) }, () => runWorker());
    await Promise.all(workers);
    await jsonFetch<{ status: string }>(`/datasets/${datasetId}/complete-upload`, { method: "POST" });

    return { totalFiles, uploadedFiles, rejectedFiles, chunksDone, totalChunks };
  },

  listJobs: (datasetId?: number | null) =>
    jsonFetch<InferenceJob[]>(datasetId ? `/jobs?dataset_id=${datasetId}` : "/jobs"),

  createJob: (payload: {
    dataset_id: number;
    inference_mode: "software_mock" | "fpga_pynq_z2";
    batch_size: number;
    max_images?: number;
  }) =>
    jsonFetch<InferenceJob>("/jobs", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    }),

  pauseJob: (jobId: number) => jsonFetch(`/jobs/${jobId}/pause`, { method: "POST" }),
  resumeJob: (jobId: number) => jsonFetch(`/jobs/${jobId}/resume`, { method: "POST" }),
  cancelJob: (jobId: number) => jsonFetch(`/jobs/${jobId}/cancel`, { method: "POST" }),

  listImages: (params: {
    datasetId: number;
    page: number;
    pageSize: number;
    status?: string;
    predictedClass?: string;
    search?: string;
  }) => {
    const qs = new URLSearchParams({
      page: String(params.page),
      page_size: String(params.pageSize),
    });
    if (params.status) qs.set("status", params.status);
    if (params.predictedClass) qs.set("predicted_class", params.predictedClass);
    if (params.search) qs.set("search", params.search);
    return jsonFetch<{ total: number; page: number; page_size: number; items: WaferImageItem[] }>(
      `/datasets/${params.datasetId}/images?${qs.toString()}`
    );
  },

  imageRawUrl: (imageId: number) => `${BASE}/images/${imageId}/raw`,

  subscribeEvents: (onJobUpdate: (job: InferenceJob) => void): (() => void) => {
    const es = new EventSource(`${BASE}/events`);
    es.onmessage = (ev) => {
      try {
        const msg = JSON.parse(ev.data);
        if (msg.type === "job_update" && msg.data) {
          onJobUpdate(msg.data as InferenceJob);
        }
      } catch {
        // ignore keepalives
      }
    };
    return () => es.close();
  },
};
