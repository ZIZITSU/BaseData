import type { Metadata } from "next";
import { Suspense } from "react";

import { EmailPreference } from "@/components/email-preference";
import { SignOutButtons } from "@/components/sign-out-buttons";
import { apiGet, getCurrentUser } from "@/lib/api";
import { ROLE_LABELS, type ComplaintCounts, type Inbox } from "@/lib/types";
import { card } from "@/lib/ui";

export const metadata: Metadata = { title: "Profile · ClearIssue" };

export default function ProfilePage() {
  return (
    <>
      <h1 className="text-3xl font-bold tracking-tight text-ink">Profile</h1>
      <Suspense fallback={<p className="text-muted">Loading…</p>}>
        <Profile />
      </Suspense>
    </>
  );
}

async function Profile() {
  const [user, inbox] = await Promise.all([getCurrentUser(), apiGet<Inbox>("/notifications")]);
  const counts = user.role === "COMPLAINANT" ? await apiGet<ComplaintCounts>("/complaints/mine/counts") : null;
  return (
    <>
      {counts ? (
        // FR-RPT-02: the complainant's counters.
        <dl className="grid grid-cols-3 gap-3 text-center">
          {(
            [
              ["Complaints", counts.total],
              ["Resolved", counts.resolved],
              ["Pending", counts.pending],
            ] as const
          ).map(([label, value]) => (
            <div key={label} className={`${card} flex flex-col-reverse gap-1`}>
              <dt className="text-sm text-muted">{label}</dt>
              <dd className="text-2xl font-semibold text-ink tabular-nums">{value}</dd>
            </div>
          ))}
        </dl>
      ) : null}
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
