import { defineConfig } from "@playwright/test";

// TH-02: end-to-end tests against the running dev stack (`npm start`, which
// also loads the seed accounts). Run with `npm run test:e2e` at the root.
export default defineConfig({
  testDir: "./tests",
  timeout: 90_000,
  expect: { timeout: 10_000 },
  fullyParallel: false,
  workers: 1,
  reporter: [["list"]],
  use: {
    baseURL: process.env.E2E_BASE_URL ?? "http://localhost:3000",
    trace: "retain-on-failure",
  },
});
