import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { getAdmin } from "@/lib/admin-data";
import { apiGet } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import type { ChainCheck } from "@/lib/types";

import { CheckNowButton } from "./check-now-button";

export const metadata: Metadata = { title: "Audit log · ClearIssue Admin" };

// FR-AUD-04/05: the action log's hash chain is checked daily and on demand.
// The head hash is shown so the admin can keep a copy elsewhere and later
// show that history was not rewritten.
export default function AuditPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Audit log</h1>
      <Suspense fallback={<p className="text-muted">Loading checks…</p>}>
        <Checks />
      </Suspense>
    </>
  );
}

async function Checks() {
  if (!(await getAdmin())) return <NotForYou role="Institution Admin" />;
  const checks = await apiGet<ChainCheck[]>("/admin/log-checks");
  const latest = checks[0];
  return (
    <>
      {latest?.broken_log_id ? (
        <p role="alert" className="rounded-md border border-danger px-4 py-3 font-semibold text-danger">
          The action log has been tampered with: entry {latest.broken_log_id} does not match its hash. Contact the
          platform operator.
        </p>
      ) : null}
      <section className="flex flex-col gap-2 rounded-md border border-line p-4">
        <h2 className="font-semibold text-ink">Chain head</h2>
        {latest ? (
          <>
            <p className="text-sm text-muted">
              Checked {formatDateTime(latest.checked_at)} ·{" "}
              {latest.broken_log_id ? "broken" : "intact"} · up to entry {latest.head_log_id ?? "—"}
            </p>
            <p className="font-mono text-sm break-all">{latest.head_hash ?? "The log is empty."}</p>
          </>
        ) : (
          <p className="text-muted">Not checked yet. The scheduler checks once a day.</p>
        )}
        <div>
          <CheckNowButton />
        </div>
      </section>
      {checks.length > 1 ? (
        <table className="w-full text-left text-sm">
          <thead className="border-b border-line text-muted">
            <tr>
              <th scope="col" className="py-2 font-medium">Checked</th>
              <th scope="col" className="py-2 font-medium">Result</th>
              <th scope="col" className="py-2 font-medium">Head hash</th>
            </tr>
          </thead>
          <tbody>
            {checks.slice(1).map((check) => (
              <tr key={check.check_id} className="border-b border-line">
                <td className="py-2 whitespace-nowrap">{formatDateTime(check.checked_at)}</td>
                <td className={`py-2 ${check.broken_log_id ? "font-semibold text-danger" : ""}`}>
                  {check.broken_log_id ? `Broken at entry ${check.broken_log_id}` : "Intact"}
                </td>
                <td className="py-2 font-mono break-all">{check.head_hash ?? "—"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      ) : null}
    </>
  );
}
