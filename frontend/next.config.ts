import type { NextConfig } from "next";

// Where the FastAPI service is reachable from the Next.js server.
// docker-compose sets it to http://api:8000.
const apiUrl = process.env.API_INTERNAL_URL ?? "http://localhost:8000";

const nextConfig: NextConfig = {
  // docker-compose sets NEXT_DIST_DIR=.next-docker so the container's build
  // output never collides with (or takes ownership of) .next on the host.
  distDir: process.env.NEXT_DIST_DIR ?? ".next",
  cacheComponents: true,
  experimental: { proxyTimeout: 330000 },
  partialPrefetching: true,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
  // The browser calls /api/... on this origin and Next.js forwards it to
  // FastAPI, so session cookies stay first-party (docs/architecture.md).
  async rewrites() {
    return [{ source: "/api/:path*", destination: `${apiUrl}/api/:path*` }];
  },
};

export default nextConfig;
