import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { StatusPill } from "@/components/status-pill";
import { getAdmin } from "@/lib/admin-data";
import { apiGet } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { PRIORITY_LABELS, STATUS_NAMES, type Escalation } from "@/lib/types";

export const metadata: Metadata = { title: "Escalations · ClearIssue Admin" };

// SRS 4.4: complaints at escalation level 2 (150% of the SLA used, or still
// unassigned 4 working hours after level 1). The admin follows them up with
// the department; escalation never reassigns (FR-SLA-06).
export default function EscalationsPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Escalations</h1>
      <Suspense fallback={<p className="text-muted">Loading escalations…</p>}>
        <Escalations />
      </Suspense>
    </>
  );
}

async function Escalations() {
  if (!(await getAdmin())) return <NotForYou role="Institution Admin" />;
  const rows = await apiGet<Escalation[]>("/admin/escalations");
  if (rows.length === 0) return <p className="rounded-md bg-subtle px-4 py-3">No complaint is escalated to you.</p>;
  return (
    <table className="w-full text-left">
      <thead className="border-b border-line text-sm text-muted">
        <tr>
          <th scope="col" className="py-2 font-medium">ID</th>
          <th scope="col" className="py-2 font-medium">Title</th>
          <th scope="col" className="py-2 font-medium">Department</th>
          <th scope="col" className="py-2 font-medium">Priority</th>
          <th scope="col" className="py-2 font-medium">Status</th>
          <th scope="col" className="py-2 font-medium">Escalated</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((row) => (
          <tr key={row.complaint_id} className="border-b border-line align-top">
            <td className="py-2.5 font-mono text-sm whitespace-nowrap text-muted">{row.public_ref}</td>
            <td className="max-w-80 py-2.5 break-words">{row.title}</td>
            <td className="py-2.5">{row.department_name ?? "Not routed yet"}</td>
            <td className="py-2.5">{PRIORITY_LABELS[row.priority]}</td>
            <td className="py-2.5">
              <span className="flex flex-wrap items-center gap-1.5">
                <StatusPill status={row.status} />
                <span className="text-sm text-muted">{STATUS_NAMES[row.status]}</span>
              </span>
            </td>
            <td className="py-2.5 text-sm whitespace-nowrap">{row.escalated_at ? formatDateTime(row.escalated_at) : "—"}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}
