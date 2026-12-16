import type { Metadata } from "next";

import { ForgotPasswordForm } from "./forgot-password-form";

export const metadata: Metadata = { title: "Forgot password · ClearIssue" };

export default function ForgotPasswordPage() {
  return (
    <>
      <h1 className="mb-1 text-center text-2xl font-bold tracking-tight text-ink">Forgot your password?</h1>
      <p className="mb-6 text-center text-muted">We will email you a link to set a new one.</p>
      <ForgotPasswordForm />
    </>
  );
}
