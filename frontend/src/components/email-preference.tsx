"use client";

import { useState } from "react";

import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";

// FR-NOT-03: optional emails on or off. Receipts, review decisions,
// resolutions and alerts are always emailed.
export function EmailPreference({ initial }: { initial: boolean }) {
  const [on, setOn] = useState(initial);
  const [error, setError] = useState<string | null>(null);

  async function change(value: boolean) {
    setOn(value);
    const result = await apiSend("/notifications/preferences", { email_optional_events: value }, "PUT");
    if (!result.ok) {
      setOn(!value);
      setError(result.error.detail);
    } else setError(null);
  }

  return (
    <div className="flex flex-col gap-2">
      <FormAlert message={error} />
      <label className="flex items-start gap-3">
        <input
          type="checkbox"
          checked={on}
          onChange={(event) => change(event.target.checked)}
          className="mt-1 size-4 accent-ink"
        />
        <span>
          <span className="font-medium text-ink">Email me about every update</span>
          <span className="block text-sm text-muted">
            Receipts, review decisions, resolutions and security alerts are always emailed.
          </span>
        </span>
      </label>
    </div>
  );
}
