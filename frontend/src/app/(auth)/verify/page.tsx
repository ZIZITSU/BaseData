import type { Metadata } from "next";
import { Suspense } from "react";

import { VerifyForm } from "./verify-form";

export const metadata: Metadata = { title: "Verify your email · ClearIssue" };

export default function VerifyPage() {
  return (
    <>
      <h1 className="mb-1 text-center text-2xl font-bold tracking-tight text-ink">Verify your email</h1>
      <p className="mb-6 text-center text-muted">We emailed you a 6-digit code. It is valid for 10 minutes.</p>
      <Suspense>
        <VerifyForm />
      </Suspense>
    </>
  );
}
