import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { FeedCard } from "@/components/feed-card";
import { apiGet } from "@/lib/api";
import type { Category, FeedPage } from "@/lib/types";
import { inputClass, navItem, secondaryButton, textLink } from "@/lib/ui";

export const metadata: Metadata = { title: "Public · ClearIssue" };

// "Hot" (the default) weighs upvotes against age; "New"; "Top" is the most
// upvoted (GET /public/complaints?sort=..., FR-PUB-07).
const SORTS = [
  { value: "hot", label: "Hot", icon: "M12 22c4.4 0 7-3 7-7 0-5-4-6-5-11-2 2-2 5-2 5s-2-1-2-4c-3 3-5 6-5 10 0 4 2.6 7 7 7z" },
  { value: "newest", label: "New", icon: "M12 3l2.5 6.5L21 12l-6.5 2.5L12 21l-2.5-6.5L3 12l6.5-2.5z" },
  { value: "upvotes", label: "Top", icon: "M4 20h16M7 16V9M12 16V4M17 16v-5" },
] as const;

const STATUSES = [
  ["", "Any status"],
  ["PENDING", "Pending"],
  ["IN_PROGRESS", "In progress"],
  ["RESOLVED", "Resolved"],
] as const;

type FeedFilters = { q: string; status: string; category_id: string; sort: string };

// FR-PUB-01..08: the institution's public, verified complaints, as a feed
// with sort tabs and, on a desktop, a sidebar of categories and statuses.
// Every filter is a link, so a filtered feed can be shared.
export default function PublicPage(props: PageProps<"/public">) {
  return (
    <div data-wide className="flex flex-col gap-4">
      <Suspense fallback={<FeedSkeleton />}>
        <Feed searchParams={props.searchParams} />
      </Suspense>
    </div>
  );
}

function one(value: string | string[] | undefined): string {
  return (Array.isArray(value) ? value[0] : value) ?? "";
}

/** The feed's URL with some filters changed; the page always starts at 1. */
function feedHref(filters: FeedFilters, change: Partial<FeedFilters>): string {
  const query = new URLSearchParams(Object.entries({ ...filters, ...change }).filter(([, v]) => v !== ""));
  if (query.get("sort") === "hot") query.delete("sort");
  const text = query.toString();
  return text ? `/public?${text}` : "/public";
}

