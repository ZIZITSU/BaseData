import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { apiGet, getCurrentUser } from "@/lib/api";
import type { AbuseReport } from "@/lib/types";

import { ModerationPanel } from "./moderation-panel";

export const metadata: Metadata = { title: "Moderation · ClearIssue" };

// FR-PUB-06: open abuse reports from the public feed, oldest first.
export default function ModerationPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Moderation</h1>
      <Suspense fallback={<p className="text-muted">Loading reports…</p>}>
        <Reports />
      </Suspense>
    </>
  );
}

async function Reports() {
  const user = await getCurrentUser();
  if (user.role !== "AUTHORITY") return <NotForYou role="Complaint Authority" />;
  return <ModerationPanel reports={await apiGet<AbuseReport[]>("/moderation/reports")} />;
}
