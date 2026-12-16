import type { Metadata } from "next";
import { Suspense } from "react";

import type { Institution } from "@/lib/types";

import { SignUpForm } from "./sign-up-form";

export const metadata: Metadata = { title: "Create your account · ClearIssue" };

const apiUrl = process.env.API_INTERNAL_URL ?? "http://localhost:8000";

async function SignUp() {
  // Public list: no session needed.
  const response = await fetch(`${apiUrl}/api/v1/auth/institutions`, { cache: "no-store" });
  const institutions = response.ok ? ((await response.json()) as Institution[]) : [];
  return <SignUpForm institutions={institutions} />;
}

export default function SignUpPage() {
  return (
    <>
      <h1 className="mb-1 text-center text-2xl font-bold tracking-tight text-ink">Create your account</h1>
      <p className="mb-6 text-center text-muted">Use your institution email address.</p>
      <Suspense fallback={<p className="text-center text-muted">Loading…</p>}>
        <SignUp />
      </Suspense>
    </>
  );
}
