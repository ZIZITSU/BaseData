import Link from "next/link";
import type { ReactNode } from "react";

import { textLink } from "@/lib/ui";

import { NotificationBell } from "./notification-bell";
import { SignOutButtons } from "./sign-out-buttons";

// Frame of the desktop staff consoles (wireframe 11): title bar with the
// console name and sign-out, then the console's own content.
export function ConsoleShell({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <header className="border-b border-line">
        <div className="mx-auto flex w-full max-w-7xl items-center justify-between gap-4 px-6 py-3">
          <p className="text-lg font-bold text-ink">
            <span translate="no">ClearIssue</span> · {title}
          </p>
          <div className="flex items-center gap-3">
            <Link href="/public" className={textLink}>
              Public feed
            </Link>
            <Link href="/emergency" className={textLink}>
              Emergency
            </Link>
            <NotificationBell />
            <SignOutButtons />
          </div>
        </div>
      </header>
      {children}
    </div>
  );
}

/** A message shown instead of a console to someone with another role. */
export function NotForYou({ role }: { role: string }) {
  return (
    <p className="rounded-xl bg-subtle px-4 py-3">
      This console is for {role} accounts. Your own work is on the{" "}
      <Link href="/" className={textLink}>
        home page
      </Link>
      .
    </p>
  );
}
