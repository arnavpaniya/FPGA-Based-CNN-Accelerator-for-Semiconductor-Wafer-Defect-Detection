export const WAFER_CLASSES = [
  "None",
  "Center",
  "Edge-Loc",
  "Edge-Ring",
  "Loc",
  "Scratch",
  "Random",
  "Donut",
  "Near-full",
] as const;

export interface FPGAStatus {
  connected: boolean;
  board: string;
  clock_mhz: number;
  bitstream_loaded: boolean;
  bridge_url: string;
  error?: string;
}

export interface InferenceJob {
  id: number;
  dataset_id: number;
  status: "queued" | "running" | "paused" | "completed" | "cancelled" | "failed";
  inference_mode: "software_mock" | "fpga_pynq_z2";
  batch_size: number;
  total_target: number;
  processed_count: number;
  success_count: number;
  failed_count: number;
  current_image_id: number | null;
  current_filename: string | null;
  avg_latency_ms: number;
  total_elapsed_ms: number;
}

export interface DashboardSummary {
  total_uploaded: number;
  total_processed: number;
  pending_processing: number;
  successful_inferences: number;
  failed_inferences: number;
  progress_pct: number;
  avg_latency_ms: number;
  total_processing_time_ms: number;
  class_distribution: { name: string; count: number }[];
  mode_breakdown: { fpga_pynq_z2: number; software_mock: number };
  fpga_status: FPGAStatus;
  active_job: InferenceJob | null;
}

export interface Dataset {
  id: number;
  name: string;
  description: string;
  status: string;
  total_images: number;
  processed_images: number;
  failed_images: number;
  storage_bytes: number;
  created_at: string | null;
}

export interface WaferImageItem {
  id: number;
  dataset_id: number;
  filename: string;
  format?: string;
  file_size_bytes?: number;
  status: "pending" | "processing" | "success" | "failed" | "unclassified";
  predicted_class: string | null;
  ground_truth_label: string | null;
  confidence_score: number | null;
  inference_latency_ms: number | null;
  inference_mode: "fpga_pynq_z2" | "software_mock" | null;
  error_message: string | null;
  job_id?: number | null;
  processed_at: string | null;
}
