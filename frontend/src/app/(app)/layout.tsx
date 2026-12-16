import { Suspense } from "react";

import { TopBar } from "@/components/top-bar";

import { BottomNav, BottomNavLinks } from "./bottom-nav";
import { UserMenu } from "./user-menu";

// Complainant screens (UI-01): the top bar with the search in the centre and
// the bottom navigation, both always visible and above the content, on
// every screen size. The page is a centred 42rem column, unless it holds a
// [data-wide] element (a feed complaint and its side panel). The bottom
// padding keeps the last item clear of the bottom navigation. The frame
// renders at once; the user menu and each page stream in behind <Suspense>.
export default function AppLayout({ children }: LayoutProps<"/">) {
  return (
    <div className="flex min-h-full flex-1 flex-col">
      <TopBar>
        <Suspense fallback={null}>
          <UserMenu />
        </Suspense>
      </TopBar>
      <main
        id="main"
        className="mx-auto flex w-full max-w-2xl min-w-0 flex-1 flex-col gap-4 px-4 pt-5 pb-[calc(6rem+env(safe-area-inset-bottom))] sm:px-6 sm:pt-6 has-[[data-wide]]:max-w-5xl"
      >
        {children}
      </main>
      {/* The current path is request data on dynamic routes such as /complaints/[id]. */}
      <Suspense fallback={<BottomNavLinks pathname={null} />}>
        <BottomNav />
      </Suspense>
    </div>
  );
}
