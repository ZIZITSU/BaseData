"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import type { WorkOrder } from "@/lib/types";
import { FILE_ACCEPT } from "@/lib/validation";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

// Start the work, then mark it fixed with a note and up to 3 photos as
// evidence; the complainant then confirms the fix (S3-01).
export function TaskActions({ task }: { task: WorkOrder }) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [fixing, setFixing] = useState(false);

  async function start() {
    setPending(true);
    const result = await apiSend(`/tasks/${task.work_order_id}/start`);
    setPending(false);
    setError(result.ok ? null : result.error.detail);
    router.refresh();
  }

  return (
    <>
      <FormAlert message={error} />
      <div className="flex gap-3">
        {task.status === "OPEN" ? (
          <button type="button" className={`${primaryButton} py-2 text-sm`} onClick={start} disabled={pending}>
            {pending ? "Starting…" : "Start work"}
          </button>
        ) : (
          <button type="button" className={`${primaryButton} py-2 text-sm`} onClick={() => setFixing(true)}>
            Mark fixed
          </button>
        )}
      </div>
      <Dialog open={fixing} title={`Mark ${task.public_ref} fixed`} onClose={() => setFixing(false)}>
        {fixing ? <FixedForm task={task} onDone={() => setFixing(false)} /> : null}
      </Dialog>
    </>
  );
}

function FixedForm({ task, onDone }: { task: WorkOrder; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const note = String(form.get("note") ?? "").trim();
    const files = form.getAll("files").filter((f) => f instanceof File && f.size > 0);
    const found: Record<string, string> = {};
    if (!note) found.note = "Describe what was fixed (1–2,000 characters)";
    if (files.length > 3) found.files = "Add at most 3 photos";
    if (Object.keys(found).length > 0) return setErrors(found);
    send(`/tasks/${task.work_order_id}/fixed`, form);
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p>The complainant is asked to confirm the fix. Your note and photos appear in the complaint&apos;s messages.</p>
      <FormAlert message={errors.form} />
      <Field name="note" label="What was done" required error={errors.note}>
        <textarea {...fieldAria("note", errors.note)} rows={4} maxLength={2000} className={inputClass} />
      </Field>
      <Field name="files" label="Photos (up to 3)" error={errors.files}>
        <input {...fieldAria("files", errors.files)} type="file" multiple accept={FILE_ACCEPT} className="text-sm" />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : "Mark fixed"}
        </button>
      </div>
    </form>
  );
}
