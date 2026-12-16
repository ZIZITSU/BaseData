"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

const ITEMS = [
  { href: "/review", label: "Review queue" },
  { href: "/review/moderation", label: "Moderation" },
] as const;

export function ReviewNav() {
  const pathname = usePathname();
  return (
    <nav aria-label="Review console" className="flex gap-2">
      {ITEMS.map((item) => (
        <Link
          key={item.href}
          href={item.href}
          aria-current={pathname === item.href ? "page" : undefined}
          className="rounded-md px-3 py-1.5 text-body hover:bg-subtle focus-visible:outline-2 focus-visible:outline-brand aria-[current=page]:bg-subtle aria-[current=page]:font-semibold aria-[current=page]:text-ink"
        >
          {item.label}
        </Link>
      ))}
    </nav>
  );
}
