import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { FeedCard } from "@/components/feed-card";
import { apiGet } from "@/lib/api";
import type { Category, FeedPage } from "@/lib/types";
import { inputClass, secondaryButton, textLink } from "@/lib/ui";

export const metadata: Metadata = { title: "Public · ClearIssue" };

const STATUSES = [
  ["", "Any status"],
  ["PENDING", "Pending"],
  ["IN_PROGRESS", "In progress"],
  ["RESOLVED", "Resolved"],
] as const;

// FR-PUB-01..08: the institution's public, verified complaints. Filters are
// a plain GET form, so a filtered feed is a link that can be shared.
export default function PublicPage(props: PageProps<"/public">) {
  return (
    <>
      <h1 className="text-xl font-semibold text-ink">Public complaints</h1>
      <Suspense fallback={<p className="text-muted">Loading the feed…</p>}>
        <Feed searchParams={props.searchParams} />
      </Suspense>
    </>
  );
}

function one(value: string | string[] | undefined): string {
  return (Array.isArray(value) ? value[0] : value) ?? "";
}

async function Feed({ searchParams }: { searchParams: PageProps<"/public">["searchParams"] }) {
  const params = await searchParams;
  const filters = {
    q: one(params.q),
    status: one(params.status),
    category_id: one(params.category_id),
    sort: one(params.sort) === "upvotes" ? "upvotes" : "newest",
  };
  const page = Math.max(1, Number(one(params.page)) || 1);
  const query = new URLSearchParams(Object.entries(filters).filter(([, v]) => v !== ""));
  const [feed, categories] = await Promise.all([
    apiGet<FeedPage>(`/public/complaints?${query}&page=${page}`),
    apiGet<Category[]>("/categories"),
  ]);
  const visible = categories.filter((c) => !c.is_sensitive);

  return (
    <>
      <form method="get" action="/public" role="search" className="flex flex-col gap-2">
        <label htmlFor="q" className="sr-only">
          Search
        </label>
        <input
          id="q"
          name="q"
          type="search"
          defaultValue={filters.q}
          placeholder="Search complaints…"
          autoComplete="off"
          className={inputClass}
        />
        <div className="flex flex-wrap gap-2">
          <label className="sr-only" htmlFor="status">
            Status
          </label>
          <select id="status" name="status" defaultValue={filters.status} className={`${inputClass} w-auto flex-1 py-2`}>
            {STATUSES.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
          <label className="sr-only" htmlFor="category_id">
            Category
          </label>
          <select id="category_id" name="category_id" defaultValue={filters.category_id} className={`${inputClass} w-auto flex-1 py-2`}>
            <option value="">Any category</option>
            {visible.map((c) => (
              <option key={c.category_id} value={c.category_id}>
                {c.parent_id ? "— " : ""}
                {c.name}
              </option>
            ))}
          </select>
          <label className="sr-only" htmlFor="sort">
            Sort
          </label>
          <select id="sort" name="sort" defaultValue={filters.sort} className={`${inputClass} w-auto flex-1 py-2`}>
            <option value="newest">Newest</option>
            <option value="upvotes">Most upvoted</option>
          </select>
          <button type="submit" className={`${secondaryButton} py-2`}>
            Apply
          </button>
        </div>
      </form>

      {feed.items.length === 0 ? (
        <p className="rounded-xl bg-subtle px-4 py-3">No public complaints match.</p>
      ) : (
        <ul className="flex flex-col gap-3">
          {feed.items.map((complaint) => (
            <li key={complaint.complaint_id}>
              <FeedCard complaint={complaint} />
            </li>
          ))}
        </ul>
      )}
      <nav aria-label="Pages" className="flex justify-between">
        {page > 1 ? (
          <Link href={`/public?${query}&page=${page - 1}`} className={textLink}>
            ‹ Newer
          </Link>
        ) : (
          <span />
        )}
        {feed.has_more ? (
          <Link href={`/public?${query}&page=${page + 1}`} className={textLink}>
            Older ›
          </Link>
        ) : null}
      </nav>
    </>
  );
}
