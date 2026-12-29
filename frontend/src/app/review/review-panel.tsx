"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { Badge, SlaBadge } from "@/components/status-pill";
import { apiSend } from "@/lib/client-api";
import { formatDateTime } from "@/lib/format";
import {
  DISCARD_REASONS,
  PRIORITY_LABELS,
  type Category,
  type DiscardReason,
  type Overview,
  type Priority,
  type ReviewDepartment,
} from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton, textLink } from "@/lib/ui";

type Tab = "waiting" | "mine";

// FR-REV-01..04: the queue, oldest first. A reviewer claims a complaint
// (locked to them for 4 working hours), then approves and routes it or
// discards it with a reason. The database decides what is allowed.
export function ReviewPanel({
  userId,
  queue,
  departments,
  categories,
}: {
  userId: number;
  queue: Overview[];
  departments: ReviewDepartment[];
  categories: Category[];
}) {
  const router = useRouter();
  const [tab, setTab] = useState<Tab>("waiting");
  const [reviewing, setReviewing] = useState<Overview | null>(null);
  const [error, setError] = useState<string | null>(null);
  const mine = queue.filter((c) => c.claimed_by_id === userId);
  const waiting = queue.filter((c) => c.claimed_by_id !== userId);
  const rows = tab === "waiting" ? waiting : mine;

  async function act(path: string) {
    const result = await apiSend(path);
    setError(result.ok ? null : result.error.detail);
    router.refresh();
    return result.ok;
  }

  async function claim(complaint: Overview) {
    if (await act(`/review/${complaint.complaint_id}/claim`)) setReviewing(complaint);
  }

  return (
    <>
      <div role="group" aria-label="Queue" className="flex gap-2">
        {(
          [
            ["waiting", `Waiting (${waiting.length})`],
            ["mine", `Claimed by me (${mine.length})`],
          ] as const
        ).map(([value, label]) => (
          <button
            key={value}
            type="button"
            aria-pressed={tab === value}
            onClick={() => setTab(value)}
            className={`${secondaryButton} py-1.5 text-sm aria-pressed:border-brand aria-pressed:bg-brand aria-pressed:text-canvas`}
          >
            {label}
          </button>
        ))}
      </div>
      <FormAlert message={error} />
      {rows.length === 0 ? (
        <p className="rounded-md bg-subtle px-4 py-3">
          {tab === "waiting" ? "Nothing is waiting for review." : "You have no claimed complaints."}
        </p>
      ) : (
        <table className="w-full text-left">
          <thead className="border-b border-line text-sm text-muted">
            <tr>
              <th scope="col" className="py-2 font-medium">ID</th>
              <th scope="col" className="py-2 font-medium">Title</th>
              <th scope="col" className="py-2 font-medium">Category</th>
              <th scope="col" className="py-2 font-medium">Visibility</th>
              <th scope="col" className="py-2 font-medium">Filed</th>
              <th scope="col" className="py-2 font-medium">Review</th>
              <th scope="col" className="py-2 font-medium"><span className="sr-only">Actions</span></th>
            </tr>
          </thead>
          <tbody>
            {rows.map((complaint) => {
              const isMine = complaint.claimed_by_id === userId;
              return (
                <tr key={complaint.complaint_id} className="border-b border-line align-top">
                  <td className="py-2.5 font-mono text-sm whitespace-nowrap text-muted">{complaint.public_ref}</td>
                  <td className="max-w-80 py-2.5 break-words">
                    <Link href={`/complaints/${complaint.complaint_id}`} className={textLink}>
                      {complaint.title}
                    </Link>
                    {complaint.is_trending ? <> <Badge>Trending · {complaint.upvote_count}</Badge></> : null}
                  </td>
                  <td className="py-2.5">
                    {complaint.category_name} {complaint.is_sensitive ? <Badge>Sensitive</Badge> : null}
                  </td>
                  <td className="py-2.5">
                    {complaint.visibility === "PRIVATE" ? "Private" : "Public"}
                    {complaint.is_anonymous ? " · Anonymous" : ""}
                  </td>
                  <td className="py-2.5 text-sm whitespace-nowrap">{formatDateTime(complaint.created_at)}</td>
                  <td className="py-2.5 text-sm">
                    {complaint.status === "SUBMITTED"
                      ? "Waiting"
                      : isMine
                        ? `Yours until ${formatDateTime(complaint.claim_expires_at!)}`
                        : `${complaint.claimed_by_name} is reviewing`}
                    <br />
                    <SlaBadge usedPct={complaint.sla_used_pct} dueAt={complaint.review_due_at} />
                  </td>
                  <td className="py-2.5 text-right whitespace-nowrap">
                    {complaint.status === "SUBMITTED" ? (
                      <button type="button" className={`${primaryButton} py-1.5 text-sm`} onClick={() => claim(complaint)}>
                        Claim <span className="sr-only">{complaint.public_ref}</span>
                      </button>
                    ) : isMine ? (
                      <span className="inline-flex gap-2">
                        <button type="button" className={`${primaryButton} py-1.5 text-sm`} onClick={() => setReviewing(complaint)}>
                          Review <span className="sr-only">{complaint.public_ref}</span>
                        </button>
                        <button
                          type="button"
                          className={`${secondaryButton} py-1.5 text-sm`}
                          onClick={() => act(`/review/${complaint.complaint_id}/release`)}
                        >
                          Release <span className="sr-only">{complaint.public_ref}</span>
                        </button>
                      </span>
                    ) : null}
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      )}
      <Dialog
        open={reviewing !== null}
        title={reviewing ? `Review ${reviewing.public_ref}` : "Review"}
        onClose={() => setReviewing(null)}
      >
        {reviewing ? (
          <ReviewForm
            key={reviewing.complaint_id}
            complaint={reviewing}
            departments={departments}
            categories={categories}
            onDone={() => setReviewing(null)}
          />
        ) : null}
      </Dialog>
    </>
  );
}

function ReviewForm({
  complaint,
  departments,
  categories,
  onDone,
}: {
  complaint: Overview;
  departments: ReviewDepartment[];
  categories: Category[];
  onDone: () => void;
}) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);
  const [decision, setDecision] = useState<"APPROVED" | "DISCARDED">("APPROVED");
  const [reason, setReason] = useState<DiscardReason | "">("");
  const names = new Map(categories.map((c) => [c.category_id, c.name]));

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const note = String(form.get("note") ?? "").trim() || null;
    if (decision === "DISCARDED") {
      if (!reason) return setErrors({ reason_code: "Choose a reason for discarding" });
      if (reason === "OTHER" && !note) return setErrors({ note: "Please explain the reason" });
      send(`/review/${complaint.complaint_id}/decision`, { decision, reason_code: reason, note });
      return;
    }
    const department = String(form.get("department_id") ?? "");
    send(`/review/${complaint.complaint_id}/decision`, {
      decision,
      category_id: Number(form.get("category_id")),
      department_id: department ? Number(department) : null,
      priority: form.get("priority") as Priority,
      note,
    });
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <div className="flex flex-col gap-1 rounded-md bg-subtle px-4 py-3">
        <p className="font-semibold break-words text-ink">{complaint.title}</p>
        <p className="line-clamp-4 text-sm whitespace-pre-line break-words">{complaint.description}</p>
        <p className="text-sm text-muted">
          {complaint.complainant_name ?? "Anonymous"}
          {complaint.location ? ` · ${complaint.location}` : ""}
        </p>
      </div>
      {complaint.intake_suggestion && (
        <div className="rounded-md bg-subtle px-4 py-3 text-sm">
          <p className="font-semibold">Intake suggestion</p>
          <p>
            {names.get(complaint.intake_suggestion.category_id ?? 0) ?? "Category needs review"}
            {complaint.intake_suggestion.department_name && ` · ${complaint.intake_suggestion.department_name}`}
            { ` · ${complaint.intake_suggestion.priority} priority`}
          </p>
          {complaint.intake_suggestion.emergency && <p>Possible emergency</p>}
          {complaint.intake_suggestion.sensitive && <p>Potentially sensitive</p>}
        </div>
      )}
      {complaint.routing_reason && (
        <p className="rounded-md bg-subtle px-4 py-3 text-sm">
          <strong>Returned by Management.</strong> {complaint.routing_reason}
        </p>
      )}
      <FormAlert message={errors.form} />
      <fieldset className="flex gap-4">
        <legend className="sr-only">Decision</legend>
        {(
          [
            ["APPROVED", "Approve and route"],
            ["DISCARDED", "Discard"],
          ] as const
        ).map(([value, label]) => (
          <label key={value} className="flex items-center gap-2">
            <input
              type="radio"
              name="decision"
              value={value}
              checked={decision === value}
              onChange={() => setDecision(value)}
              className="size-4 accent-ink"
            />
            {label}
          </label>
        ))}
      </fieldset>

      {decision === "APPROVED" ? (
        <>
          <Field name="category_id" label="Category" error={errors.category_id}>
            <select {...fieldAria("category_id", errors.category_id)} defaultValue={complaint.category_id} className={inputClass}>
              {categories.map((category) => (
                <option key={category.category_id} value={category.category_id}>
                  {category.parent_id ? `${names.get(category.parent_id)} › ` : ""}
                  {category.name}
                </option>
              ))}
            </select>
          </Field>
          <Field
            name="department_id"
            label="Department"
            error={errors.department_id}
            hint="Left as the category's default unless you choose one."
          >
            <select {...fieldAria("department_id", errors.department_id, true)} defaultValue="" className={inputClass}>
              <option value="">Category default</option>
              {departments.map((department) => (
                <option key={department.department_id} value={department.department_id} disabled={!department.has_manager}>
                  {department.name}
                  {department.has_manager ? "" : " (no Management user yet)"}
                </option>
              ))}
            </select>
          </Field>
          <Field name="priority" label="Priority" error={errors.priority}>
            <select {...fieldAria("priority", errors.priority)} defaultValue={complaint.priority} className={inputClass}>
              {Object.entries(PRIORITY_LABELS).map(([value, label]) => (
                <option key={value} value={value}>
                  {label}
                </option>
              ))}
            </select>
          </Field>
        </>
      ) : (
        <Field name="reason_code" label="Reason" required error={errors.reason_code}>
          <select
            {...fieldAria("reason_code", errors.reason_code)}
            value={reason}
            onChange={(event) => setReason(event.target.value as DiscardReason)}
            className={inputClass}
          >
            <option value="" disabled>
              Choose a reason…
            </option>
            {Object.entries(DISCARD_REASONS).map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
        </Field>
      )}
      <Field
        name="note"
        label="Note"
        required={decision === "DISCARDED" && reason === "OTHER"}
        error={errors.note}
        hint={decision === "DISCARDED" ? "The complainant sees the reason and this note." : "Kept with the decision."}
      >
        <textarea {...fieldAria("note", errors.note, true)} rows={3} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : decision === "APPROVED" ? "Approve" : "Discard"}
        </button>
      </div>
    </form>
  );
}
