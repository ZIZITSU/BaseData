import Link from "next/link";
import type { ReactNode } from "react";

import { textLink } from "@/lib/ui";

import { NotificationBell } from "./notification-bell";
import { SignOutButtons } from "./sign-out-buttons";
import { TopBar } from "./top-bar";

// Frame of the desktop staff consoles (wireframe 11): the top bar with the
// console name, links and sign-out, then the console's own content.
export function ConsoleShell({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <TopBar title={title}>
        <Link href="/public" className="hidden rounded-md px-2 py-1 text-sm text-muted transition-colors hover:bg-subtle hover:text-ink lg:inline">
          Public feed
        </Link>
        <Link href="/emergency" className="hidden rounded-md px-2 py-1 text-sm text-muted transition-colors hover:bg-subtle hover:text-ink lg:inline">
          Emergency
        </Link>
        <NotificationBell />
        <SignOutButtons />
      </TopBar>
      <div className="mx-auto flex w-full max-w-7xl flex-1 flex-col sm:pt-2">
        <div className="flex flex-1 flex-col bg-canvas">{children}</div>
      </div>
    </div>
  );
}

/** A message shown instead of a console to someone with another role. */
export function NotForYou({ role }: { role: string }) {
  return (
    <p className="rounded-md bg-subtle px-4 py-3">
      This console is for {role} accounts. Your own work is on the{" "}
      <Link href="/" className={textLink}>
        home page
      </Link>
      .
    </p>
  );
}
