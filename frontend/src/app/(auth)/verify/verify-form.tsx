"use client";

import { useRouter, useSearchParams } from "next/navigation";
import { useEffect, useState, type FormEvent } from "react";

import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { checkEmail, type Errors } from "@/lib/validation";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

const RESEND_WAIT_SECONDS = 60;

export function VerifyForm() {
  const router = useRouter();
  const emailFromLink = useSearchParams().get("email") ?? "";
  const [email, setEmail] = useState(emailFromLink);
  const [errors, setErrors] = useState<Errors>({});
  const [message, setMessage] = useState<{ text: string; tone: "error" | "info" } | null>(null);
  const [pending, setPending] = useState(false);
  // A code was just sent when arriving from sign-up.
  const [waitSeconds, setWaitSeconds] = useState(emailFromLink ? RESEND_WAIT_SECONDS : 0);

  useEffect(() => {
    if (waitSeconds <= 0) return;
    const timer = setTimeout(() => setWaitSeconds((seconds) => seconds - 1), 1000);
    return () => clearTimeout(timer);
  }, [waitSeconds]);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const code = String(new FormData(event.currentTarget).get("code") ?? "").trim();
    const found: Errors = {};
    const emailProblem = checkEmail(email);
    if (emailProblem) found.email = emailProblem;
    if (!/^\d{6}$/.test(code)) found.code = "Enter the 6-digit code from the email";
    setErrors(found);
    if (Object.keys(found).length > 0) return;

    setPending(true);
    const result = await apiSend("/auth/verify-email", { email: email.trim(), code });
    setPending(false);
    if (result.ok) {
      router.replace("/");
      router.refresh();
    } else if (result.error.field) {
      setErrors({ [result.error.field]: result.error.detail });
    } else {
      setMessage({ text: result.error.detail, tone: "error" });
    }
  }

  async function resend() {
    const emailProblem = checkEmail(email);
    if (emailProblem) {
      setErrors({ email: emailProblem });
      return;
    }
    const result = await apiSend("/auth/resend-code", { email: email.trim() });
    if (result.ok) {
      setMessage({ text: "If this email is waiting for verification, a new code is on its way.", tone: "info" });
      setWaitSeconds(RESEND_WAIT_SECONDS);
    } else {
      setMessage({ text: result.error.detail, tone: "error" });
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={message?.text} tone={message?.tone} />
      <Field name="email" label="Email" required error={errors.email}>
        <input
          {...fieldAria("email", errors.email)}
          type="email"
          className={inputClass}
          autoComplete="email"
          spellCheck={false}
          value={email}
          onChange={(event) => setEmail(event.target.value)}
        />
      </Field>
      <Field name="code" label="Verification code" required error={errors.code}>
        <input
          {...fieldAria("code", errors.code)}
          className={`${inputClass} font-mono text-lg tracking-[0.4em]`}
          autoComplete="one-time-code"
          inputMode="numeric"
          maxLength={6}
          spellCheck={false}
        />
      </Field>
      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Checking…" : "Verify and continue"}
      </button>
      <button type="button" className={secondaryButton} onClick={resend} disabled={waitSeconds > 0}>
        {waitSeconds > 0 ? `Send a new code in ${waitSeconds} s` : "Send a new code"}
      </button>
    </form>
  );
}
