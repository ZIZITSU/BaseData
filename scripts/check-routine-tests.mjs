// TH-01: every function, procedure and trigger of the schema is named in at
// least one pgTAP test (db/tests/*.sql). Run with `npm run test:routines`
// (part of `npm test`), after the database is up and migrated.
//
// Functions that only implement a trigger are covered by the trigger's
// name; extension functions (pgcrypto, pgTAP) are not ours and are skipped.
import { spawnSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";

const sql = `
SELECT p.proname FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace AND n.nspname = 'public'
WHERE p.prorettype <> 'trigger'::regtype
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
UNION
SELECT t.tgname FROM pg_trigger t
JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
WHERE NOT t.tgisinternal
ORDER BY 1`;

const result = spawnSync(
  "node",
  ["scripts/compose.mjs", "exec", "-T", "db", "psql", "-X", "-At", "-v", "ON_ERROR_STOP=1", "-c", sql],
  { encoding: "utf8" },
);
if (result.status !== 0) {
  console.error(result.stderr || "Could not read the routines. Is the database running (npm start)?");
  process.exit(1);
}
const routines = result.stdout.split("\n").filter(Boolean);

const tests = readdirSync("db/tests")
  .filter((file) => file.endsWith(".sql") || file.endsWith(".psql"))
  .map((file) => readFileSync(`db/tests/${file}`, "utf8"))
  .join("\n");

const missing = routines.filter((name) => !new RegExp(`\\b${name}\\b`).test(tests));
if (missing.length > 0) {
  console.error(`No pgTAP test names these ${missing.length} routines or triggers:\n  ${missing.join("\n  ")}`);
  process.exit(1);
}
console.log(`All ${routines.length} functions, procedures and triggers are named in a pgTAP test.`);
