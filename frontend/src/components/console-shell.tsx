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
        <Link href="/public" className={`${textLink} hidden px-2 text-sm lg:inline`}>
          Public feed
        </Link>
        <Link href="/emergency" className={`${textLink} hidden px-2 text-sm lg:inline`}>
          Emergency
        </Link>
        <NotificationBell />
        <SignOutButtons />
      </TopBar>
      {/* The console sits on one white sheet over the grey page. */}
      <div className="mx-auto flex w-full max-w-7xl flex-1 flex-col sm:px-4 sm:py-5">
        <div className="flex flex-1 flex-col bg-canvas sm:rounded-md sm:border sm:border-line">{children}</div>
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
