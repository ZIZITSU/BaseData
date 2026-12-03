import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { Badge, StatusPill } from "@/components/status-pill";
import { apiGet } from "@/lib/api";
import { formatBytes, formatDateTime, formatSeconds } from "@/lib/format";
import type { ComplaintDetail } from "@/lib/types";
import { card, textLink } from "@/lib/ui";

import { ComplaintActions } from "../complaint-actions";

export const metadata: Metadata = { title: "Complaint · ClearIssue" };

// The complainant's view of their complaint. The timeline and thread are
// added in S2-05 and S3-03.
export default function ComplaintPage(props: PageProps<"/complaints/[id]">) {
  return (
    <Suspense fallback={<p className="text-muted">Loading the complaint…</p>}>
      <Complaint params={props.params} />
    </Suspense>
  );
}

async function Complaint({ params }: { params: PageProps<"/complaints/[id]">["params"] }) {
  const { id } = await params;
  const complaint = await apiGet<ComplaintDetail>(`/complaints/${encodeURIComponent(id)}`);
  const base = `/api/v1/complaints/${complaint.complaint_id}/attachments`;
  const earlier = complaint.revisions.slice(0, -1).reverse();

  return (
    <article className="flex flex-col gap-5">
      <div className="flex flex-wrap items-center gap-2">
        <Link href="/" className={textLink}>
          ‹ Back
        </Link>
        <span className="flex-1" />
        <span className="font-mono text-sm text-muted">{complaint.public_ref}</span>
        <StatusPill status={complaint.status} />
      </div>
      <h1 className="text-xl font-semibold break-words text-ink">{complaint.title}</h1>
      <div className="flex flex-wrap items-center gap-2 text-sm text-muted">
        <Badge>{complaint.visibility === "PRIVATE" ? "Private" : "Public"}</Badge>
        {complaint.is_anonymous ? <Badge>Anonymous</Badge> : null}
        <span>{complaint.category_name}</span>
        {complaint.location ? <span>· {complaint.location}</span> : null}
      </div>
      <p className="whitespace-pre-line break-words">{complaint.description}</p>

      {complaint.attachments.length > 0 ? (
        <section className="flex flex-col gap-2">
          <h2 className="font-semibold text-ink">Attachments</h2>
          <ul className="flex flex-col gap-2">
            {complaint.attachments.map((attachment) => (
              <li key={attachment.attachment_id} className="flex flex-col gap-2 rounded-xl bg-subtle px-3 py-2">
                {attachment.kind === "VOICE" ? (
                  <audio
                    controls
                    preload="none"
                    src={`${base}/${attachment.attachment_id}`}
                    className="max-w-full"
                    aria-label="Your voice message"
                  />
                ) : null}
                <a href={`${base}/${attachment.attachment_id}`} className={`${textLink} min-w-0 truncate`}>
                  {attachment.kind === "VOICE" ? "Voice message" : attachment.file_name}
                </a>
                <span className="text-sm text-muted">
                  {formatBytes(attachment.size_bytes)}
                  {attachment.duration_seconds !== null ? ` · ${formatSeconds(attachment.duration_seconds)}` : ""}
                </span>
              </li>
            ))}
          </ul>
        </section>
      ) : null}

      <dl className={`${card} grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm`}>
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

      {complaint.status === "SUBMITTED" ? (
        <ComplaintActions complaintId={complaint.complaint_id} publicRef={complaint.public_ref} />
      ) : null}
    </article>
  );
}
