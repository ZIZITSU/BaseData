import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { apiGet } from "@/lib/api";
import type { Category, ComplaintDetail } from "@/lib/types";
import { card, textLink } from "@/lib/ui";

import { EditComplaintForm } from "./edit-complaint-form";

export const metadata: Metadata = { title: "Edit complaint · ClearIssue" };

export default function EditComplaintPage(props: PageProps<"/complaints/[id]/edit">) {
  return (
    <Suspense fallback={<p className="text-muted">Loading the complaint…</p>}>
      <EditComplaint params={props.params} />
    </Suspense>
  );
}

async function EditComplaint({ params }: { params: PageProps<"/complaints/[id]/edit">["params"] }) {
  const { id } = await params;
  const [complaint, categories] = await Promise.all([
    apiGet<ComplaintDetail>(`/complaints/${encodeURIComponent(id)}`),
    apiGet<Category[]>("/categories"),
  ]);

  if (complaint.status !== "SUBMITTED") {
    return (
      <div className="flex flex-col gap-3">
        <h1 className="text-3xl font-bold tracking-tight text-ink">Edit {complaint.public_ref}</h1>
        <p>This complaint can no longer be edited because its review has started.</p>
        <Link href={`/complaints/${complaint.complaint_id}`} className={textLink}>
          Back to the complaint
        </Link>
      </div>
    );
  }

  return (
    <>
      <h1 className="text-3xl font-bold tracking-tight text-ink">Edit {complaint.public_ref}</h1>
      <p className="text-muted">You can edit until review starts. Your earlier version is kept.</p>
      <div className={card}>
        <EditComplaintForm complaint={complaint} categories={categories} />
      </div>
    </>
  );
}
