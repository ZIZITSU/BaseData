import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { AttachmentList } from "@/components/attachment-list";
import { IntakePreview } from "@/components/intake-preview";
import { PriorityButton, ReReviewButton, ResolutionActions, ReturnRoutingButton, UpdateStatusButton } from "@/components/status-actions";
import { Badge, SlaBadge, StatusPill } from "@/components/status-pill";
import { Timeline } from "@/components/timeline";
import { apiGet, getCurrentUser } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { DISCARD_REASONS, PRIORITY_LABELS, ROLE_LABELS, STATUS_NAMES, type ComplaintDetail, type TimelineEntry } from "@/lib/types";
import { card, secondaryButton, textLink } from "@/lib/ui";

import { ComplaintActions } from "../complaint-actions";
import { MakePrivate } from "./make-private";
import { Composer, Thread } from "./thread";

export const metadata: Metadata = { title: "Complaint · ClearIssue" };

// One complaint, for everyone who may work on it (S2-05): the complainant,
// the Complaint Authority, the department's Management and the assigned
// worker. The API leaves out what a role may not see (internal notes for the
// complainant, an anonymous complainant's name for Management and Workers).
// The timeline comes from the action log (S3-03).
export default function ComplaintPage(props: PageProps<"/complaints/[id]">) {
  return (
    <Suspense fallback={<p className="text-muted">Loading the complaint…</p>}>
      <Complaint params={props.params} />
    </Suspense>
  );
}

const CLOSED_TO_MESSAGES = ["WITHDRAWN", "CLOSED"];

