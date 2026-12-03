"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";

import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { checkEmail } from "@/lib/validation";
import { inputClass, primaryButton, textLink } from "@/lib/ui";

export function ForgotPasswordForm() {
  const [error, setError] = useState<string | null>(null);
  const [sent, setSent] = useState(false);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const email = String(new FormData(event.currentTarget).get("email") ?? "").trim();
    const problem = checkEmail(email);
    setError(problem);
    if (problem) return;
    setPending(true);
    const result = await apiSend("/auth/forgot-password", { email });
    setPending(false);
    if (result.ok) setSent(true);
    else setError(result.error.detail);
  }

  if (sent) {
    return (
      <div className="flex flex-col gap-5">
        <FormAlert
          tone="info"
          message="If an account uses this email, a reset link is on its way. It works for 30 minutes."
        />
        <Link href="/sign-in" className={textLink}>
          Back to sign in
        </Link>
      </div>
    );
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <Field name="email" label="Email" required error={error ?? undefined}>
        <input
          {...fieldAria("email", error ?? undefined)}
          type="email"
          className={inputClass}
          autoComplete="email"
          spellCheck={false}
        />
      </Field>
      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Sending…" : "Email me a reset link"}
      </button>
      <Link href="/sign-in" className={`${textLink} self-center`}>
        Back to sign in
      </Link>
    </form>
  );
}
