"use client";

import Link from "next/link";
import { useEffect, useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { Badge, StatusPill } from "@/components/status-pill";
import { apiRead } from "@/lib/client-api";
import { formatDateTime } from "@/lib/format";
import { PRIORITY_LABELS, STATUS_NAMES, type EligibleWorker, type ManageDashboard, type Overview } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton, textLink } from "@/lib/ui";

const FILTERS = {
  all: { label: "All", statuses: null },
  pending: { label: "Pending", statuses: ["SUBMITTED", "UNDER_REVIEW", "APPROVED"] },
  progress: { label: "In progress", statuses: ["ASSIGNED", "IN_PROGRESS", "AWAITING_VERIFICATION"] },
  resolved: { label: "Resolved", statuses: ["RESOLVED", "CLOSED"] },
  capacity: { label: "Unassigned: no capacity", statuses: null },
} as const;
type Filter = keyof typeof FILTERS;

// Statuses in which work can be (re)assigned (assign_work_order).
const ASSIGNABLE = ["APPROVED", "ASSIGNED", "IN_PROGRESS"];

// FR-RPT-04, FR-ASG-01..06: the department's complaints with the stat bar,
// and assigning, reassigning or unassigning a worker.
export function ManagePanel({ dashboard }: { dashboard: ManageDashboard }) {
  const [filter, setFilter] = useState<Filter>("all");
  const [search, setSearch] = useState("");
  const [assigning, setAssigning] = useState<Overview | null>(null);
  const [unassigning, setUnassigning] = useState<Overview | null>(null);
  const { stats } = dashboard;

  const query = search.trim().toLowerCase();
  const rows = dashboard.complaints.filter((c) => {
    const statuses: readonly string[] | null = FILTERS[filter].statuses;
    if (statuses && !statuses.includes(c.status)) return false;
    if (filter === "capacity" && !(c.is_no_capacity && c.status === "APPROVED")) return false;
    return !query || c.title.toLowerCase().includes(query) || c.public_ref.toLowerCase().includes(query);
  });

  return (
    <>
      <dl className="grid grid-cols-2 gap-3 sm:grid-cols-5">
        {(
          [
            ["Total", stats.total],
            ["Pending", stats.pending],
            ["In progress", stats.in_progress],
            ["Resolved", stats.resolved],
            ["Breached", stats.breached],
          ] as const
        ).map(([label, value]) => (
          <div key={label} className="flex flex-col gap-1 rounded-2xl border border-line px-4 py-3">
            <dt className="text-sm text-muted">{label}</dt>
            <dd className={`text-2xl font-semibold tabular-nums ${label === "Breached" && value > 0 ? "text-danger" : "text-ink"}`}>
              {value}
            </dd>
          </div>
        ))}
      </dl>

      <div className="flex flex-wrap items-center gap-2">
        {(Object.keys(FILTERS) as Filter[]).map((key) => (
          <button
            key={key}
            type="button"
            aria-pressed={filter === key}
            onClick={() => setFilter(key)}
            className={`${secondaryButton} py-1.5 text-sm aria-pressed:border-ink aria-pressed:bg-ink aria-pressed:text-canvas`}
          >
            {FILTERS[key].label}
          </button>
        ))}
        <span className="flex-1" />
        <label htmlFor="search" className="sr-only">
          Search by ID or title
        </label>
        <input
          id="search"
          type="search"
          value={search}
          onChange={(event) => setSearch(event.target.value)}
          placeholder="Search by ID or title…"
          autoComplete="off"
          className={`${inputClass} w-64 py-2`}
        />
      </div>

      {rows.length === 0 ? (
        <p className="rounded-xl bg-subtle px-4 py-3">No complaints here.</p>
      ) : (
        <table className="w-full text-left">
          <thead className="border-b border-line text-sm text-muted">
            <tr>
              <th scope="col" className="py-2 font-medium">ID</th>
              <th scope="col" className="py-2 font-medium">Title</th>
              <th scope="col" className="py-2 font-medium">Category</th>
              <th scope="col" className="py-2 font-medium">Priority</th>
              <th scope="col" className="py-2 font-medium">Status</th>
              <th scope="col" className="py-2 font-medium">Worker</th>
              <th scope="col" className="py-2 font-medium">Filed</th>
              <th scope="col" className="py-2 font-medium"><span className="sr-only">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            {rows.map((complaint) => (
              <tr key={complaint.complaint_id} className="border-b border-line align-top">
                <td className="py-2.5 font-mono text-sm whitespace-nowrap text-muted">{complaint.public_ref}</td>
                <td className="max-w-72 py-2.5 break-words">
                  <Link href={`/complaints/${complaint.complaint_id}`} className={textLink}>
                    {complaint.title}
                  </Link>
                </td>
                <td className="py-2.5">{complaint.category_name}</td>
                <td className="py-2.5">{PRIORITY_LABELS[complaint.priority]}</td>
                <td className="py-2.5">
                  <span className="flex flex-wrap items-center gap-1.5">
                    <StatusPill status={complaint.status} />
                    <span className="text-sm text-muted">{STATUS_NAMES[complaint.status]}</span>
                  </span>
                </td>
                <td className="py-2.5">
                  {complaint.assignee_name ??
                    (complaint.is_no_capacity && complaint.status === "APPROVED" ? <Badge>No capacity</Badge> : "—")}
                </td>
                <td className="py-2.5 text-sm whitespace-nowrap">{formatDateTime(complaint.created_at)}</td>
                <td className="py-2.5 text-right whitespace-nowrap">
                  <span className="inline-flex gap-2">
                    {ASSIGNABLE.includes(complaint.status) ? (
                      <button type="button" className={`${primaryButton} py-1.5 text-sm`} onClick={() => setAssigning(complaint)}>
                        {complaint.assignee_id ? "Reassign" : "Assign"}{" "}
                        <span className="sr-only">{complaint.public_ref}</span>
                      </button>
                    ) : null}
                    {complaint.status === "ASSIGNED" ? (
                      <button type="button" className={`${secondaryButton} py-1.5 text-sm`} onClick={() => setUnassigning(complaint)}>
                        Unassign <span className="sr-only">{complaint.public_ref}</span>
                      </button>
                    ) : null}
                  </span>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      )}

      <Dialog
        open={assigning !== null}
        title={assigning ? `${assigning.assignee_id ? "Reassign" : "Assign"} ${assigning.public_ref}` : "Assign"}
        onClose={() => setAssigning(null)}
      >
        {assigning ? <AssignForm key={assigning.complaint_id} complaint={assigning} onDone={() => setAssigning(null)} /> : null}
      </Dialog>
      <Dialog
        open={unassigning !== null}
        title={unassigning ? `Unassign ${unassigning.public_ref}` : "Unassign"}
        onClose={() => setUnassigning(null)}
      >
        {unassigning ? (
          <UnassignForm key={unassigning.complaint_id} complaint={unassigning} onDone={() => setUnassigning(null)} />
        ) : null}
      </Dialog>
    </>
  );
}

function AssignForm({ complaint, onDone }: { complaint: Overview; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);
  const [workers, setWorkers] = useState<EligibleWorker[] | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const reassigning = complaint.assignee_id !== null;

  // The eligible workers, loaded when the dialog opens.
  useEffect(() => {
    let current = true;
    apiRead<EligibleWorker[]>(`/manage/complaints/${complaint.complaint_id}/workers`).then((result) => {
      if (!current) return;
      if (result.ok) setWorkers(result.data);
      else setLoadError(result.error.detail);
    });
    return () => {
      current = false;
    };
  }, [complaint.complaint_id]);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const worker = form.get("worker_id");
    const task = String(form.get("task_description") ?? "").trim();
    const note = String(form.get("note") ?? "").trim();
    const found: Record<string, string> = {};
    if (!worker) found.worker_id = "Choose a worker";
    if (!task) found.task_description = "Describe the task in 1–500 characters";
    if (reassigning && !note) found.note = "Please say why you are reassigning";
    if (Object.keys(found).length > 0) return setErrors(found);
    send(`/manage/complaints/${complaint.complaint_id}/assign`, {
      worker_id: Number(worker),
      task_description: task,
      note: note || null,
    });
  }

  const suggested = workers?.find((w) => w.is_suggested && !w.is_current);

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p className="font-semibold break-words text-ink">{complaint.title}</p>
      <FormAlert message={loadError ?? errors.form} />
      <fieldset className="flex flex-col gap-2" aria-describedby={errors.worker_id ? "worker_id-error" : undefined}>
        <legend className="mb-1.5 font-medium text-ink">Worker</legend>
        {workers === null && !loadError ? <p className="text-muted">Loading workers…</p> : null}
        {workers?.length === 0 ? (
          <p className="rounded-xl bg-subtle px-4 py-3">
            No active worker of this department has a skill for this category. The Institution Admin can add
            skills to a worker.
          </p>
        ) : null}
        {workers?.map((worker) => (
          <label
            key={worker.user_id}
            className="flex items-center gap-3 rounded-xl border border-line px-3 py-2 has-checked:border-ink"
          >
            <input
              type="radio"
              name="worker_id"
              value={worker.user_id}
              disabled={worker.is_current}
              defaultChecked={worker.user_id === suggested?.user_id}
              className="size-4 accent-ink"
            />
            <span className="flex-1">
              {worker.full_name}
              {worker.is_current ? <span className="text-muted"> (assigned now)</span> : null}
            </span>
            {worker.is_suggested ? <Badge>Suggested</Badge> : null}
            <span className="text-sm text-muted tabular-nums">Load {worker.load}</span>
          </label>
        ))}
        {errors.worker_id ? (
          <p id="worker_id-error" className="text-sm text-danger">
            {errors.worker_id}
          </p>
        ) : null}
      </fieldset>
      <Field name="task_description" label="Task" required error={errors.task_description}>
        <textarea
          {...fieldAria("task_description", errors.task_description)}
          rows={3}
          maxLength={500}
          defaultValue={complaint.title}
          className={inputClass}
        />
      </Field>
      <Field
        name="note"
        label={reassigning ? "Why reassign?" : "Note"}
        required={reassigning}
        error={errors.note}
      >
        <textarea {...fieldAria("note", errors.note)} rows={2} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending || !workers?.length}>
          {pending ? "Saving…" : reassigning ? "Reassign" : "Assign"}
        </button>
      </div>
    </form>
  );
}

function UnassignForm({ complaint, onDone }: { complaint: Overview; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const note = String(new FormData(event.currentTarget).get("note") ?? "").trim();
    if (!note) return setErrors({ note: "Please say why, in at most 500 characters" });
    send(`/manage/complaints/${complaint.complaint_id}/unassign`, { note });
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p>
        {complaint.assignee_name}&apos;s work order is cancelled and the complaint comes back to you, approved
        and waiting for a worker.
      </p>
      <FormAlert message={errors.form} />
      <Field name="note" label="Why?" required error={errors.note}>
        <textarea {...fieldAria("note", errors.note)} rows={2} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : "Unassign"}
        </button>
      </div>
    </form>
  );
}
