import type { Metadata } from "next";
import { Suspense } from "react";

import { SignInForm } from "./sign-in-form";

export const metadata: Metadata = { title: "Sign in · ClearIssue" };

export default function SignInPage() {
  return (
    <>
      <h1 className="mb-6 text-center text-2xl font-bold tracking-tight text-ink">Sign in</h1>
      {/* The form reads ?next= from the URL, which is request-time data. */}
      <Suspense>
        <SignInForm />
      </Suspense>
    </>
  );
}
