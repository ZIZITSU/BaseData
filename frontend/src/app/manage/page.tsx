import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { apiGet, getCurrentUser } from "@/lib/api";
import type { ManageDashboard } from "@/lib/types";
import { textLink } from "@/lib/ui";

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
      <div className="flex flex-wrap items-baseline justify-between gap-4">
        <h1 className="text-2xl font-bold tracking-tight text-ink">{dashboard.department_name}</h1>
        <Link href="/reports" className={textLink}>
          Reports
        </Link>
      </div>
      <ManagePanel dashboard={dashboard} />
    </>
  );
}
