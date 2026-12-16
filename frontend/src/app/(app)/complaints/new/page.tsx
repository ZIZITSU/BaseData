import type { Metadata } from "next";
import { Suspense } from "react";

import { apiGet, getCurrentUser } from "@/lib/api";
import type { Category } from "@/lib/types";
import { card } from "@/lib/ui";

import { NewComplaintForm } from "./new-complaint-form";

export const metadata: Metadata = { title: "New complaint · ClearIssue" };

export default function NewComplaintPage() {
  return (
    <>
      <h1 className="text-3xl font-bold tracking-tight text-ink">New complaint</h1>
      <Suspense fallback={<p className="text-muted">Loading the form…</p>}>
        <NewComplaint />
      </Suspense>
    </>
  );
}

async function NewComplaint() {
  const user = await getCurrentUser();
  if (user.role !== "COMPLAINANT") {
    return <p className="rounded-md bg-subtle px-4 py-3">Complaints are filed from a complainant account.</p>;
  }
  const categories = await apiGet<Category[]>("/categories");
  return (
    <div className={card}>
      <NewComplaintForm categories={categories} />
    </div>
  );
}
