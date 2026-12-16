import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { FeedCard } from "@/components/feed-card";
import { BrandMark } from "@/components/top-bar";
import { apiGet, getCurrentUser } from "@/lib/api";
import type { Category, FeedPage } from "@/lib/types";
import { card, inputClass, primaryButton, secondaryButton } from "@/lib/ui";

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
  const [feed, categories, user] = await Promise.all([
    apiGet<FeedPage>(`/public/complaints?${query}&page=${page}`),
    apiGet<Category[]>("/categories"),
    getCurrentUser(),
  ]);
  const visible = categories.filter((c) => !c.is_sensitive);
  const current = visible.find((c) => String(c.category_id) === filters.category_id);
  const here = feedHref(filters, {});
  const pageHref = (n: number) => `${here}${here.includes("?") ? "&" : "?"}page=${n}`;

  return (
    <div className="grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_19rem]">
      <div className="flex min-w-0 flex-col gap-3">
        <h1 className="sr-only">Public complaints</h1>
        {current || filters.q ? (
          <div className={`${card} flex flex-wrap items-center gap-2 py-3`}>
            <p className="min-w-0 flex-1 text-sm text-body">
              {current ? (
                <>
                  Showing <span className="font-bold text-ink">c/{current.name}</span>
                </>
              ) : (
                "Showing all categories"
              )}
              {filters.q ? (
                <>
                  {" "}
                  matching <span className="font-bold text-ink">“{filters.q}”</span>
                </>
              ) : null}
            </p>
            <Link href={feedHref(filters, { category_id: "", q: "" })} className={`${secondaryButton} px-3 py-1 text-xs`}>
              Clear
            </Link>
          </div>
        ) : null}

        <nav aria-label="Sort" className={`${card} flex flex-wrap items-center gap-1 px-3 py-2`}>
          {SORTS.map((s) => {
            const active = filters.sort === s.value;
            return (
              <Link
                key={s.value}
                href={feedHref(filters, { sort: s.value })}
                aria-current={active ? "page" : undefined}
                className={`inline-flex items-center gap-1.5 rounded-full px-3 py-1.5 text-sm font-bold focus-visible:outline-2 focus-visible:outline-brand ${
                  active ? "bg-subtle text-brand" : "text-muted hover:bg-subtle"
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
            <summary className="cursor-pointer list-none rounded-full px-3 py-1.5 text-sm font-bold text-muted hover:bg-subtle">
              Filter
            </summary>
            <div className="absolute right-0 z-20 mt-2 flex w-72 flex-col gap-4 rounded-md border border-line bg-canvas p-3 shadow-lg">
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
                  className={`${inputClass} rounded-full bg-subtle py-1.5`}
                />
              </form>
              <FilterLinks filters={filters} categories={visible} />
            </div>
          </details>
        </nav>

        {feed.items.length === 0 ? (
          <div className={`${card} flex flex-col items-center gap-2 py-10 text-center`}>
            <p className="font-semibold text-ink">No public complaints match</p>
            <p className="text-sm text-muted">Try another category or status, or clear the search.</p>
          </div>
        ) : (
          <ul className="flex flex-col gap-2.5">
            {feed.items.map((complaint) => (
              <li key={complaint.complaint_id}>
                <FeedCard complaint={complaint} />
              </li>
            ))}
          </ul>
        )}
        <nav aria-label="Pages" className="flex justify-between">
          {page > 1 ? (
            <Link href={pageHref(page - 1)} className={`${secondaryButton} px-4 py-1.5 text-sm`}>
              ‹ Previous
            </Link>
          ) : (
            <span />
          )}
          {feed.has_more ? (
            <Link href={pageHref(page + 1)} className={`${secondaryButton} px-4 py-1.5 text-sm`}>
              Next ›
            </Link>
          ) : null}
        </nav>
      </div>

      <aside className="sticky top-17 hidden flex-col gap-4 lg:flex" aria-label="About and filters">
        <section className="overflow-hidden rounded-md border border-line bg-canvas">
          <div className="h-10 bg-brand" />
          <div className="flex flex-col gap-3 px-4 pb-4">
            <div className="-mt-4 flex items-end gap-2">
              <span className="rounded-full border-4 border-canvas bg-canvas">
                <BrandMark size="size-10" />
              </span>
              <h2 className="pb-1 font-bold text-ink">Public complaints</h2>
            </div>
            <p className="text-sm text-body">
              Approved complaints at your institution. Upvote the ones that affect you too, and follow
              them until they are resolved.
            </p>
            {user.role === "COMPLAINANT" ? (
              <Link href="/complaints/new" className={`${primaryButton} w-full text-sm`}>
                New complaint
              </Link>
            ) : null}
          </div>
        </section>
        <section className={card}>
          <FilterLinks filters={filters} categories={visible} />
        </section>
      </aside>
    </div>
  );
}

/** Categories (like communities) and statuses, each a link. */
function FilterLinks({ filters, categories }: { filters: FeedFilters; categories: Category[] }) {
  const item = (active: boolean) =>
    `flex items-center gap-2 rounded-md px-2 py-1.5 text-sm focus-visible:outline-2 focus-visible:outline-brand ${
      active ? "bg-subtle font-bold text-ink" : "text-body hover:bg-subtle"
    }`;
  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-col gap-1">
        <h2 className="px-2 text-xs font-bold tracking-wide text-muted uppercase">Categories</h2>
        <ul className="flex flex-col">
          <li>
            <Link href={feedHref(filters, { category_id: "" })} className={item(filters.category_id === "")}>
              All categories
            </Link>
          </li>
          {categories.map((c) => (
            <li key={c.category_id}>
              <Link
                href={feedHref(filters, { category_id: String(c.category_id) })}
                aria-current={filters.category_id === String(c.category_id) ? "page" : undefined}
                className={`${item(filters.category_id === String(c.category_id))} ${c.parent_id ? "pl-6" : ""}`}
              >
                <span
                  aria-hidden="true"
                  className="flex size-5 shrink-0 items-center justify-center rounded-full bg-brand text-[0.6rem] font-bold text-canvas"
                >
                  {c.name.charAt(0)}
                </span>
                <span className="truncate">c/{c.name}</span>
              </Link>
            </li>
          ))}
        </ul>
      </div>
      <div className="flex flex-col gap-1">
        <h2 className="px-2 text-xs font-bold tracking-wide text-muted uppercase">Status</h2>
        <ul className="flex flex-wrap gap-1.5 px-2">
          {STATUSES.map(([value, label]) => (
            <li key={value}>
              <Link
                href={feedHref(filters, { status: value })}
                aria-current={filters.status === value ? "page" : undefined}
                className={`inline-flex rounded-full border px-3 py-1 text-xs font-bold focus-visible:outline-2 focus-visible:outline-brand ${
                  filters.status === value ? "border-brand bg-brand text-canvas" : "border-line text-body hover:border-brand"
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
        <div key={i} className="flex h-36 rounded-md motion-safe:animate-pulse border border-line bg-canvas">
          <div className="w-12 bg-subtle" />
        </div>
      ))}
    </div>
  );
}
