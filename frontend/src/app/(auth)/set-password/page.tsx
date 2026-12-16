import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { textLink } from "@/lib/ui";

import { SetPasswordForm } from "./set-password-form";

// The link token is in the URL: never send it on to another site.
export const metadata: Metadata = { title: "Set your password · ClearIssue", referrer: "no-referrer" };

const apiUrl = process.env.API_INTERNAL_URL ?? "http://localhost:8000";

type TokenInfo = { purpose: "PASSWORD_RESET" | "INVITATION"; full_name: string; email: string };

async function SetPassword({ searchParams }: { searchParams: PageProps<"/set-password">["searchParams"] }) {
  const { token } = await searchParams;
  const value = typeof token === "string" ? token : "";
  const response = value
    ? await fetch(`${apiUrl}/api/v1/auth/token-info?token=${encodeURIComponent(value)}`, { cache: "no-store" })
    : null;

  if (!response?.ok) {
    return (
      <div className="flex flex-col items-center gap-4 text-center">
        <p>This link is invalid or has expired.</p>
        <Link href="/forgot-password" className={textLink}>
          Ask for a new link
        </Link>
      </div>
    );
  }

  const info = (await response.json()) as TokenInfo;
  return (
    <>
      <p className="mb-6 text-center text-muted">
        {info.purpose === "INVITATION"
          ? `Welcome, ${info.full_name}. Choose a password for ${info.email}.`
          : `Choose a new password for ${info.email}.`}
      </p>
      <SetPasswordForm token={value} />
    </>
  );
}

export default function SetPasswordPage(props: PageProps<"/set-password">) {
  return (
    <>
      <h1 className="mb-1 text-center text-2xl font-bold tracking-tight text-ink">Set your password</h1>
      <Suspense fallback={<p className="text-center text-muted">Checking your link…</p>}>
        <SetPassword searchParams={props.searchParams} />
      </Suspense>
    </>
  );
}
