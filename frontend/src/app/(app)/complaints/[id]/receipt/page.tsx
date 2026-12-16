import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { StatusPill } from "@/components/status-pill";
import { apiGet } from "@/lib/api";
import { formatDateTime } from "@/lib/format";
import type { ComplaintDetail } from "@/lib/types";
import { card, primaryButton } from "@/lib/ui";

export const metadata: Metadata = { title: "Complaint submitted · ClearIssue" };

// The receipt shown after filing (FR-SUB-08, wireframe 4). The same
// details were emailed to the complainant.
export default function ReceiptPage(props: PageProps<"/complaints/[id]/receipt">) {
  return (
    <Suspense fallback={<p className="text-muted">Loading your receipt…</p>}>
      <Receipt params={props.params} />
    </Suspense>
  );
}

async function Receipt({ params }: { params: PageProps<"/complaints/[id]/receipt">["params"] }) {
  const { id } = await params;
  const complaint = await apiGet<ComplaintDetail>(`/complaints/${encodeURIComponent(id)}`);
  return (
    <div className="flex flex-col items-center gap-5 pt-6">
      <span aria-hidden="true" className="text-4xl text-ink">
        ✓
      </span>
      <h1 className="text-3xl font-bold tracking-tight text-ink">Complaint submitted</h1>
      <dl className={`${card} grid w-full grid-cols-[auto_1fr] gap-x-6 gap-y-2`}>
        <dt className="text-muted">Complaint ID</dt>
        <dd className="font-mono">{complaint.public_ref}</dd>
        <dt className="text-muted">Submitted</dt>
        <dd>{formatDateTime(complaint.created_at)}</dd>
        <dt className="text-muted">Status</dt>
        <dd>
          <StatusPill status={complaint.status} />
        </dd>
        <dt className="text-muted">Visibility</dt>
        <dd>{complaint.visibility === "PRIVATE" ? "Private" : "Public"}</dd>
        <dt className="col-span-2 mt-2 font-medium text-ink">Receipt hash</dt>
        <dd className="col-span-2 font-mono text-sm break-all text-muted">{complaint.receipt_hash}</dd>
      </dl>
      <p className="text-center text-muted">
        A copy of this receipt was emailed to you. The hash is a fingerprint of what you submitted: use it
        later to check that your original complaint was never changed.
      </p>
      <Link href="/" className={`${primaryButton} w-full`}>
        Go to my complaints
      </Link>
    </div>
  );
}
