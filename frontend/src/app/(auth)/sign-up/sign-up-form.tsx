"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import type { Institution } from "@/lib/types";
import { checkEmail, checkFullName, checkPassword, checkUsername, type Errors } from "@/lib/validation";
import { inputClass, primaryButton, textLink } from "@/lib/ui";

export function SignUpForm({ institutions }: { institutions: Institution[] }) {
  const router = useRouter();
  const [errors, setErrors] = useState<Errors>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formElement = event.currentTarget;
    const form = new FormData(formElement);
    const value = (name: string) => String(form.get(name) ?? "");

    const found: Errors = {};
    if (!value("institution_id")) found.institution_id = "Please select your institution";
    const checks: [string, string | null][] = [
      ["full_name", checkFullName(value("full_name"))],
      ["username", checkUsername(value("username"))],
      ["email", checkEmail(value("email"))],
      ["password", checkPassword(value("password"))],
    ];
    for (const [name, message] of checks) if (message) found[name] = message;
    if (!found.password && value("password") !== value("confirm_password"))
      found.confirm_password = "The passwords do not match";
    if (form.get("privacy_accepted") !== "on")
      found.privacy_accepted = "Please accept the privacy policy to continue";

    setErrors(found);
    setFormError(null);
    if (Object.keys(found).length > 0) {
      formElement.querySelector<HTMLElement>(`[name="${Object.keys(found)[0]}"]`)?.focus();
      return;
    }

    setPending(true);
    const result = await apiSend<{ email: string }>("/auth/sign-up", {
      institution_id: Number(value("institution_id")),
      full_name: value("full_name"),
      username: value("username").trim().toLowerCase(),
      email: value("email").trim(),
      password: value("password"),
      privacy_accepted: true,
    });
    setPending(false);
    if (result.ok) {
      router.push(`/verify?email=${encodeURIComponent(result.data.email)}`);
      return;
    }
    if (result.error.field) {
      setErrors({ [result.error.field]: result.error.detail });
      formElement.querySelector<HTMLElement>(`[name="${result.error.field}"]`)?.focus();
    } else {
      setFormError(result.error.detail);
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={formError} />
      <Field name="institution_id" label="Institution" required error={errors.institution_id}>
        <select {...fieldAria("institution_id", errors.institution_id)} className={inputClass} defaultValue="">
          <option value="" disabled>
            Select your institution
          </option>
          {institutions.map((institution) => (
            <option key={institution.institution_id} value={institution.institution_id}>
              {institution.name}
            </option>
          ))}
        </select>
      </Field>
      <Field name="full_name" label="Full name" required error={errors.full_name}>
        <input {...fieldAria("full_name", errors.full_name)} className={inputClass} autoComplete="name" />
      </Field>
      <Field name="username" label="Username" required error={errors.username}>
        <input
          {...fieldAria("username", errors.username)}
          className={inputClass}
          autoComplete="username"
          autoCapitalize="none"
          spellCheck={false}
        />
      </Field>
      <Field name="email" label="Email" required error={errors.email}>
        <input
          {...fieldAria("email", errors.email)}
          type="email"
          className={inputClass}
          autoComplete="email"
          spellCheck={false}
        />
      </Field>
      <Field
        name="password"
        label="Password"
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
      <div className="flex flex-col gap-1.5">
        <label className="flex items-start gap-2">
          <input
            type="checkbox"
            name="privacy_accepted"
            className="mt-1 size-4 accent-ink"
            aria-invalid={errors.privacy_accepted ? true : undefined}
            aria-describedby={errors.privacy_accepted ? "privacy_accepted-error" : undefined}
          />
          <span>
            I accept the privacy policy: my complaints are seen only by the people who handle them,
            and public ones by members of my institution.
          </span>
        </label>
        {errors.privacy_accepted ? (
          <p id="privacy_accepted-error" className="text-sm text-danger">
            {errors.privacy_accepted}
          </p>
        ) : null}
      </div>
      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Creating your account…" : "Sign up"}
      </button>
      <p className="text-center text-muted">
        Already have an account?{" "}
        <Link href="/sign-in" className={textLink}>
          Sign in
        </Link>
      </p>
    </form>
  );
}
