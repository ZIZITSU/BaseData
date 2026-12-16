import { formatDateTime } from "@/lib/format";

// Status as a coloured pill with its label (UI-02, docs/ui-guidelines.md).

const STATUS_STYLES: Record<string, { label: string; className: string }> = {
  SUBMITTED: { label: "Pending", className: "bg-pending-bg text-pending-fg" },
  UNDER_REVIEW: { label: "Pending", className: "bg-pending-bg text-pending-fg" },
  APPROVED: { label: "Pending", className: "bg-pending-bg text-pending-fg" },
  ASSIGNED: { label: "In Progress", className: "bg-progress-bg text-progress-fg" },
  IN_PROGRESS: { label: "In Progress", className: "bg-progress-bg text-progress-fg" },
  AWAITING_VERIFICATION: { label: "In Progress", className: "bg-progress-bg text-progress-fg" },
  RESOLVED: { label: "Resolved", className: "bg-resolved-bg text-resolved-fg" },
  CLOSED: { label: "Resolved", className: "bg-resolved-bg text-resolved-fg" },
  DISCARDED: { label: "Discarded", className: "bg-closed-bg text-closed-fg" },
  WITHDRAWN: { label: "Withdrawn", className: "bg-closed-bg text-closed-fg" },
};

export function StatusPill({ status }: { status: string }) {
  const style = STATUS_STYLES[status] ?? { label: status, className: "bg-closed-bg text-closed-fg" };
  return (
    <span className={`inline-flex shrink-0 rounded-md px-1.5 py-0.5 text-xs font-medium whitespace-nowrap ${style.className}`}>
      {style.label}
    </span>
  );
}

export function Badge({ children }: { children: React.ReactNode }) {
  return (
    <span className="inline-flex shrink-0 rounded-md bg-subtle px-1.5 py-0.5 text-xs font-medium text-muted">
      {children}
    </span>
  );
}

// SLA time used (SRS 4.4, ui-guidelines): plain under 75%, amber from 75%,
// red once breached. Always as text, never colour alone.
export function SlaBadge({ usedPct, dueAt }: { usedPct: number | null; dueAt: string | null }) {
  if (usedPct === null) return null;
  const tone = usedPct >= 100 ? "text-danger" : usedPct >= 75 ? "text-pending-fg" : "text-muted";
  const label = usedPct >= 100 ? "SLA breached" : `SLA ${Math.round(usedPct)}% used`;
  return (
    <span className={`text-xs font-medium whitespace-nowrap ${tone}`} title={dueAt ? `Due ${formatDateTime(dueAt)}` : undefined}>
      {label}
    </span>
  );
}
