import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { getAdmin, getDepartments } from "@/lib/admin-data";

import { DepartmentsPanel } from "./departments-panel";

export const metadata: Metadata = { title: "Departments · ClearIssue Admin" };

export default function DepartmentsPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Departments</h1>
      <Suspense fallback={<p className="text-muted">Loading departments…</p>}>
        <Departments />
      </Suspense>
    </>
  );
}

async function Departments() {
  if (!(await getAdmin())) return <NotForYou role="Institution Admin" />;
  return <DepartmentsPanel departments={await getDepartments()} />;
}
