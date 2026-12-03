"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";

import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { checkPassword, type Errors } from "@/lib/validation";
import { inputClass, primaryButton, textLink } from "@/lib/ui";

export function SetPasswordForm({ token }: { token: string }) {
  const [errors, setErrors] = useState<Errors>({});
  const [done, setDone] = useState(false);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const password = String(form.get("password") ?? "");
    const found: Errors = {};
    const problem = checkPassword(password);
    if (problem) found.password = problem;
    else if (password !== form.get("confirm_password")) found.confirm_password = "The passwords do not match";
    setErrors(found);
    if (Object.keys(found).length > 0) return;

    setPending(true);
    const result = await apiSend("/auth/set-password", { token, password });
    setPending(false);
    if (result.ok) setDone(true);
    else setErrors({ [result.error.field === "token" ? "form" : "password"]: result.error.detail });
  }

  if (done) {
    return (
      <div className="flex flex-col items-center gap-4">
        <FormAlert tone="info" message="Your password is set. You were signed out everywhere else." />
        <Link href="/sign-in" className={textLink}>
          Sign in
        </Link>
      </div>
    );
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={errors.form} />
      <Field
        name="password"
        label="New password"
        required
        error={errors.password}
        hint="At least 8 characters, with a letter and a number"
      >
        <input
          {...fieldAria("password", errors.password, true)}
          type="password"
          className={inputClass}
          autoComplete="new-password"
        />
      </Field>
      <Field name="confirm_password" label="Confirm password" required error={errors.confirm_password}>
        <input
          {...fieldAria("confirm_password", errors.confirm_password)}
          type="password"
          className={inputClass}
          autoComplete="new-password"
        />
      </Field>
      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Saving…" : "Set password"}
      </button>
    </form>
  );
}
