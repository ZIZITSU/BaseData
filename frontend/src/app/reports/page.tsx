import type { Metadata } from "next";
import Link from "next/link";
import { Suspense } from "react";

import { NotForYou } from "@/components/console-shell";
import { apiGet, getCurrentUser } from "@/lib/api";
import { STATUS_NAMES, type Reports } from "@/lib/types";
import { inputClass, secondaryButton, textLink } from "@/lib/ui";

export const metadata: Metadata = { title: "Reports · ClearIssue" };

const th = "py-2 pr-4 font-medium";
const td = "py-2 pr-4";
const num = "py-2 pr-4 text-right tabular-nums";

// FR-RPT-08: R1 status summary, R3 backlog ageing, the top 10 hotspots and
// the monthly volume. The database scopes and masks the figures
// (FR-RPT-10); this page only lays them out.
export default function ReportsPage({ searchParams }: PageProps<"/reports">) {
  return (
    <>
      <h1 className="text-2xl font-bold tracking-tight text-ink">Reports</h1>
      <Suspense fallback={<p className="text-muted">Loading reports…</p>}>
        <ReportsContent searchParams={searchParams} />
      </Suspense>
    </>
  );
}

function one(value: string | string[] | undefined): string {
  return (Array.isArray(value) ? value[0] : value) ?? "";
}

function validDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || value.startsWith("0000")) return false;
  const date = new Date(value);
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

async function ReportsContent({ searchParams }: { searchParams: PageProps<"/reports">["searchParams"] }) {
  const user = await getCurrentUser();
  if (user.role !== "MANAGEMENT" && user.role !== "INSTITUTION_ADMIN") {
    return <NotForYou role="Management or Institution Admin" />;
  }
  const params = await searchParams;
  const from = one(params.from);
  const to = one(params.to);
  const dateError = (from && !validDate(from)) || (to && !validDate(to))
    ? "Enter valid dates."
    : from && to && from > to
      ? "The start date must not be after the end date."
      : null;
  const query = new URLSearchParams();
  if (from) query.set("from", from);
  if (to) query.set("to", to);
  const reports = dateError ? null : await apiGet<Reports>(`/reports${query.size ? `?${query}` : ""}`);
  const home = user.role === "MANAGEMENT" ? "/manage" : "/admin";

  return (
    <>
      <div className="flex flex-wrap items-end justify-between gap-4">
        <form method="get" className="flex flex-wrap items-end gap-3">
          <label className="flex flex-col gap-1 text-sm">
            <span className="font-medium text-ink">Filed from</span>
            <input type="date" name="from" defaultValue={from} className={inputClass}
              aria-invalid={dateError ? true : undefined} aria-describedby={dateError ? "reports-date-error" : undefined} />
          </label>
          <label className="flex flex-col gap-1 text-sm">
            <span className="font-medium text-ink">to</span>
            <input type="date" name="to" defaultValue={to} className={inputClass}
              aria-invalid={dateError ? true : undefined} aria-describedby={dateError ? "reports-date-error" : undefined} />
          </label>
          <button type="submit" className={secondaryButton}>
            Apply
          </button>
          {from || to ? (
            <Link href="/reports" className={`${textLink} pb-2.5 text-sm`}>
              All time
            </Link>
          ) : null}
          {dateError && (
            <p id="reports-date-error" role="alert" className="w-full text-sm text-danger">{dateError}</p>
          )}
        </form>
        <Link href={home} className={textLink}>
          Back to the console
        </Link>
      </div>
      {reports && <ReportTables reports={reports} departmentOnly={user.role === "MANAGEMENT"} />}
    </>
  );
}

