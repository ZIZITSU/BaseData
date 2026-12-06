"use client";

import { FormAlert } from "@/components/form-alert";
import { useApiForm } from "@/lib/use-api-form";
import { secondaryButton } from "@/lib/ui";

export function CheckNowButton() {
  const { errors, pending, send } = useApiForm(() => {});
  return (
    <>
      <FormAlert message={errors.form} />
      <button type="button" className={`${secondaryButton} py-2 text-sm`} disabled={pending} onClick={() => send("/admin/log-checks", {})}>
        {pending ? "Checking…" : "Verify the chain now"}
      </button>
    </>
  );
}