async function Complaint({ params }: { params: PageProps<"/complaints/[id]">["params"] }) {
  const { id } = await params;
  const [user, complaint, timeline] = await Promise.all([
    getCurrentUser(),
    apiGet<ComplaintDetail>(`/complaints/${encodeURIComponent(id)}`),
    apiGet<TimelineEntry[]>(`/complaints/${encodeURIComponent(id)}/timeline`),
  ]);
  const isComplainant = user.role === "COMPLAINANT";
  const earlier = complaint.revisions.slice(0, -1).reverse();
  const isOpen = !CLOSED_TO_MESSAGES.includes(complaint.status);
  const discarded = complaint.status === "DISCARDED" ? complaint.decision : null;

  return (
    <article className="flex flex-col gap-5 rounded-md border border-line bg-canvas p-4 sm:p-6">
      <div className="flex flex-wrap items-center gap-2">
        <Link href="/" className={textLink}>
          ‹ Back
        </Link>
        <span className="flex-1" />
        <span className="font-mono text-sm text-muted">{complaint.public_ref}</span>
        <StatusPill status={complaint.status} />
      </div>
      <h1 className="text-2xl font-bold tracking-tight break-words text-ink">{complaint.title}</h1>
      <div className="flex flex-wrap items-center gap-2 text-sm text-muted">
        <Badge>{complaint.visibility === "PRIVATE" ? "Private" : "Public"}</Badge>
        {complaint.is_anonymous ? <Badge>Anonymous</Badge> : null}
        {complaint.is_sensitive ? <Badge>Sensitive</Badge> : null}
        <span>{complaint.category_name}</span>
        {complaint.location ? <span>· {complaint.location}</span> : null}
      </div>

      {discarded ? (
        <section className="flex flex-col gap-1 rounded-md bg-subtle px-4 py-3">
          <h2 className="font-semibold text-ink">Discarded: {DISCARD_REASONS[discarded.reason_code!]}</h2>
          {discarded.note ? <p className="whitespace-pre-line break-words">{discarded.note}</p> : null}
        </section>
      ) : null}

      {complaint.resolution_summary ? (
        <section className="flex flex-col gap-1 rounded-md bg-resolved-bg px-4 py-3 text-resolved-fg">
          <h2 className="font-semibold">Resolution</h2>
          <p className="whitespace-pre-line break-words">{complaint.resolution_summary}</p>
          {isComplainant && complaint.status === "RESOLVED" ? (
            <p className="text-sm">Is the problem solved? If you do nothing, the complaint closes 7 days after it was resolved.</p>
          ) : null}
        </section>
      ) : null}
      {isComplainant && complaint.status === "RESOLVED" ? <ResolutionActions complaint={complaint} /> : null}
      {isComplainant && complaint.status === "DISCARDED" ? <ReReviewButton complaint={complaint} /> : null}

      <p className="whitespace-pre-line break-words">{complaint.description}</p>
      {user.role === "AUTHORITY" && complaint.intake_suggestion && (
        <IntakePreview suggestion={complaint.intake_suggestion} categoryName={complaint.intake_suggestion.category_name} />
      )}

      {complaint.attachments.length > 0 ? (
        <section className="flex flex-col gap-2">
          <h2 className="font-semibold text-ink">Attachments</h2>
          <AttachmentList complaintId={complaint.complaint_id} attachments={complaint.attachments} />
        </section>
      ) : null}

      <dl className={`${card} grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm`}>
        <dt className="text-muted">Status</dt>
        <dd>{STATUS_NAMES[complaint.status] ?? complaint.status}</dd>
        {!isComplainant ? (
          <>
            <dt className="text-muted">Filed by</dt>
            <dd>{complaint.complainant_name ?? "Anonymous"}</dd>
            <dt className="text-muted">Priority</dt>
            <dd>{PRIORITY_LABELS[complaint.priority]}</dd>
            {complaint.sla_used_pct !== null ? (
              <>
                <dt className="text-muted">SLA</dt>
                <dd className="flex flex-wrap items-center gap-2">
                  <SlaBadge usedPct={complaint.sla_used_pct} dueAt={complaint.resolution_due_at ?? complaint.review_due_at} />
                  {(complaint.resolution_due_at ?? complaint.review_due_at)
                    ? `due ${formatDateTime((complaint.resolution_due_at ?? complaint.review_due_at)!)}`
                    : null}
                  {complaint.escalation_level > 0 ? <Badge>Escalated, level {complaint.escalation_level}</Badge> : null}
                </dd>
              </>
            ) : null}
          </>
        ) : null}
        {complaint.department_name ? (
          <>
            <dt className="text-muted">Department</dt>
            <dd>{complaint.department_name}</dd>
          </>
        ) : null}
        {complaint.responsible_name ? (
          <>
            <dt className="text-muted">Responsible</dt>
            <dd>
              {complaint.responsible_name}
              {complaint.responsible_role ? `, ${ROLE_LABELS[complaint.responsible_role]}` : ""}
            </dd>
          </>
        ) : null}
        {complaint.claimed_by_name ? (
          <>
            <dt className="text-muted">Being reviewed by</dt>
            <dd>{complaint.claimed_by_name}</dd>
          </>
        ) : null}
        <dt className="text-muted">Submitted</dt>
        <dd>{formatDateTime(complaint.created_at)}</dd>
        <dt className="text-muted">Receipt hash</dt>
        <dd className="font-mono break-all">{complaint.receipt_hash}</dd>
      </dl>

      {earlier.length > 0 ? (
        <details className={card}>
          <summary className="cursor-pointer font-medium text-ink">
            Edited {earlier.length} {earlier.length === 1 ? "time" : "times"}: earlier versions
          </summary>
          <ol className="mt-3 flex flex-col gap-3">
            {earlier.map((revision) => (
              <li key={revision.revision_no} className="flex flex-col gap-1 border-t border-line pt-3">
                <span className="text-sm text-muted">
                  Version {revision.revision_no} · {formatDateTime(revision.edited_at)} · {revision.category_name}
                </span>
                <span className="font-medium break-words text-ink">{revision.title}</span>
                <span className="whitespace-pre-line break-words">{revision.description}</span>
              </li>
            ))}
          </ol>
        </details>
      ) : null}

      <Timeline entries={timeline} />

      {isComplainant && complaint.status === "SUBMITTED" ? (
        <ComplaintActions complaintId={complaint.complaint_id} publicRef={complaint.public_ref} />
      ) : null}
      {user.role === "AUTHORITY" || user.role === "MANAGEMENT" ? (
        <div className="flex flex-wrap gap-3">
          {user.role === "MANAGEMENT" ? <UpdateStatusButton complaint={complaint} className={`${secondaryButton} py-2 text-sm`} /> : null}
          {user.role === "MANAGEMENT" && complaint.status === "APPROVED" && <ReturnRoutingButton complaint={complaint} />}
          <PriorityButton
            complaint={complaint}
            current={complaint.priority}
            canLower={user.role === "MANAGEMENT"}
            className={`${secondaryButton} py-2 text-sm`}
          />
          {user.role === "AUTHORITY" && complaint.visibility === "PUBLIC" ? (
            <MakePrivate complaintId={complaint.complaint_id} publicRef={complaint.public_ref} />
          ) : null}
        </div>
      ) : null}

      <Thread complaintId={complaint.complaint_id} messages={complaint.messages} isStaff={!isComplainant} isOpen={isOpen} />

      {/* FR-SUB-11: after review starts the complainant adds, not edits. */}
      {isComplainant && isOpen && complaint.status !== "SUBMITTED" ? (
        <Composer complaintId={complaint.complaint_id} amendment />
      ) : null}
    </article>
  );
}
