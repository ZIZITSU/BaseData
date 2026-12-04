"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";

import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { formatDateTime } from "@/lib/format";
import { inputClass, primaryButton, textLink } from "@/lib/ui";

type Result = { is_unchanged: boolean; submitted_at: string };

export function ReceiptForm() {
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [result, setResult] = useState<Result | null>(null);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const publicRef = String(form.get("public_ref") ?? "").trim();
    const receiptHash = String(form.get("receipt_hash") ?? "").trim();
    const found: Record<string, string> = {};
    if (!publicRef) found.public_ref = "Enter the complaint ID, e.g. IUT-2026-000123";
    if (!/^[0-9a-fA-F]{64}$/.test(receiptHash)) found.receipt_hash = "The receipt hash is 64 characters, 0–9 and a–f";
    setErrors(found);
    setResult(null);
    if (Object.keys(found).length > 0) return;
    setPending(true);
    const response = await apiSend<Result>("/receipts/verify", { public_ref: publicRef, receipt_hash: receiptHash });
    setPending(false);
    if (response.ok) setResult(response.data);
    else setErrors({ form: response.error.detail });
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={errors.form} />
      {result ? (
        <FormAlert
          tone={result.is_unchanged ? "info" : undefined}
          message={
            result.is_unchanged
              ? `Record unchanged since ${formatDateTime(result.submitted_at)}.`
              : "This record does not match its receipt. The institution has been alerted."
          }
        />
      ) : null}
      <Field name="public_ref" label="Complaint ID" required error={errors.public_ref}>
        <input {...fieldAria("public_ref", errors.public_ref)} className={inputClass} autoComplete="off" spellCheck={false} />
      </Field>
      <Field name="receipt_hash" label="Receipt hash" required error={errors.receipt_hash}>
        <input
          {...fieldAria("receipt_hash", errors.receipt_hash)}
          className={`${inputClass} font-mono`}
          autoComplete="off"
          spellCheck={false}
        />
      </Field>
      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Checking…" : "Check"}
      </button>
      <Link href="/sign-in" className={`${textLink} self-center`}>
        Back to sign in
      </Link>
    </form>
  );
}
