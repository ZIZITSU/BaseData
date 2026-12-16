import Link from "next/link";

import { Badge, StatusPill } from "@/components/status-pill";
import { formatAgo, formatDateTime } from "@/lib/format";
import type { FeedCard as Card } from "@/lib/types";
import { actionButton } from "@/lib/ui";

import { ReportButton, UpvoteButton } from "./feed-actions";

// The display status is shown with the same pill as everywhere else (UI-02).
const PILL_STATUS = { PENDING: "APPROVED", IN_PROGRESS: "IN_PROGRESS", RESOLVED: "RESOLVED" } as const;

// FR-PUB-02/03: a post of the feed. The "me too" column on the left; then
// the category, author ("Anonymous" for anonymous complaints) and age; the
// title, description and photo; comments and report underneath. On the
// feed the whole card is a link to the complaint; `full` is the complaint's
// own page.
export function FeedCard({ complaint, full = false }: { complaint: Card; full?: boolean }) {
  const author = complaint.author_name ?? "Anonymous";
  const href = `/public/${complaint.complaint_id}`;
  return (
    <article
      className={`relative flex overflow-hidden rounded-md border bg-canvas ${
        full ? "border-line" : "border-line hover:border-muted"
      }`}
    >
      <div className="flex w-10 shrink-0 flex-col items-center bg-subtle py-2 sm:w-12">
        <UpvoteButton complaint={complaint} />
      </div>
      <div className="flex min-w-0 flex-1 flex-col gap-2 px-3 pt-2 pb-1">
        <p className="flex flex-wrap items-center gap-x-1.5 gap-y-1 text-xs text-muted">
          <Link
            href={`/public?category_id=${complaint.category_id}`}
            className="relative z-[1] font-bold text-ink hover:underline focus-visible:outline-2 focus-visible:outline-brand"
          >
            c/{complaint.category_name}
          </Link>
          <span aria-hidden="true">•</span>
          <span>
            Posted by <span className={complaint.author_name ? "" : "italic"}>{author}</span>
          </span>
          <time dateTime={complaint.created_at} title={formatDateTime(complaint.created_at)}>
            {formatAgo(complaint.created_at)}
          </time>
          {complaint.is_trending ? (
            <span className="font-bold text-upvote-fg">
              <span aria-hidden="true">▲ </span>Trending
            </span>
          ) : null}
        </p>
        <div className="flex items-start gap-2">
          <h2 className={`min-w-0 flex-1 font-semibold break-words text-ink ${full ? "text-xl" : "text-lg leading-snug"}`}>
            {full ? (
              complaint.title
            ) : (
              // The stretched link makes the whole card open the complaint;
              // the controls above it (z-[1]) stay clickable.
              <Link
                href={href}
                className="after:absolute after:inset-0 focus-visible:outline-2 focus-visible:outline-brand"
              >
                {complaint.title}
              </Link>
            )}
          </h2>
          <span className="shrink-0 pt-0.5">
            <StatusPill status={PILL_STATUS[complaint.display_status]} />
          </span>
        </div>
        <p className={`text-sm break-words whitespace-pre-line text-body ${full ? "" : "line-clamp-3"}`}>
          {complaint.description}
        </p>
        {complaint.image_id ? (
          // eslint-disable-next-line @next/next/no-img-element -- served by the API behind the session cookie
          <img
            src={`/api/v1/public/complaints/${complaint.complaint_id}/image`}
            alt={`Photo for ${complaint.title}`}
            loading="lazy"
            width={640}
            height={360}
            className="max-h-[32rem] w-full rounded-md border border-line bg-subtle object-contain"
          />
        ) : null}
        <div className="relative z-[1] -ml-2 flex flex-wrap items-center gap-1 text-xs text-muted">
          <Link href={`${href}#comments`} className={actionButton}>
            <svg aria-hidden="true" viewBox="0 0 24 24" className="size-4 fill-none stroke-current stroke-2">
              <path d="M21 12a8 8 0 0 1-11.8 7L3 21l2-6.2A8 8 0 1 1 21 12z" strokeLinejoin="round" />
            </svg>
            {complaint.comment_count} {complaint.comment_count === 1 ? "Comment" : "Comments"}
          </Link>
          {complaint.department_name ? <span className="px-2 py-1 font-bold">{complaint.department_name}</span> : null}
          {complaint.is_mine ? <Badge>Yours</Badge> : <ReportButton complaintId={complaint.complaint_id} />}
        </div>
      </div>
    </article>
  );
}
