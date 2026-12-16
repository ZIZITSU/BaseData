import { Suspense } from "react";

import { TopBar } from "@/components/top-bar";

import { BottomNav, BottomNavLinks, SideNav, SideNavLinks } from "./bottom-nav";
import { UserMenu } from "./user-menu";

// Complainant screens: mobile first, with the bottom navigation (UI-01); on
// a desktop the same links sit in a left column. The page is a grey canvas
// with white cards on it. Pages are one 42rem column, unless they hold a
// [data-wide] element (the feed and its sidebar), which may use the full
// width. The frame renders at once; the user menu and each page stream in
// behind <Suspense>.
export default function AppLayout({ children }: LayoutProps<"/">) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <TopBar>
        <Suspense fallback={null}>
          <UserMenu />
        </Suspense>
      </TopBar>
      <div className="mx-auto flex w-full max-w-6xl flex-1 gap-6 px-4 pt-5 lg:px-6">
        <div className="hidden w-52 shrink-0 lg:block">
          {/* The current path is request data on dynamic routes such as /complaints/[id]. */}
          <Suspense fallback={<SideNavLinks pathname={null} />}>
            <SideNav />
          </Suspense>
        </div>
        <main
          id="main"
          className="flex w-full max-w-2xl min-w-0 flex-1 flex-col gap-4 pb-28 lg:pb-10 has-[[data-wide]]:max-w-none"
        >
          {children}
        </main>
      </div>
      <Suspense fallback={<BottomNavLinks pathname={null} />}>
        <BottomNav />
      </Suspense>
    </div>
  );
}
