import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "FPGA CNN Accelerator",
  description: "FPGA-based CNN accelerator dashboard for semiconductor wafer defect classification",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="min-h-screen font-sans text-slate-900 antialiased selection:bg-accent-500/30">
        {children}
      </body>
    </html>
  );
}
