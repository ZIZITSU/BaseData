import Link from "next/link";
import { Suspense } from "react";

import { NotificationBell } from "@/components/notification-bell";

import { BottomNav, BottomNavLinks } from "./bottom-nav";

// Complainant screens: mobile first, with the bottom navigation (UI-01).
// Nothing here reads the session, so the frame renders instantly; each
// page streams its own data in behind <Suspense>.
export default function AppLayout({ children }: LayoutProps<"/">) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <header className="sticky top-0 z-10 border-b border-line bg-canvas">
        <div className="mx-auto flex w-full max-w-2xl items-center justify-between px-4 py-3">
          <Link
            href="/"
            translate="no"
            className="text-lg font-bold text-ink focus-visible:outline-2 focus-visible:outline-ink"
          >
            ClearIssue
          </Link>
          <NotificationBell />
        </div>
      </header>
      <main id="main" className="mx-auto flex w-full max-w-2xl flex-1 flex-col gap-5 px-4 pt-5 pb-28">{children}</main>
      {/* The current path is request data on dynamic routes such as /complaints/[id]. */}
      <Suspense fallback={<BottomNavLinks pathname={null} />}>
        <BottomNav />
      </Suspense>
    </div>
  );
}
