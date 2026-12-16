"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

// UI-01: Home, Public (the feed, S4-01), Emergency (FR-EMC-03), Profile.
const ITEMS = [
  { href: "/", label: "Home", icon: "M3 11l9-8 9 8v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z" },
  { href: "/public", label: "Public", icon: "M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18" },
  { href: "/emergency", label: "Emergency", icon: "M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L8 9.8a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2z" },
  { href: "/profile", label: "Profile", icon: "M20 21a8 8 0 0 0-16 0M12 13a5 5 0 1 0 0-10 5 5 0 0 0 0 10z" },
];

function isCurrent(pathname: string | null, href: string) {
  return pathname !== null && (href === "/" ? pathname === "/" : pathname.startsWith(href));
}

function Icon({ d }: { d: string }) {
  return (
    <svg aria-hidden="true" viewBox="0 0 24 24" className="size-5 shrink-0 fill-none stroke-current stroke-2">
      <path d={d} strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
}

/** The bottom navigation (phones) with the current page highlighted. */
export function BottomNav() {
  return <BottomNavLinks pathname={usePathname()} />;
}

/** Without a pathname (while it streams in) no item is highlighted. */
export function BottomNavLinks({ pathname }: { pathname: string | null }) {
  return (
    <nav
      aria-label="Main"
      className="fixed inset-x-0 bottom-0 z-10 border-t border-line bg-canvas pb-[env(safe-area-inset-bottom)] lg:hidden"
    >
      <ul className="mx-auto flex max-w-2xl">
        {ITEMS.map((item) => {
          const current = isCurrent(pathname, item.href);
          return (
            <li key={item.href} className="flex-1">
              <Link
                href={item.href}
                aria-current={current ? "page" : undefined}
                className={`flex flex-col items-center gap-0.5 py-2.5 text-xs focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-brand ${
                  current ? "font-bold text-ink" : "text-muted hover:text-ink"
                }`}
              >
                <Icon d={item.icon} />
                {item.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}

/** The same links as a left column on a desktop. */
export function SideNav() {
  return <SideNavLinks pathname={usePathname()} />;
}

export function SideNavLinks({ pathname }: { pathname: string | null }) {
  return (
    <nav aria-label="Main" className="sticky top-17 flex flex-col gap-0.5">
      {ITEMS.map((item) => {
        const current = isCurrent(pathname, item.href);
        return (
          <Link
            key={item.href}
            href={item.href}
            aria-current={current ? "page" : undefined}
            className={`flex items-center gap-3 rounded-md px-3 py-2 text-sm focus-visible:outline-2 focus-visible:outline-brand ${
              current ? "bg-canvas font-bold text-ink" : "text-body hover:bg-canvas/60"
            }`}
          >
            <Icon d={item.icon} />
            {item.label}
          </Link>
        );
      })}
    </nav>
  );
}
