import type { Metadata } from "next";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { apiGet, getCurrentUser } from "@/lib/api";
import type { PlatformInstitution } from "@/lib/types";

import { InstitutionsPanel } from "./institutions-panel";

export const metadata: Metadata = { title: "Institutions · ClearIssue Platform" };

export default function PlatformPage() {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Institutions</h1>
      <Suspense fallback={<p className="text-muted">Loading institutions…</p>}>
        <Institutions />
      </Suspense>
    </>
  );
}

async function Institutions() {
  const user = await getCurrentUser();
  if (user.role !== "PLATFORM_OPERATOR") return <NotForYou role="Platform Operator" />;
  return <InstitutionsPanel institutions={await apiGet<PlatformInstitution[]>("/platform/institutions")} />;
}
