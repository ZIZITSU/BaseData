import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { getAdmin, getAdminCategories, getDepartments } from "@/lib/admin-data";
import { apiGet } from "@/lib/api";
import type { StaffUser } from "@/lib/types";

import { UsersPanel } from "./users-panel";

export const metadata: Metadata = { title: "Users · ClearIssue Admin" };

export default function UsersPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Users and invitations</h1>
      <Suspense fallback={<p className="text-muted">Loading users…</p>}>
        <Users />
      </Suspense>
    </>
  );
}

async function Users() {
  const admin = await getAdmin();
  if (!admin) return <NotForYou role="Institution Admin" />;
  const [users, departments, categories] = await Promise.all([
    apiGet<StaffUser[]>("/admin/users"),
    getDepartments(),
    getAdminCategories(),
  ]);
  return <UsersPanel adminId={admin.user_id} users={users} departments={departments} categories={categories} />;
}
