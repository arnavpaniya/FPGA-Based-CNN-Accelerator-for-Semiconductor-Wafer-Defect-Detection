/** @type {import('tailwindcss').Config} */
module.exports = {
  content: ["./src/**/*.{js,ts,jsx,tsx,mdx}"],
  theme: {
    extend: {
      colors: {
        // Fab-console surfaces (deep blue-graphite)
        ink: {
          950: "#05080f",
          900: "#0a0f1a",
          850: "#0e1522",
          800: "#131c2c",
          700: "#1c2840",
          600: "#2a3a57",
        },
        // Primary accent: wafer-inspection cyan
        accent: {
          50: "#ecfaff",
          300: "#7dd8f5",
          400: "#3cc3ee",
          500: "#14a8d8",
          600: "#0b87b3",
          700: "#086a8e",
        },
        // Execution target semantics, used everywhere a result's origin is shown
        hw: { 300: "#6ee7b7", 400: "#34d399", 500: "#10b981", 600: "#059669", 700: "#047857" },
        mock: { 300: "#fcd34d", 400: "#fbbf24", 500: "#f59e0b", 600: "#d97706", 700: "#b45309" },
      },
      fontFamily: {
        sans: [
          "Affinik",
          "Inter",
          "ui-sans-serif",
          "system-ui",
          "-apple-system",
          "BlinkMacSystemFont",
          "Segoe UI",
          "Roboto",
          "sans-serif",
        ],
        mono: [
          "JetBrains Mono",
          "SF Mono",
          "ui-monospace",
          "Menlo",
          "Consolas",
          "monospace",
        ],
      },
      fontSize: {
        "2xs": ["0.6875rem", { lineHeight: "1rem" }],
      },
      boxShadow: {
        panel: "0 1px 2px rgba(15,23,42,0.06), 0 8px 24px -12px rgba(15,23,42,0.25)",
      },
    },
  },
  plugins: [],
};
