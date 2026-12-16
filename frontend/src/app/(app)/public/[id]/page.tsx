import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { PublicCommentForm, ReplyButton, ReportButton } from "@/components/feed-actions";
import { FeedCard } from "@/components/feed-card";
import { apiGet } from "@/lib/api";
import { formatAgo, formatDateTime } from "@/lib/format";
import { STATUS_NAMES, type FeedDetail, type PublicComment } from "@/lib/types";
import { card } from "@/lib/ui";

export const metadata: Metadata = { title: "Public complaint · ClearIssue" };

// Replies indent up to this depth; deeper replies line up with their parent.
const MAX_INDENT = 6;

// FR-PUB-02, FR-PUB-05: one feed complaint as a post, its comments as
// threads, and its status timeline beside it on a desktop (above the
// comments on a phone).
export default function PublicComplaintPage(props: PageProps<"/public/[id]">) {
  return (
    <div data-wide>
      <Suspense fallback={<p className="text-muted">Loading the complaint…</p>}>
        <PublicComplaint params={props.params} />
      </Suspense>
    </div>
  );
}

type Thread = PublicComment & { replies: Thread[] };

/** The flat list as threads, oldest first. A reply whose parent is not in
 * the list (hidden by moderation) is shown at the top level. */
function threads(comments: PublicComment[]): Thread[] {
  const byId = new Map(comments.map((c) => [c.comment_id, { ...c, replies: [] as Thread[] }]));
  const roots: Thread[] = [];
  for (const node of byId.values()) {
    const parent = node.parent_comment_id === null ? undefined : byId.get(node.parent_comment_id);
    (parent ? parent.replies : roots).push(node);
  }
  return roots;
}

async function PublicComplaint({ params }: { params: PageProps<"/public/[id]">["params"] }) {
  const { id } = await params;
  const complaint = await apiGet<FeedDetail>(`/public/complaints/${encodeURIComponent(id)}`);
  const visible = complaint.comments.filter((c) => !c.is_hidden).length;
  return (
    <div className="grid items-start gap-4 lg:grid-cols-[minmax(0,1fr)_17rem] lg:gap-8">
      <div className="flex min-w-0 flex-col gap-3 lg:col-start-1">
        <Link href="/public" className="self-start rounded-md px-1.5 py-0.5 text-sm text-muted transition-colors hover:bg-subtle hover:text-ink">
          ‹ Public complaints
        </Link>
        <FeedCard complaint={complaint} full />
      </div>

      <aside className="flex flex-col gap-4 lg:sticky lg:top-20 lg:col-start-2 lg:row-span-2 lg:row-start-1">
        <section className={card}>
          <h2 className="mb-3 text-xs font-medium text-muted">Status history</h2>
          <ol className="flex flex-col gap-3 border-l-2 border-line pl-4">
            {complaint.timeline.map((step) => (
              <li key={step.created_at + step.new_status} className="relative flex flex-col">
                <span aria-hidden="true" className="absolute top-1.5 -left-[1.36rem] size-2.5 rounded-full bg-brand" />
                <span className="text-sm font-medium text-ink">{STATUS_NAMES[step.new_status] ?? step.new_status}</span>
                <span className="text-xs text-muted">
                  {formatDateTime(step.created_at)}
                  {complaint.department_name && step.new_status !== "SUBMITTED" ? ` · ${complaint.department_name}` : ""}
                </span>
              </li>
            ))}
          </ol>
        </section>
        <section className={`${card} flex flex-col gap-1 text-sm`}>
          <h2 className="mb-2 text-xs font-medium text-muted">About this complaint</h2>
          <p>
            <span className="text-muted">Reference </span>
            <span className="font-mono text-ink">{complaint.public_ref}</span>
          </p>
          {complaint.location ? (
            <p>
              <span className="text-muted">Location </span>
              {complaint.location}
            </p>
          ) : null}
          {complaint.department_name ? (
            <p>
              <span className="text-muted">Handled by </span>
              {complaint.department_name}
            </p>
          ) : null}
        </section>
      </aside>

      <section id="comments" aria-labelledby="comments-title" className={`${card} flex min-w-0 flex-col gap-4 lg:col-start-1`}>
        <h2 id="comments-title" className="font-semibold text-ink">
          {visible} {visible === 1 ? "Comment" : "Comments"}
        </h2>
        <PublicCommentForm complaintId={complaint.complaint_id} />
        {complaint.comments.length === 0 ? (
          <p className="py-6 text-center text-sm text-muted">No comments yet. Be the first to share what you know.</p>
        ) : (
          <ul className="flex flex-col gap-4 border-t border-line pt-4">
            {threads(complaint.comments).map((thread) => (
              <CommentThread key={thread.comment_id} thread={thread} complaintId={complaint.complaint_id} depth={0} />
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}

function CommentThread({ thread, complaintId, depth }: { thread: Thread; complaintId: number; depth: number }) {
  return (
    <li className="flex flex-col motion-safe:animate-fade-in">
      <article className={`flex gap-2 ${thread.is_hidden ? "opacity-70" : ""}`}>
        <span
          aria-hidden="true"
          className="mt-0.5 flex size-6 shrink-0 items-center justify-center rounded-md bg-subtle text-xs font-semibold text-muted"
        >
          {thread.author_name === "Anonymous" ? "?" : thread.author_name.charAt(0)}
        </span>
        <div className="flex min-w-0 flex-1 flex-col gap-1">
          <p className="flex flex-wrap items-center gap-x-1.5 text-xs text-muted">
            <span className="font-medium text-ink">{thread.author_name}</span>
            {thread.is_complainant ? (
              <span className="rounded-sm bg-progress-bg px-1 font-medium text-progress-fg">OP</span>
            ) : null}
            <span aria-hidden="true">·</span>
            <time dateTime={thread.created_at} title={formatDateTime(thread.created_at)}>
              {formatAgo(thread.created_at)}
            </time>
          </p>
          {thread.is_hidden ? (
            <p className="text-xs font-medium text-danger">Hidden by moderation: {thread.hidden_reason}</p>
          ) : null}
          <p className="text-sm break-words whitespace-pre-line text-body">{thread.body}</p>
          {thread.is_hidden ? null : (
            <div className="-ml-2 flex flex-wrap items-center gap-1">
              <ReplyButton complaintId={complaintId} commentId={thread.comment_id} />
              {thread.is_mine ? null : <ReportButton complaintId={complaintId} commentId={thread.comment_id} />}
            </div>
          )}
        </div>
      </article>
      {thread.replies.length > 0 ? (
        <ul
          aria-label={`Replies to ${thread.author_name}`}
          className={`mt-3 flex flex-col gap-4 border-l border-line transition-colors hover:border-muted/50 ${
            depth < MAX_INDENT ? "ml-3.5 pl-4" : "pl-2"
          }`}
        >
          {thread.replies.map((reply) => (
            <CommentThread key={reply.comment_id} thread={reply} complaintId={complaintId} depth={depth + 1} />
          ))}
        </ul>
      ) : null}
    </li>
  );
}
