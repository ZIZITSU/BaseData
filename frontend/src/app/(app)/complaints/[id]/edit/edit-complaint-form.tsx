"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import type { Category, ComplaintDetail } from "@/lib/types";
import { checkComplaint, type Errors } from "@/lib/validation";
import { primaryButton, secondaryButton } from "@/lib/ui";

import { ComplaintFields } from "../../complaint-fields";

export function EditComplaintForm({ complaint, categories }: { complaint: ComplaintDetail; categories: Category[] }) {
  const router = useRouter();
  const [errors, setErrors] = useState<Errors>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formElement = event.currentTarget;
    const form = new FormData(formElement);
    const fields = {
      title: String(form.get("title") ?? ""),
      description: String(form.get("description") ?? ""),
      category_id: String(form.get("category_id") ?? ""),
      location: String(form.get("location") ?? ""),
    };
    const found = checkComplaint(fields);
    setErrors(found);
    setFormError(null);
    if (Object.keys(found).length > 0) {
      formElement.querySelector<HTMLElement>(`[name="${Object.keys(found)[0]}"]`)?.focus();
      return;
    }

    setPending(true);
    const result = await apiSend(
      `/complaints/${complaint.complaint_id}`,
      { ...fields, category_id: Number(fields.category_id), location: fields.location || null },
      "PUT",
    );
    setPending(false);
    if (result.ok) {
      router.push(`/complaints/${complaint.complaint_id}`);
      router.refresh();
    } else if (result.error.field) {
      setErrors({ [result.error.field]: result.error.detail });
    } else {
      setFormError(result.error.detail);
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={formError} />
      <ComplaintFields categories={categories} errors={errors} initial={complaint} />
      <div className="flex gap-3">
        <button type="submit" className={`${primaryButton} flex-1`} disabled={pending}>
          {pending ? "Saving…" : "Save changes"}
        </button>
        <Link href={`/complaints/${complaint.complaint_id}`} className={secondaryButton}>
          Cancel
        </Link>
      </div>
    </form>
  );
}
