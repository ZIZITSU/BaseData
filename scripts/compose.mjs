// Runs `docker compose <args>` for the npm scripts in the root package.json,
// so the same commands work on macOS, Linux and Windows without `make`.
//
// Like the Makefile it:
//   - runs the api and web containers as your own user (HOST_UID/HOST_GID),
//     so files they write into backend/ and frontend/ belong to you;
//   - creates the web container's mount points first, as you, not root.
import { spawnSync } from "node:child_process";
import { mkdirSync } from "node:fs";

const env = { ...process.env };
if (process.getuid) {
  // Not on Windows, where Docker Desktop maps file ownership itself.
  env.HOST_UID ??= String(process.getuid());
  env.HOST_GID ??= String(process.getgid());
}

mkdirSync("frontend/node_modules", { recursive: true });
mkdirSync("frontend/.next-docker", { recursive: true });

const result = spawnSync("docker", ["compose", ...process.argv.slice(2)], {
  stdio: "inherit",
  env,
});
if (result.error) {
  console.error(`Could not run docker: ${result.error.message}. Is Docker running?`);
  process.exit(1);
}
process.exit(result.status ?? 1);
