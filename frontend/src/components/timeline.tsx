import { formatDateTime } from "@/lib/format";
import { ROLE_LABELS, STATUS_NAMES, type TimelineEntry } from "@/lib/types";

// FR-AUD-08: a complaint's history, straight from the action log. The
// database leaves out what the viewer may not see.
const ACTIONS: Record<string, string> = {
  SUBMITTED: "Submitted",
  EDITED: "Edited (earlier version kept)",
  WITHDRAWN: "Withdrawn",
  AMENDED: "Information added",
  CLAIMED: "Claimed for review",
  APPROVED: "Approved and routed",
  DISCARDED: "Discarded",
  RE_REVIEW_REQUESTED: "Re-review requested",
  ROUTING_RETURNED: "Returned for routing",
  ASSIGNED: "Worker assigned",
  UNASSIGNED: "Worker unassigned",
  STATUS_CHANGED: "Status changed",
  RESOLVED: "Resolved",
  REOPENED: "Reopened",
  CLOSED: "Closed",
  COMMENTED: "Message",
  HIDDEN: "Content hidden by moderation",
  VISIBILITY_CHANGED: "Visibility changed",
  UPVOTED: "Upvoted",
  SLA_WARNING: "SLA warning (75% used)",
  ESCALATED: "Escalated",
  PRIORITY_CHANGED: "Priority changed",
  BREAK_GLASS: "Break-glass access",
};

export function Timeline({ entries }: { entries: TimelineEntry[] }) {
  if (entries.length === 0) return null;
  return (
    <details className="rounded-md border border-line p-4">
      <summary className="cursor-pointer font-medium text-ink">Timeline ({entries.length})</summary>
      <ol className="mt-3 flex flex-col gap-3 border-l border-line pl-4">
        {entries.map((entry) => {
          const note = typeof entry.details.note === "string" ? entry.details.note : null;
          return (
            <li key={entry.log_id} className="flex flex-col gap-0.5">
              <span className="font-medium text-ink">
                {ACTIONS[entry.action_type] ?? entry.action_type}
                {entry.new_status && entry.new_status !== entry.prev_status
                  ? ` → ${STATUS_NAMES[entry.new_status] ?? entry.new_status}`
                  : ""}
              </span>
              <span className="text-sm text-muted">
                {formatDateTime(entry.created_at)} ·{" "}
                {entry.actor_role === "SYSTEM"
                  ? "ClearIssue"
                  : [entry.actor_name, ROLE_LABELS[entry.actor_role as keyof typeof ROLE_LABELS]].filter(Boolean).join(", ")}
              </span>
              {note ? <span className="text-sm break-words whitespace-pre-line">{note}</span> : null}
            </li>
          );
        })}
      </ol>
    </details>
  );
}
