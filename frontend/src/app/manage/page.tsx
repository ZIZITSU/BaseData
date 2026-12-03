import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { apiGet, getCurrentUser } from "@/lib/api";
import type { ManageDashboard } from "@/lib/types";

import { ManagePanel } from "./manage-panel";

export const metadata: Metadata = { title: "Department complaints · ClearIssue" };

export default function ManagePage() {
  return (
    <Suspense fallback={<p className="text-muted">Loading the department&apos;s complaints…</p>}>
      <Dashboard />
    </Suspense>
  );
}

async function Dashboard() {
  const user = await getCurrentUser();
  if (user.role !== "MANAGEMENT") return <NotForYou role="Management" />;
  const dashboard = await apiGet<ManageDashboard>("/manage/complaints");
  return (
    <>
      <h1 className="text-2xl font-semibold text-ink">{dashboard.department_name}</h1>
      <ManagePanel dashboard={dashboard} />
    </>
  );
}
