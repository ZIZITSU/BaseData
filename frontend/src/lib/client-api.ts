// Calls from client components to the API, through the Next.js rewrite of
// /api/* (same origin, so the HttpOnly session cookie goes along).

export type ApiError = { detail: string; field: string | null; code: string | null };

export type ApiResult<T> =
  | { ok: true; status: number; data: T }
  | { ok: false; status: number; error: ApiError };

const NETWORK_ERROR: ApiError = {
  detail: "Could not reach ClearIssue. Check your connection and try again.",
  field: null,
  code: null,
};

/** Send JSON (or a FormData for uploads). Never throws. */
export async function apiSend<T = null>(
  path: string,
  body?: unknown,
  method: "POST" | "PUT" = "POST",
): Promise<ApiResult<T>> {
  const isForm = body instanceof FormData;
  let response: Response;
  try {
    response = await fetch(`/api/v1${path}`, {
      method,
      headers: isForm || body === undefined ? undefined : { "content-type": "application/json" },
      body: isForm ? body : body === undefined ? undefined : JSON.stringify(body),
    });
  } catch {
    return { ok: false, status: 0, error: NETWORK_ERROR };
  }

  const text = await response.text();
  const data = text ? JSON.parse(text) : null;
  if (response.ok) return { ok: true, status: response.status, data: data as T };
  const error: ApiError =
    data && typeof data.detail === "string"
      ? { detail: data.detail, field: data.field ?? null, code: data.code ?? null }
      : { detail: "Something went wrong. Please try again.", field: null, code: null };
  return { ok: false, status: response.status, error };
}

/** GET JSON from a client component. Never throws. */
export async function apiRead<T>(path: string): Promise<ApiResult<T>> {
  let response: Response;
  try {
    response = await fetch(`/api/v1${path}`, { cache: "no-store" });
  } catch {
    return { ok: false, status: 0, error: NETWORK_ERROR };
  }
  const data = await response.json().catch(() => null);
  if (response.ok) return { ok: true, status: response.status, data: data as T };
  return {
    ok: false,
    status: response.status,
    error:
      data && typeof data.detail === "string"
        ? { detail: data.detail, field: data.field ?? null, code: data.code ?? null }
        : { detail: "Something went wrong. Please try again.", field: null, code: null },
  };
}
