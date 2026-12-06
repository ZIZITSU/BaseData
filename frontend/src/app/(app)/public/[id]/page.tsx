import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { PublicCommentForm, ReportButton } from "@/components/feed-actions";
import { FeedCard } from "@/components/feed-card";
import { apiGet } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import { STATUS_NAMES, type FeedDetail } from "@/lib/types";
import { card, textLink } from "@/lib/ui";

export const metadata: Metadata = { title: "Public complaint · ClearIssue" };

// FR-PUB-02, FR-PUB-05: one feed complaint with its status timeline and
// public comments.
export default function PublicComplaintPage(props: PageProps<"/public/[id]">) {
  return (
    <Suspense fallback={<p className="text-muted">Loading the complaint…</p>}>
      <PublicComplaint params={props.params} />
    </Suspense>
  );
}

async function PublicComplaint({ params }: { params: PageProps<"/public/[id]">["params"] }) {
  const { id } = await params;
  const complaint = await apiGet<FeedDetail>(`/public/complaints/${encodeURIComponent(id)}`);
  return (
    <>
      <Link href="/public" className={`${textLink} self-start`}>
        ‹ Public complaints
      </Link>
      <FeedCard complaint={complaint} full />
      {complaint.is_mine ? null : <ReportButton complaintId={complaint.complaint_id} />}

      <section className={card}>
        <h2 className="mb-3 font-semibold text-ink">Timeline</h2>
        <ol className="flex flex-col gap-2 border-l border-line pl-4">
          {complaint.timeline.map((step) => (
            <li key={step.created_at + step.new_status} className="flex flex-col">
              <span className="font-medium text-ink">{STATUS_NAMES[step.new_status] ?? step.new_status}</span>
              <span className="text-sm text-muted">
                {formatDateTime(step.created_at)}
                {complaint.department_name && step.new_status !== "SUBMITTED" ? ` · ${complaint.department_name}` : ""}
              </span>
            </li>
          ))}
        </ol>
      </section>

      <section id="comments" className="flex flex-col gap-3">
        <h2 className="font-semibold text-ink">Comments ({complaint.comments.filter((c) => !c.is_hidden).length})</h2>
        {complaint.comments.length === 0 ? <p className="text-muted">No comments yet.</p> : null}
        <ul className="flex flex-col gap-3">
          {complaint.comments.map((comment) => (
            <li key={comment.comment_id} className={`${card} flex flex-col gap-1 ${comment.is_hidden ? "opacity-70" : ""}`}>
              <span className="text-sm text-muted">
                <span className="font-medium text-ink">{comment.author_name}</span>
                {comment.is_complainant ? " · complainant" : ""} · {formatDateTime(comment.created_at)}
              </span>
              {comment.is_hidden ? (
                <span className="text-sm font-medium text-danger">Hidden by moderation: {comment.hidden_reason}</span>
              ) : null}
              <p className="break-words whitespace-pre-line">{comment.body}</p>
              {comment.is_mine || comment.is_hidden ? null : (
                <span>
                  <ReportButton complaintId={complaint.complaint_id} commentId={comment.comment_id} />
                </span>
              )}
            </li>
          ))}
        </ul>
        <PublicCommentForm complaintId={complaint.complaint_id} />
      </section>
    </>
  );
}
