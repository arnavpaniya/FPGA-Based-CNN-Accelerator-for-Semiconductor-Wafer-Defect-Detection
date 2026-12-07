/** @type {import('next').NextConfig} */
const nextConfig = {
  // Next's gzip buffers proxied responses, which holds back the /api/events SSE
  // stream (live job progress) until the connection closes. Leave compression
  // to a fronting reverse proxy instead.
  compress: false,
  experimental: {
    middlewareClientMaxBodySize: "4gb",
  },
  async rewrites() {
    const backendUrl = process.env.NEXT_PUBLIC_BACKEND_URL || "http://127.0.0.1:8000";
    return [
      {
        source: "/api/:path*",
        destination: `${backendUrl}/api/:path*`,
      },
    ];
  },
};

export default nextConfig;
