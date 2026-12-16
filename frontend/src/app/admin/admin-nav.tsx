"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

// SLA policies, calendar, emergency contacts and the audit log join this
// list in their sprints.
const ITEMS = [
  { href: "/admin", label: "Users and invitations" },
  { href: "/admin/departments", label: "Departments" },
  { href: "/admin/categories", label: "Categories" },
  { href: "/admin/escalations", label: "Escalations" },
  { href: "/admin/audit", label: "Audit log" },
  { href: "/reports", label: "Reports" },
] as const;

export function AdminNav() {
  const pathname = usePathname();
  return (
    <nav aria-label="Admin" className="w-56 shrink-0">
      <ul className="flex flex-col gap-1">
        {ITEMS.map((item) => (
          <li key={item.href}>
            <Link
              href={item.href}
              aria-current={pathname === item.href ? "page" : undefined}
              className="block rounded-md px-3 py-2 text-body hover:bg-subtle focus-visible:outline-2 focus-visible:outline-brand aria-[current=page]:bg-subtle aria-[current=page]:font-semibold aria-[current=page]:text-ink"
            >
              {item.label}
            </Link>
          </li>
        ))}
      </ul>
    </nav>
  );
}
