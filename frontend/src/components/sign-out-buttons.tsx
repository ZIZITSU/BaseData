"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { apiSend } from "@/lib/client-api";
import { secondaryButton } from "@/lib/ui";

import { ConfirmDialog } from "./confirm-dialog";

/** "Sign out", and optionally "Sign out of all devices" (FR-AUTH-12). */
export function SignOutButtons({ everywhere = false }: { everywhere?: boolean }) {
  const router = useRouter();
  const [confirming, setConfirming] = useState(false);

  async function signOut() {
    await apiSend("/auth/sign-out");
    router.replace("/sign-in");
    router.refresh();
  }

  async function signOutEverywhere() {
    const result = await apiSend<{ sessions_ended: number }>("/auth/sign-out-all");
    if (!result.ok) return result.error.detail;
    router.replace("/sign-in");
    router.refresh();
    return null;
  }

  return (
    <div className="flex flex-wrap gap-3">
      <button type="button" className={secondaryButton} onClick={signOut}>
        Sign out
      </button>
      {everywhere ? (
        <>
          <button type="button" className={secondaryButton} onClick={() => setConfirming(true)}>
            Sign out of all devices
          </button>
          <ConfirmDialog
            open={confirming}
            title="Sign out of all devices?"
            message="You will be signed out here and on every other phone or computer where you are signed in."
            confirmLabel="Sign out everywhere"
            onConfirm={signOutEverywhere}
            onClose={() => setConfirming(false)}
          />
        </>
      ) : null}
    </div>
  );
}
