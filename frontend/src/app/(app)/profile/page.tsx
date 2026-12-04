import type { Metadata } from "next";
import { Suspense } from "react";

import { EmailPreference } from "@/components/email-preference";
import { SignOutButtons } from "@/components/sign-out-buttons";
import { apiGet, getCurrentUser } from "@/lib/api";
import { ROLE_LABELS, type Inbox } from "@/lib/types";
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
  const [user, inbox] = await Promise.all([getCurrentUser(), apiGet<Inbox>("/notifications")]);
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
      <section className={card}>
        <h2 className="mb-3 font-semibold text-ink">Notifications</h2>
        <EmailPreference initial={inbox.email_optional_events} />
      </section>
      <SignOutButtons everywhere />
    </>
  );
}
