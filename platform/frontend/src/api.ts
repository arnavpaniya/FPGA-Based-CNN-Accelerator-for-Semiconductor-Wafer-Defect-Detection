import type { DashboardSummary, Dataset, FPGAStatus, InferenceJob, WaferImageItem } from "./types";

const BASE = "/api";

async function jsonFetch<T>(url: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${BASE}${url}`, init);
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

export const api = {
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
  deleteDataset: (id: number) => jsonFetch<{ deleted: boolean }>(`/datasets/${id}`, { method: "DELETE" }),
  resetDataset: (id: number) => jsonFetch<{ status: string }>(`/datasets/${id}/reset`, { method: "POST" }),
  completeUpload: (id: number) =>
    jsonFetch<{ status: string }>(`/datasets/${id}/complete-upload`, { method: "POST" }),

  uploadChunk: async (datasetId: number, files: File[]) => {
    const form = new FormData();
    for (const file of files) {
      form.append("files", file, file.webkitRelativePath || file.name);
    }
    return jsonFetch<{
      accepted: number;
      rejected: { filename: string; reason: string }[];
      total_images: number;
      storage_bytes: number;
    }>(`/datasets/${datasetId}/upload-chunk`, {
      method: "POST",
      body: form,
    });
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

  getImageDetail: (imageId: number) => jsonFetch<WaferImageItem>(`/images/${imageId}`),
  imageRawUrl: (imageId: number) => `${BASE}/images/${imageId}/raw`,
};
