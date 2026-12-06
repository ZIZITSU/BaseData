import Link from "next/link";

import { Badge, StatusPill } from "@/components/status-pill";
import { formatDateTime } from "@/lib/format";
import type { FeedCard as Card } from "@/lib/types";
import { card } from "@/lib/ui";

import { UpvoteButton } from "./feed-actions";

// The display status is shown with the same pill as everywhere else (UI-02).
const PILL_STATUS = { PENDING: "APPROVED", IN_PROGRESS: "IN_PROGRESS", RESOLVED: "RESOLVED" } as const;

// FR-PUB-02/03: title, description, category, status, age, photo, upvotes
// and comments; "Anonymous" with a generic avatar for anonymous complaints.
export function FeedCard({ complaint, full = false }: { complaint: Card; full?: boolean }) {
  const author = complaint.author_name ?? "Anonymous";
  return (
    <article className={`${card} flex flex-col gap-3`}>
      <div className="flex items-center gap-3">
        <span
          aria-hidden="true"
          className="flex size-9 shrink-0 items-center justify-center rounded-full bg-subtle font-semibold text-muted"
        >
          {complaint.author_name ? complaint.author_name.charAt(0) : "?"}
        </span>
        <div className="flex min-w-0 flex-1 flex-col">
          <span className="truncate font-medium text-ink">{author}</span>
          <span className="text-xs text-muted">
            {formatDateTime(complaint.created_at)} · {complaint.category_name}
          </span>
        </div>
        <StatusPill status={PILL_STATUS[complaint.display_status]} />
      </div>
      <h2 className="font-semibold break-words text-ink">
        {full ? (
          complaint.title
        ) : (
          <Link href={`/public/${complaint.complaint_id}`} className="hover:underline focus-visible:outline-2 focus-visible:outline-ink">
            {complaint.title}
          </Link>
        )}
      </h2>
      <p className={`break-words whitespace-pre-line ${full ? "" : "line-clamp-3"}`}>{complaint.description}</p>
      {complaint.image_id ? (
        // eslint-disable-next-line @next/next/no-img-element -- served by the API behind the session cookie
        <img
          src={`/api/v1/public/complaints/${complaint.complaint_id}/image`}
          alt={`Photo for ${complaint.title}`}
          loading="lazy"
          width={640}
          height={360}
          className="max-h-80 w-full rounded-xl bg-subtle object-cover"
        />
      ) : null}
      <div className="flex flex-wrap items-center gap-3 text-sm text-muted">
        <UpvoteButton complaint={complaint} />
        <Link href={`/public/${complaint.complaint_id}#comments`} className="hover:text-ink">
          {complaint.comment_count} {complaint.comment_count === 1 ? "comment" : "comments"}
        </Link>
        {complaint.department_name ? <span>· {complaint.department_name}</span> : null}
        {complaint.is_trending ? <Badge>Trending</Badge> : null}
        {complaint.is_mine ? <Badge>Yours</Badge> : null}
      </div>
    </article>
  );
}
