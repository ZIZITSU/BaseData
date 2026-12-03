"use client";

import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

// FR-REV-06: a reviewer makes a public complaint private, giving a reason
// (logged). It cannot be made public again.
export function MakePrivate({ complaintId, publicRef }: { complaintId: number; publicRef: string }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className={`${secondaryButton} self-start py-2 text-sm`} onClick={() => setOpen(true)}>
        Make private
      </button>
      <Dialog open={open} title={`Make ${publicRef} private?`} onClose={() => setOpen(false)}>
        {open ? <PrivateForm complaintId={complaintId} onDone={() => setOpen(false)} /> : null}
      </Dialog>
    </>
  );
}

function PrivateForm({ complaintId, onDone }: { complaintId: number; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const reason = String(new FormData(event.currentTarget).get("reason") ?? "").trim();
    if (!reason) return setErrors({ reason: "Please give the reason, in at most 500 characters" });
    send(`/complaints/${complaintId}/private`, { reason });
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p>The complaint leaves the public feed for good. The reason is kept in the action log.</p>
      <FormAlert message={errors.form} />
      <Field name="reason" label="Reason" required error={errors.reason}>
        <textarea {...fieldAria("reason", errors.reason)} rows={2} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : "Make private"}
        </button>
      </div>
    </form>
  );
}