async function Feed({ searchParams }: { searchParams: PageProps<"/public">["searchParams"] }) {
  const params = await searchParams;
  const sort = one(params.sort);
  const filters: FeedFilters = {
    q: one(params.q),
    status: one(params.status),
    category_id: one(params.category_id),
    sort: sort === "newest" || sort === "upvotes" ? sort : "hot",
  };
  const page = Math.max(1, Number(one(params.page)) || 1);
  const query = new URLSearchParams(Object.entries(filters).filter(([, v]) => v !== ""));
  const [feed, categories] = await Promise.all([
    apiGet<FeedPage>(`/public/complaints?${query}&page=${page}`),
    apiGet<Category[]>("/categories"),
  ]);
  const visible = categories.filter((c) => !c.is_sensitive);
  const current = visible.find((c) => String(c.category_id) === filters.category_id);
  const here = feedHref(filters, {});
  const pageHref = (n: number) => `${here}${here.includes("?") ? "&" : "?"}page=${n}`;

  return (
    <div className="grid items-start gap-8 lg:grid-cols-[minmax(0,1fr)_16rem]">
      <div className="flex min-w-0 flex-col gap-4">
        <header className="flex flex-col gap-1">
          <h1 className="text-3xl font-bold tracking-tight text-ink">{current ? current.name : "Public complaints"}</h1>
          <p className="text-muted">
            {filters.q ? (
              <>
                Results for <span className="font-medium text-ink">“{filters.q}”</span> ·{" "}
                <Link href={feedHref(filters, { category_id: "", q: "" })} className={textLink}>
                  Clear
                </Link>
              </>
            ) : current ? (
              <>
                Public complaints in this category ·{" "}
                <Link href={feedHref(filters, { category_id: "" })} className={textLink}>
                  All categories
                </Link>
              </>
            ) : (
              "Approved complaints at your institution. Upvote the ones that affect you too."
            )}
          </p>
        </header>

        <nav aria-label="Sort" className="flex flex-wrap items-center gap-1 border-b border-line pb-2">
          {SORTS.map((s) => {
            const active = filters.sort === s.value;
            return (
              <Link
                key={s.value}
                href={feedHref(filters, { sort: s.value })}
                aria-current={active ? "page" : undefined}
                className={`inline-flex items-center gap-1.5 rounded-md px-2.5 py-1 text-sm transition-colors duration-150 focus-visible:outline-2 focus-visible:outline-brand ${
                  active ? "bg-subtle font-medium text-ink" : "text-muted hover:bg-subtle hover:text-ink"
                }`}
              >
                <svg aria-hidden="true" viewBox="0 0 24 24" className="size-4 fill-none stroke-current stroke-2">
                  <path d={s.icon} strokeLinecap="round" strokeLinejoin="round" />
                </svg>
                {s.label}
              </Link>
            );
          })}
          {/* On a phone the filters sit here; the sidebar has them on a desktop. */}
          <details className="relative ml-auto lg:hidden">
            <summary className="cursor-pointer list-none rounded-md px-2.5 py-1 text-sm text-muted transition-colors hover:bg-subtle hover:text-ink">
              Filter
            </summary>
            <div className="absolute right-0 z-20 mt-2 flex w-72 flex-col gap-4 rounded-lg border border-line bg-canvas p-3 shadow-[0_8px_24px_-6px_rgb(55_53_47/0.18)] motion-safe:animate-rise">
              {/* The top bar has no search box on a phone. */}
              <form method="get" action="/public" role="search">
                <label htmlFor="feed-search" className="sr-only">
                  Search public complaints
                </label>
                <input
                  id="feed-search"
                  name="q"
                  type="search"
                  defaultValue={filters.q}
                  placeholder="Search…"
                  autoComplete="off"
                  className={`${inputClass} py-1.5 text-sm`}
                />
              </form>
              <FilterLinks filters={filters} categories={visible} />
            </div>
          </details>
        </nav>

        {feed.items.length === 0 ? (
          <div className="flex flex-col items-center gap-1 rounded-lg border border-dashed border-line py-12 text-center motion-safe:animate-fade-in">
            <p className="font-medium text-ink">No public complaints match</p>
            <p className="text-sm text-muted">Try another category or status, or clear the search.</p>
          </div>
        ) : (
          <ul className="flex flex-col gap-2.5">
            {feed.items.map((complaint, i) => (
              // The cards settle in one after another (capped, so long pages are not slow).
              <li
                key={complaint.complaint_id}
                className="motion-safe:animate-rise"
                style={{ animationDelay: `${Math.min(i, 8) * 35}ms` }}
              >
                <FeedCard complaint={complaint} />
              </li>
            ))}
          </ul>
        )}
        <nav aria-label="Pages" className="flex justify-between">
          {page > 1 ? (
            <Link href={pageHref(page - 1)} className={`${secondaryButton} py-1.5`}>
              ‹ Previous
            </Link>
          ) : (
            <span />
          )}
          {feed.has_more ? (
            <Link href={pageHref(page + 1)} className={`${secondaryButton} py-1.5`}>
              Next ›
            </Link>
          ) : null}
        </nav>
      </div>

      <aside className="sticky top-20 hidden flex-col gap-5 lg:flex" aria-label="Filters">
        <section>
          <FilterLinks filters={filters} categories={visible} />
        </section>
      </aside>
    </div>
  );
}

/** Categories (like communities) and statuses, each a link. */
function FilterLinks({ filters, categories }: { filters: FeedFilters; categories: Category[] }) {
  return (
    <div className="flex flex-col gap-5">
      <div className="flex flex-col gap-1">
        <h2 className="px-2.5 text-xs font-medium text-muted">Categories</h2>
        <ul className="flex flex-col gap-px">
          <li>
            <Link href={feedHref(filters, { category_id: "" })} className={navItem(filters.category_id === "")}>
              All categories
            </Link>
          </li>
          {categories.map((c) => {
            const active = filters.category_id === String(c.category_id);
            return (
              <li key={c.category_id}>
                <Link
                  href={feedHref(filters, { category_id: String(c.category_id) })}
                  aria-current={active ? "page" : undefined}
                  className={`${navItem(active)} ${c.parent_id ? "pl-7" : ""}`}
                >
                  <span className="truncate">{c.name}</span>
                </Link>
              </li>
            );
          })}
        </ul>
      </div>
      <div className="flex flex-col gap-1.5">
        <h2 className="px-2.5 text-xs font-medium text-muted">Status</h2>
        <ul className="flex flex-wrap gap-1.5 px-2.5">
          {STATUSES.map(([value, label]) => (
            <li key={value}>
              <Link
                href={feedHref(filters, { status: value })}
                aria-current={filters.status === value ? "page" : undefined}
                className={`inline-flex rounded-md border px-2 py-0.5 text-xs transition-colors duration-150 focus-visible:outline-2 focus-visible:outline-brand ${
                  filters.status === value
                    ? "border-ink bg-ink text-canvas"
                    : "border-line text-body hover:bg-subtle"
                }`}
              >
                {label}
              </Link>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

function FeedSkeleton() {
  return (
    <div className="flex flex-col gap-2.5" aria-busy="true">
      <p className="sr-only">Loading the feed…</p>
      {[0, 1, 2].map((i) => (
        <div key={i} className="h-32 rounded-lg bg-subtle motion-safe:animate-pulse" />
      ))}
    </div>
  );
}
