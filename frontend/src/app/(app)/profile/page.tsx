import type { Metadata } from "next";
import { Suspense } from "react";

import { SignOutButtons } from "@/components/sign-out-buttons";
import { getCurrentUser } from "@/lib/api";
import { ROLE_LABELS } from "@/lib/types";
import { card } from "@/lib/ui";

export const metadata: Metadata = { title: "Profile · ClearIssue" };

export default function ProfilePage() {
  return (
    <>
      <h1 className="text-xl font-semibold text-ink">Profile</h1>
      <Suspense fallback={<p className="text-muted">Loading…</p>}>
        <Profile />
      </Suspense>
    </>
  );
}

async function Profile() {
  const user = await getCurrentUser();
  return (
    <>
      <dl className={`${card} grid grid-cols-[auto_1fr] gap-x-6 gap-y-2`}>
        <dt className="text-muted">Name</dt>
        <dd className="min-w-0 break-words text-ink">{user.full_name}</dd>
        <dt className="text-muted">Username</dt>
        <dd className="min-w-0 break-words">{user.username}</dd>
        <dt className="text-muted">Email</dt>
        <dd className="min-w-0 break-words">{user.email}</dd>
        <dt className="text-muted">Role</dt>
        <dd>{ROLE_LABELS[user.role]}</dd>
      </dl>
      <SignOutButtons everywhere />
    </>
  );
}
