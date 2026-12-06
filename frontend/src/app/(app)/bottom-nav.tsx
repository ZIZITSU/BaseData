"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

// UI-01: Home, Public (the feed, S4-01), Emergency (FR-EMC-03), Profile.
const ITEMS = [
  { href: "/", label: "Home" },
  { href: "/public", label: "Public" },
  { href: "/emergency", label: "Emergency" },
  { href: "/profile", label: "Profile" },
];

/** The bottom navigation with the current page highlighted. */
export function BottomNav() {
  return <BottomNavLinks pathname={usePathname()} />;
}

/** Without a pathname (while it streams in) no item is highlighted. */
export function BottomNavLinks({ pathname }: { pathname: string | null }) {
  return (
    <nav
      aria-label="Main"
      className="fixed inset-x-0 bottom-0 z-10 border-t border-line bg-canvas pb-[env(safe-area-inset-bottom)]"
    >
      <ul className="mx-auto flex max-w-2xl">
        {ITEMS.map((item) => {
          const current = pathname !== null && (item.href === "/" ? pathname === "/" : pathname.startsWith(item.href));
          return (
            <li key={item.href} className="flex-1">
              <Link
                href={item.href}
                aria-current={current ? "page" : undefined}
                className={`block py-4 text-center text-sm focus-visible:outline-2 focus-visible:-outline-offset-2 focus-visible:outline-ink ${
                  current ? "font-semibold text-ink" : "text-muted hover:text-ink"
                }`}
              >
                {item.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
