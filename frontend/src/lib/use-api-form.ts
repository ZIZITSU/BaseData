"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";

import { apiSend } from "./client-api";
import type { Errors } from "./validation";

/**
 * State for a small console form: sends to the API, shows field errors under
 * their fields and other errors at the top, and refreshes the page's data on
 * success. `onDone` runs after a success (e.g. close the dialog).
 */
export function useApiForm(onDone: () => void) {
  const router = useRouter();
  const [errors, setErrors] = useState<Errors>({});
  const [pending, setPending] = useState(false);

  async function send(path: string, body: unknown, method: "POST" | "PUT" = "POST") {
    setPending(true);
    const result = await apiSend(path, body, method);
    setPending(false);
    if (!result.ok) {
      setErrors({ [result.error.field ?? "form"]: result.error.detail });
      return;
    }
    setErrors({});
    onDone();
    router.refresh();
  }

  return { errors, setErrors, pending, send };
}
