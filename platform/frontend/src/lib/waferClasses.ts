import { WAFER_CLASSES } from "../types";

export type WaferClass = (typeof WAFER_CLASSES)[number];

/** One color per WM-811K defect class, shared by every chart, chip and badge. */
export const CLASS_COLORS: Record<WaferClass, string> = {
  None: "#64748b",
  Center: "#60a5fa",
  "Edge-Loc": "#818cf8",
  "Edge-Ring": "#c084fc",
  Loc: "#f472b6",
  Scratch: "#fb923c",
  Random: "#facc15",
  Donut: "#2dd4bf",
  "Near-full": "#f87171",
};

export const CLASS_DESCRIPTIONS: Record<WaferClass, string> = {
  None: "No defect pattern",
  Center: "Cluster at wafer center",
  "Edge-Loc": "Localized at the edge",
  "Edge-Ring": "Ring along the edge",
  Loc: "Localized cluster",
  Scratch: "Linear scratch",
  Random: "Scattered random dies",
  Donut: "Ring at mid-radius",
  "Near-full": "Most dies failing",
};

export function classColor(name: string | null | undefined): string {
  if (name && name in CLASS_COLORS) return CLASS_COLORS[name as WaferClass];
  return "#475569";
}

export function isWaferClass(name: string | null | undefined): name is WaferClass {
  return !!name && (WAFER_CLASSES as readonly string[]).includes(name);
}

export function formatDuration(ms: number): string {
  if (ms < 1000) return `${ms.toFixed(0)} ms`;
  const s = ms / 1000;
  if (s < 60) return `${s.toFixed(2)} s`;
  const m = Math.floor(s / 60);
  const rem = s % 60;
  return `${m}m ${rem.toFixed(1)}s`;
}

export function formatBytes(bytes: number): string {
  if (bytes === 0) return "0 B";
  const units = ["B", "KB", "MB", "GB"];
  const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
  return `${(bytes / Math.pow(1024, i)).toFixed(1)} ${units[i]}`;
}
