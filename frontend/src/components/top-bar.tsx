import Link from "next/link";
import type { ReactNode } from "react";

import { inputClass } from "@/lib/ui";

/** The ClearIssue mark: an orange disc with an exclamation mark. */
export function BrandMark({ size = "size-8" }: { size?: string }) {
  return (
    <svg aria-hidden="true" viewBox="0 0 32 32" className={`${size} shrink-0`}>
      <circle cx="16" cy="16" r="16" className="fill-upvote" />
      <rect x="14" y="7" width="4" height="12" rx="2" className="fill-canvas" />
      <circle cx="16" cy="24" r="2.25" className="fill-canvas" />
    </svg>
  );
}

/**
 * The white bar across the top of every signed-in screen: the mark, a search
 * box over the public feed, and the screen's own controls on the right.
 */
export function TopBar({ title, children }: { title?: string; children?: ReactNode }) {
  return (
    <header className="sticky top-0 z-10 border-b border-line bg-canvas">
      {/* Staff consoles (with a title) are wider than the complainant screens. */}
      <div className={`mx-auto flex h-12 w-full items-center gap-3 px-4 lg:px-6 ${title ? "max-w-7xl" : "max-w-6xl"}`}>
        <Link
          href="/"
          className="flex shrink-0 items-center gap-2 rounded-full focus-visible:outline-2 focus-visible:outline-brand"
        >
          <BrandMark />
          <span translate="no" className="hidden text-lg font-bold text-ink sm:inline">
            clearissue
          </span>
        </Link>
        {title ? <span className="hidden shrink-0 text-sm font-medium text-muted md:inline">{title}</span> : null}
        <form method="get" action="/public" role="search" className="mx-auto w-full max-w-xl min-w-0 max-sm:hidden">
          <label htmlFor="top-search" className="sr-only">
            Search public complaints
          </label>
          <input
            id="top-search"
            name="q"
            type="search"
            placeholder="Search public complaints…"
            autoComplete="off"
            className={`${inputClass} rounded-full bg-subtle py-1.5`}
          />
        </form>
        <div className="ml-auto flex shrink-0 items-center gap-1 sm:ml-0 sm:gap-2">{children}</div>
      </div>
    </header>
  );
}
