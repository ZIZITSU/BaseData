import Link from "next/link";
import type { ReactNode } from "react";

import { inputClass } from "@/lib/ui";

/** The ClearIssue mark: a dark rounded square with an exclamation mark. */
export function BrandMark({ size = "size-6" }: { size?: string }) {
  return (
    <svg aria-hidden="true" viewBox="0 0 32 32" className={`${size} shrink-0`}>
      <rect width="32" height="32" rx="8" className="fill-ink" />
      <rect x="14" y="7" width="4" height="12" rx="2" className="fill-canvas" />
      <circle cx="16" cy="24" r="2.25" className="fill-canvas" />
    </svg>
  );
}

/** The mark with the name, linking home. */
export function BrandLink() {
  return (
    <Link
      href="/"
      className="flex shrink-0 items-center gap-2 rounded-md px-1.5 py-1 transition-colors hover:bg-subtle focus-visible:outline-2 focus-visible:outline-brand"
    >
      <BrandMark />
      <span translate="no" className="text-[0.95rem] font-semibold tracking-tight text-ink">
        ClearIssue
      </span>
    </Link>
  );
}

/** Search over the public feed (a plain GET form, so results are a link). */
export function SearchBox({ id }: { id: string }) {
  return (
    <form method="get" action="/public" role="search" className="w-full min-w-0">
      <label htmlFor={id} className="sr-only">
        Search public complaints
      </label>
      <div className="relative">
        <svg
          aria-hidden="true"
          viewBox="0 0 24 24"
          className="pointer-events-none absolute top-1/2 left-2.5 size-4 -translate-y-1/2 fill-none stroke-muted stroke-2"
        >
          <circle cx="11" cy="11" r="7" />
          <path d="m20 20-3.5-3.5" strokeLinecap="round" />
        </svg>
        <input
          id={id}
          name="q"
          type="search"
          placeholder="Search…"
          autoComplete="off"
          className={`${inputClass} py-1.5 pl-8 text-sm`}
        />
      </div>
    </form>
  );
}

/**
 * The slim white bar across the top. Staff consoles show the mark, their
 * title and a search box in it; the complainant screens have those in the
 * sidebar on a desktop (`withSidebar`), so the bar only holds the controls
 * on the right there.
 */
export function TopBar({
  title,
  withSidebar = false,
  children,
}: {
  title?: string;
  withSidebar?: boolean;
  children?: ReactNode;
}) {
  return (
    <header className="sticky top-0 z-10 border-b border-line bg-canvas/85 backdrop-blur-md">
      <div className={`mx-auto flex h-12 w-full items-center gap-3 px-3 sm:px-4 ${title ? "max-w-7xl" : ""}`}>
        <div className={withSidebar ? "lg:hidden" : ""}>
          <BrandLink />
        </div>
        {title ? <span className="hidden shrink-0 text-sm text-muted md:inline">/ {title}</span> : null}
        <div className={`mx-auto w-full max-w-md max-sm:hidden ${withSidebar ? "lg:hidden" : ""}`}>
          <SearchBox id="top-search" />
        </div>
        <div className="ml-auto flex shrink-0 items-center gap-1 sm:gap-1.5">{children}</div>
      </div>
    </header>
  );
}
