"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { apiSend } from "@/lib/client-api";
import { secondaryButton } from "@/lib/ui";

// Edit and Withdraw, shown only while a complaint is SUBMITTED (FR-SUB-09/10).
// The database refuses both once review has started, whatever the UI shows.
export function ComplaintActions({ complaintId, publicRef }: { complaintId: number; publicRef: string }) {
  const router = useRouter();
  const [confirming, setConfirming] = useState(false);

  async function withdraw() {
    const result = await apiSend(`/complaints/${complaintId}/withdraw`);
    if (!result.ok) return result.error.detail;
    setConfirming(false);
    router.refresh();
    return null;
  }

  return (
    <div className="flex gap-3">
      <Link href={`/complaints/${complaintId}/edit`} className={`${secondaryButton} py-2 text-sm`}>
        Edit
      </Link>
      <button type="button" className={`${secondaryButton} py-2 text-sm text-danger`} onClick={() => setConfirming(true)}>
        Withdraw
      </button>
      <ConfirmDialog
        open={confirming}
        title={`Withdraw ${publicRef}?`}
        message="The complaint will be closed as withdrawn and nobody will work on it. It stays in your list. This cannot be undone."
        confirmLabel="Withdraw complaint"
        onConfirm={withdraw}
        onClose={() => setConfirming(false)}
      />
    </div>
  );
}
