import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { apiGet, getCurrentUser } from "@/lib/api";
import type { Category, Overview, ReviewDepartment } from "@/lib/types";

import { ReviewPanel } from "./review-panel";

export const metadata: Metadata = { title: "Review queue · ClearIssue" };

export default function ReviewPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Review queue</h1>
      <Suspense fallback={<p className="text-muted">Loading the queue…</p>}>
        <Queue />
      </Suspense>
    </>
  );
}

async function Queue() {
  const user = await getCurrentUser();
  if (user.role !== "AUTHORITY") return <NotForYou role="Complaint Authority" />;
  const [queue, departments, categories] = await Promise.all([
    apiGet<Overview[]>("/review/queue"),
    apiGet<ReviewDepartment[]>("/review/departments"),
    apiGet<Category[]>("/categories"),
  ]);
  return <ReviewPanel userId={user.user_id} queue={queue} departments={departments} categories={categories} />;
}
