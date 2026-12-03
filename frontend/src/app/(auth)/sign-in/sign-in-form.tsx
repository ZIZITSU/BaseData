"use client";

import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend, type ApiError } from "@/lib/client-api";
import type { CurrentUser } from "@/lib/types";
import { inputClass, primaryButton, textLink } from "@/lib/ui";

export function SignInForm() {
  const router = useRouter();
  const searchParams = useSearchParams();
  const [error, setError] = useState<ApiError | null>(null);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    setPending(true);
    const result = await apiSend<CurrentUser>("/auth/sign-in", {
      identifier: String(form.get("identifier")).trim(),
      password: String(form.get("password")),
      remember: form.get("remember") === "on",
    });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    // Only same-site paths, never a full URL from the query string.
    const next = searchParams.get("next");
    router.replace(next && next.startsWith("/") && !next.startsWith("//") ? next : "/");
    router.refresh();
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={error?.detail} />
      {error?.code === "VERIFY_EMAIL" ? (
        <p>
          <Link href="/verify" className={textLink}>
            Enter your verification code
          </Link>
        </p>
      ) : null}

      <Field name="identifier" label="Email or username" required>
        <input
          {...fieldAria("identifier")}
          className={inputClass}
          autoComplete="username"
          spellCheck={false}
          autoCapitalize="none"
          required
        />
      </Field>
      <Field name="password" label="Password" required>
        <input {...fieldAria("password")} type="password" className={inputClass} autoComplete="current-password" required />
      </Field>
      <div className="flex items-center justify-between gap-4">
        <label className="flex items-center gap-2">
          <input type="checkbox" name="remember" className="size-4 accent-ink" />
          Keep me signed in
        </label>
        <Link href="/forgot-password" className={textLink}>
          Forgot password?
        </Link>
      </div>
      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Signing in…" : "Sign in"}
      </button>
      <p className="text-center text-muted">
        New here?{" "}
        <Link href="/sign-up" className={textLink}>
          Create an account
        </Link>
      </p>
    </form>
  );
}
