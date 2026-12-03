"use client";

import { useState } from "react";

import { FormAlert } from "@/components/form-alert";
import { dangerButton, secondaryButton } from "@/lib/ui";

import { Dialog } from "./dialog";

// Asks before an irreversible action (UI-04). onConfirm returns an error
// message to show, or null when done.
export function ConfirmDialog({
  open,
  title,
  message,
  confirmLabel,
  onConfirm,
  onClose,
}: {
  open: boolean;
  title: string;
  message: string;
  confirmLabel: string;
  onConfirm: () => Promise<string | null>;
  onClose: () => void;
}) {
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function confirm() {
    setPending(true);
    setError(await onConfirm());
    setPending(false);
  }

  return (
    <Dialog
      open={open}
      title={title}
      onClose={() => {
        setError(null);
        onClose();
      }}
    >
      <p>{message}</p>
      <FormAlert message={error} />
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onClose}>
          Cancel
        </button>
        <button type="button" className={dangerButton} onClick={confirm} disabled={pending}>
          {pending ? "Working…" : confirmLabel}
        </button>
      </div>
    </Dialog>
  );
}
