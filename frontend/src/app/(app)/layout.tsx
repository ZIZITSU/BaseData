import Link from "next/link";
import { Suspense } from "react";

import { BrandLink, SearchBox, TopBar } from "@/components/top-bar";

import { BottomNav, BottomNavLinks, SideNav, SideNavLinks } from "./bottom-nav";
import { UserMenu } from "./user-menu";

// Complainant screens: mobile first, with the bottom navigation (UI-01). On
// a desktop the links, the search and "New complaint" sit in a warm sidebar
// on the left, and the page is a centred 42rem column on white, unless it
// holds a [data-wide] element (the feed and its side panel), which gets
// more room. The frame renders at once; the user menu and each page stream
// in behind <Suspense>.
export default function AppLayout({ children }: LayoutProps<"/">) {
  return (
    <div className="flex min-h-full flex-1">
      <aside className="sticky top-0 hidden h-dvh w-60 shrink-0 flex-col gap-3 border-r border-line bg-sidebar px-2.5 py-3 lg:flex">
        <BrandLink />
        <SearchBox id="side-search" />
        {/* The current path is request data on dynamic routes such as /complaints/[id]. */}
        <Suspense fallback={<SideNavLinks pathname={null} />}>
          <SideNav />
        </Suspense>
        <p className="mt-auto px-2.5 text-xs text-muted">
          In danger to life, call{" "}
          <Link href="tel:999" className="font-medium text-danger hover:underline">
            999
          </Link>
          .
        </p>
      </aside>
      <div className="flex min-w-0 flex-1 flex-col">
        <TopBar withSidebar>
          <Suspense fallback={null}>
            <UserMenu />
          </Suspense>
        </TopBar>
        <main
          id="main"
          className="mx-auto flex w-full max-w-2xl min-w-0 flex-1 flex-col gap-4 px-4 pt-6 pb-28 sm:px-6 lg:pt-10 lg:pb-12 has-[[data-wide]]:max-w-5xl"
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
