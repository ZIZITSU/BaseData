import Link from "next/link";
import { redirect } from "next/navigation";
import { Suspense } from "react";

import { Badge, StatusPill } from "@/components/status-pill";
import { apiGet, getCurrentUser } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import type { ComplaintSummary } from "@/lib/types";
import { card, primaryButton, textLink } from "@/lib/ui";

import { ComplaintActions } from "./complaints/complaint-actions";

// Home: a complainant's own complaints (S1-05, FR-RPT-01). Other roles are
// sent to their own screen: review queue, department dashboard, tasks.
export default function HomePage() {
  return (
    <Suspense fallback={<p className="text-muted">Loading your complaints…</p>}>
      <Home />
    </Suspense>
  );
}

async function Home() {
  const user = await getCurrentUser();
  if (user.role === "INSTITUTION_ADMIN") redirect("/admin");
  if (user.role === "PLATFORM_OPERATOR") redirect("/platform");
  if (user.role === "AUTHORITY") redirect("/review");
  if (user.role === "MANAGEMENT") redirect("/manage");
  if (user.role === "WORKER") redirect("/tasks");

  const complaints = await apiGet<ComplaintSummary[]>("/complaints/mine");
  return (
    <>
      <h1 className="text-3xl font-bold tracking-tight text-ink">My complaints</h1>
      {complaints.length === 0 ? (
        <section className={`${card} flex flex-col items-start gap-2`}>
          <h2 className="font-semibold text-ink">No complaints yet</h2>
          <p className="text-muted">
            When something on campus needs fixing, file a complaint. You can follow it here until it is
            resolved.
          </p>
        </section>
      ) : (
        <ul className="flex flex-col gap-3">
          {complaints.map((complaint) => (
            <li key={complaint.complaint_id} className={`${card} flex flex-col gap-2`}>
              <div className="flex flex-wrap items-center gap-2">
                <span className="font-mono text-sm text-muted">{complaint.public_ref}</span>
                <span className="flex-1" />
                {complaint.visibility === "PRIVATE" ? <Badge>Private</Badge> : null}
                {complaint.is_anonymous ? <Badge>Anonymous</Badge> : null}
                <StatusPill status={complaint.status} />
              </div>
              <h2 className="min-w-0 font-semibold break-words text-ink">
                <Link href={`/complaints/${complaint.complaint_id}`} className={textLink}>
                  {complaint.title}
                </Link>
              </h2>
              <p className="text-sm text-muted">
                {complaint.category_name} · Filed {formatDateTime(complaint.created_at)}
              </p>
              {complaint.status === "SUBMITTED" ? (
                <ComplaintActions complaintId={complaint.complaint_id} publicRef={complaint.public_ref} />
              ) : null}
            </li>
          ))}
        </ul>
      )}
      {/* primaryButton is inline-flex, so centre a block wrapper and let the
          button fill it (mx-auto on the button itself has no effect). On a
          wider screen the top bar has the button instead. The spacer keeps
          the last complaint clear of it. */}
      <div aria-hidden="true" className="h-14 sm:hidden" />
      <div className="fixed inset-x-0 bottom-[calc(4rem+env(safe-area-inset-bottom))] z-20 px-4 sm:hidden">
        <div className="mx-auto max-w-2xl">
          <Link href="/complaints/new" className={`${primaryButton} w-full`}>
            <span aria-hidden="true">+</span> New complaint
          </Link>
        </div>
      </div>
    </>
  );
}
