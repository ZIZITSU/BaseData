import "server-only";

import { cookies } from "next/headers";
import { notFound, redirect } from "next/navigation";

import type { CurrentUser } from "./types";

// Where the Next.js server reaches FastAPI (docker-compose: http://api:8000).
const apiUrl = process.env.API_INTERNAL_URL ?? "http://localhost:8000";

/**
 * GET from the API in a server component, as the signed-in user: the
 * browser's cookies are forwarded. Not signed in (401) goes to the sign-in
 * page; 404 shows the not-found page. Reads request data, so call it inside
 * a <Suspense> boundary (cacheComponents).
 */
export async function apiGet<T>(path: string): Promise<T> {
  const cookieHeader = (await cookies()).toString();
  const response = await fetch(`${apiUrl}/api/v1${path}`, {
    headers: { cookie: cookieHeader },
    cache: "no-store",
  });
  if (response.status === 401) redirect("/sign-in");
  if (response.status === 404) notFound();
  if (!response.ok) throw new Error(`GET ${path} failed with ${response.status}`);
  return (await response.json()) as T;
}

/** The signed-in user; redirects to sign-in when there is none. */
export function getCurrentUser(): Promise<CurrentUser> {
  return apiGet<CurrentUser>("/auth/me");
}