function ReportTables({ reports, departmentOnly }: { reports: Reports; departmentOnly: boolean }) {
  const largest = Math.max(1, ...reports.by_status.map((row) => row.complaints));
  return (
    <>
      <p className="text-sm text-muted">
        {departmentOnly ? "Complaints routed to your department." : "Complaints filed with your institution."}{" "}
        Exact totals exclude sensitive complaints. Sensitive category rows show only a count range.
      </p>

      <section aria-labelledby="by-status" className="flex flex-col gap-3">
        <h2 id="by-status" className="text-lg font-semibold text-ink">
          Complaints by status
        </h2>
        {reports.by_status.length === 0 ? (
          <p className="rounded-md bg-subtle px-4 py-3">No complaints in this period.</p>
        ) : (
          <ul className="flex flex-col gap-2">
            {reports.by_status.map((row) => (
              <li key={row.status} className="grid grid-cols-[12rem_1fr_4rem] items-center gap-3">
                <span>{STATUS_NAMES[row.status]}</span>
                <span className="h-4 rounded bg-subtle" aria-hidden="true">
                  <span className="block h-4 rounded bg-brand" style={{ width: `${(row.complaints / largest) * 100}%` }} />
                </span>
                <span className="text-right tabular-nums">{row.complaints}</span>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section aria-labelledby="summary" className="flex flex-col gap-3">
        <h2 id="summary" className="text-lg font-semibold text-ink">
          Open and closed by department and category
        </h2>
        <table className="w-full text-left">
          <thead className="border-b border-line text-sm text-muted">
            <tr>
              <th scope="col" className={th}>Department</th>
              <th scope="col" className={th}>Category</th>
              <th scope="col" className={`${th} text-right`}>Open</th>
              <th scope="col" className={`${th} text-right`}>Closed</th>
              <th scope="col" className={`${th} text-right`}>Total</th>
            </tr>
          </thead>
          <tbody>
            {reports.summary.map((row) => (
              <tr
                key={`${row.row_level}-${row.department_name}-${row.category_name}`}
                className={`border-b border-line ${row.row_level > 0 ? "bg-subtle font-semibold text-ink" : ""}`}
              >
                <td className={td}>{row.department_name}</td>
                <td className={td}>{row.category_name}</td>
                <td className={num}>{row.open_count}</td>
                <td className={num}>{row.closed_count}</td>
                <td className={num}>{row.total}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      <section aria-labelledby="ageing" className="flex flex-col gap-3">
        <h2 id="ageing" className="text-lg font-semibold text-ink">
          Open backlog by age, today
        </h2>
        <table className="w-full text-left">
          <thead className="border-b border-line text-sm text-muted">
            <tr>
              <th scope="col" className={th}>Age</th>
              <th scope="col" className={`${th} text-right`}>Not escalated</th>
              <th scope="col" className={`${th} text-right`}>Escalation 1</th>
              <th scope="col" className={`${th} text-right`}>Escalation 2</th>
              <th scope="col" className={`${th} text-right`}>Total</th>
            </tr>
          </thead>
          <tbody>
            {reports.ageing.map((row) => (
              <tr key={row.age_bucket} className="border-b border-line">
                <td className={td}>{row.age_bucket}</td>
                <td className={num}>{row.level_0}</td>
                <td className={num}>{row.level_1}</td>
                <td className={num}>{row.level_2}</td>
                <td className={`${num} font-semibold text-ink`}>{row.total}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </section>

      <div className="grid gap-6 lg:grid-cols-2">
        <section aria-labelledby="hotspots" className="flex flex-col gap-3">
          <h2 id="hotspots" className="text-lg font-semibold text-ink">
            Top 10 hotspots
          </h2>
          <p className="text-sm text-muted">Ranks 1–10, including ties.</p>
          {reports.hotspots.length === 0 ? (
            <p className="rounded-md bg-subtle px-4 py-3">No complaints with a location in this period.</p>
          ) : (
            <table className="w-full text-left">
              <thead className="border-b border-line text-sm text-muted">
                <tr>
                  <th scope="col" className={th}>Rank</th>
                  <th scope="col" className={th}>Location</th>
                  <th scope="col" className={th}>Category</th>
                  <th scope="col" className={`${th} text-right`}>Complaints</th>
                </tr>
              </thead>
              <tbody>
                {reports.hotspots.map((row) => (
                  <tr key={`${row.location}-${row.category_name}`} className="border-b border-line">
                    <td className={`${td} tabular-nums`}>{row.hotspot_rank}</td>
                    <td className={`${td} break-words`}>{row.location}</td>
                    <td className={td}>{row.category_name}</td>
                    <td className={num}>{row.complaints}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>

        <section aria-labelledby="monthly" className="flex flex-col gap-3">
          <h2 id="monthly" className="text-lg font-semibold text-ink">
            Complaints per month
          </h2>
          {reports.monthly.length === 0 ? (
            <p className="rounded-md bg-subtle px-4 py-3">No complaints in this period.</p>
          ) : (
            <table className="w-full text-left">
              <thead className="border-b border-line text-sm text-muted">
                <tr>
                  <th scope="col" className={th}>Month</th>
                  <th scope="col" className={`${th} text-right`}>Complaints</th>
                  <th scope="col" className={`${th} text-right`}>Change</th>
                </tr>
              </thead>
              <tbody>
                {reports.monthly.map((row) => (
                  <tr key={row.month} className="border-b border-line">
                    <td className={td}>
                      {new Date(row.month).toLocaleDateString("en-GB", { month: "long", year: "numeric", timeZone: "UTC" })}
                    </td>
                    <td className={num}>{row.complaints}</td>
                    <td className={num}>
                      {row.change_pct === null ? "—" : `${row.change_pct > 0 ? "+" : ""}${row.change_pct}%`}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
      </div>
    </>
  );
}
