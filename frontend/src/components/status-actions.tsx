"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { PRIORITY_LABELS, STATUS_NAMES, type Priority } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";

// The lifecycle actions after review (S3-01). The database decides what is
// allowed (can_transition, resolve_complaint, reopen_complaint, ...); these
// only offer the moves that make sense for the current status.

type Target = { complaint_id: number; public_ref: string; title: string; status: string };

type Move = {
  to: string;
  path: (id: number) => string;
  body: (note: string) => unknown;
  noteLabel: string;
  noteMessage: string;
};

// FR-SLA-03: the valid next statuses Management can choose in the Update
// Status dialog, per current status (SRS 4.2). Assigning has its own dialog.
const MANAGEMENT_MOVES: Record<string, Move[]> = {
  APPROVED: [
    {
      to: "RESOLVED",
      path: (id) => `/complaints/${id}/resolve`,
      body: (note) => ({ accept: true, note }),
      noteLabel: "Resolution summary",
      noteMessage: "Please write a resolution summary",
    },
  ],
  ASSIGNED: [
    {
      to: "APPROVED",
      path: (id) => `/manage/complaints/${id}/unassign`,
      body: (note) => ({ note }),
      noteLabel: "Why unassign?",
      noteMessage: "Please say why, in at most 500 characters",
    },
  ],
  AWAITING_VERIFICATION: [
    {
      to: "RESOLVED",
      path: (id) => `/complaints/${id}/resolve`,
      body: (note) => ({ accept: true, note }),
      noteLabel: "Resolution summary",
      noteMessage: "Please write a resolution summary",
    },
    {
      to: "IN_PROGRESS",
      path: (id) => `/complaints/${id}/resolve`,
      body: (note) => ({ accept: false, note }),
      noteLabel: "Why is the fix not accepted?",
      noteMessage: "Please say why the fix is not accepted",
    },
  ],
  RESOLVED: [
    {
      to: "APPROVED",
      path: (id) => `/complaints/${id}/reopen`,
      body: (note) => ({ reason: note }),
      noteLabel: "Why reopen?",
      noteMessage: "Please say why you are reopening",
    },
  ],
};

const MOVE_LABELS: Record<string, string> = {
  RESOLVED: "Resolved",
  APPROVED: "Approved (waiting for a worker)",
  IN_PROGRESS: "In progress (fix not accepted)",
};

export function canUpdateStatus(status: string): boolean {
  return status in MANAGEMENT_MOVES;
}

/** Management's Update Status dialog (FR-SLA-03). */
export function UpdateStatusButton({ complaint, className }: { complaint: Target; className?: string }) {
  const [open, setOpen] = useState(false);
  if (!canUpdateStatus(complaint.status)) return null;
  return (
    <>
      <button type="button" className={className ?? `${secondaryButton} py-1.5 text-sm`} onClick={() => setOpen(true)}>
        Update status <span className="sr-only">{complaint.public_ref}</span>
      </button>
      <Dialog open={open} title={`Update status of ${complaint.public_ref}`} onClose={() => setOpen(false)}>
        {open ? <UpdateStatusForm complaint={complaint} onDone={() => setOpen(false)} /> : null}
      </Dialog>
    </>
  );
}

function UpdateStatusForm({ complaint, onDone }: { complaint: Target; onDone: () => void }) {
  const moves = MANAGEMENT_MOVES[complaint.status] ?? [];
  const [to, setTo] = useState(moves.length === 1 ? moves[0].to : "");
  const { errors, setErrors, pending, send } = useApiForm(onDone);
  const move = moves.find((m) => m.to === to);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const note = String(new FormData(event.currentTarget).get("note") ?? "").trim();
    if (!move) return setErrors({ to: "Please select a valid status to update" });
    if (!note) return setErrors({ note: move.noteMessage });
    if (note.length > 500) return setErrors({ note: "Note exceeds maximum length of 500 characters" });
    send(move.path(complaint.complaint_id), move.body(note));
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p className="font-semibold break-words text-ink">{complaint.title}</p>
      <p className="text-sm text-muted">Current status: {STATUS_NAMES[complaint.status] ?? complaint.status}</p>
      <FormAlert message={errors.form} />
      <Field name="to" label="New status" required error={errors.to}>
        <select {...fieldAria("to", errors.to)} value={to} onChange={(e) => setTo(e.target.value)} className={inputClass}>
          {moves.length > 1 ? <option value="">Choose…</option> : null}
          {moves.map((m) => (
            <option key={m.to} value={m.to}>
              {MOVE_LABELS[m.to]}
            </option>
          ))}
        </select>
      </Field>
      <Field name="note" label={move?.noteLabel ?? "Note"} required error={errors.note} hint="At most 500 characters.">
        <textarea {...fieldAria("note", errors.note, true)} rows={3} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : "Update status"}
        </button>
      </div>
    </form>
  );
}

const PRIORITIES: Priority[] = ["LOW", "MEDIUM", "HIGH", "URGENT"];

/** BR-12: reviewers and Management raise the priority; only Management lowers it, with a note. */
export function PriorityButton({
  complaint,
  current,
  canLower,
  className,
}: {
  complaint: Target;
  current: Priority;
  canLower: boolean;
  className?: string;
}) {
  const [open, setOpen] = useState(false);
  if (["CLOSED", "DISCARDED", "WITHDRAWN"].includes(complaint.status)) return null;
  if (!canLower && current === "URGENT") return null;
  return (
    <>
      <button type="button" className={className ?? `${secondaryButton} py-1.5 text-sm`} onClick={() => setOpen(true)}>
        Priority <span className="sr-only">of {complaint.public_ref}</span>
      </button>
      <Dialog open={open} title={`Priority of ${complaint.public_ref}`} onClose={() => setOpen(false)}>
        {open ? (
          <PriorityForm complaint={complaint} current={current} canLower={canLower} onDone={() => setOpen(false)} />
        ) : null}
      </Dialog>
    </>
  );
}

function PriorityForm({
  complaint,
  current,
  canLower,
  onDone,
}: {
  complaint: Target;
  current: Priority;
  canLower: boolean;
  onDone: () => void;
}) {
  const choices = PRIORITIES.filter((p) => p !== current && (canLower || PRIORITIES.indexOf(p) > PRIORITIES.indexOf(current)));
  const [priority, setPriority] = useState<Priority>(choices[0]);
  const lowering = PRIORITIES.indexOf(priority) < PRIORITIES.indexOf(current);
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const note = String(new FormData(event.currentTarget).get("note") ?? "").trim();
    if (lowering && !note) return setErrors({ note: "Please say why the priority is lowered" });
    send(`/complaints/${complaint.complaint_id}/priority`, { priority, note: note || null });
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p className="text-sm text-muted">Now: {PRIORITY_LABELS[current]}</p>
      <FormAlert message={errors.form} />
      <Field name="priority" label="New priority" required error={errors.priority}>
        <select
          {...fieldAria("priority", errors.priority)}
          value={priority}
          onChange={(e) => setPriority(e.target.value as Priority)}
          className={inputClass}
        >
          {choices.map((p) => (
            <option key={p} value={p}>
              {PRIORITY_LABELS[p]}
            </option>
          ))}
        </select>
      </Field>
      <Field name="note" label={lowering ? "Why lower it?" : "Note"} required={lowering} error={errors.note}>
        <textarea {...fieldAria("note", errors.note)} rows={2} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : "Change priority"}
        </button>
      </div>
    </form>
  );
}

/** The complainant's choice on a RESOLVED complaint (FR-RES-02/03): confirm (CLOSED) or reopen. */
export function ResolutionActions({ complaint }: { complaint: Target }) {
  const router = useRouter();
  const [confirming, setConfirming] = useState(false);
  const [reopening, setReopening] = useState(false);

  async function confirm() {
    const result = await apiSend(`/complaints/${complaint.complaint_id}/confirm`);
    if (!result.ok) return result.error.detail;
    setConfirming(false);
    router.refresh();
    return null;
  }

  return (
    <div className="flex flex-wrap gap-3">
      <button type="button" className={`${primaryButton} py-2 text-sm`} onClick={() => setConfirming(true)}>
        Yes, it is solved
      </button>
      <button type="button" className={`${secondaryButton} py-2 text-sm`} onClick={() => setReopening(true)}>
        No, reopen it
      </button>
      <ConfirmDialog
        open={confirming}
        title={`Close ${complaint.public_ref}?`}
        message="The complaint will be closed as resolved and can no longer be changed. If the problem comes back later, file a new complaint."
        confirmLabel="Close complaint"
        onConfirm={confirm}
        onClose={() => setConfirming(false)}
      />
      <Dialog open={reopening} title={`Reopen ${complaint.public_ref}`} onClose={() => setReopening(false)}>
        {reopening ? (
          <ReasonForm
            path={`/complaints/${complaint.complaint_id}/reopen`}
            intro="You can reopen within 7 days of the resolution, at most twice. The department will look at it again."
            label="What is still wrong?"
            required
            submitLabel="Reopen complaint"
            onDone={() => setReopening(false)}
          />
        ) : null}
      </Dialog>
    </div>
  );
}

/** BR-04: once, within 7 days of a discard, the complainant asks for another reviewer to look at it. */
export function ReReviewButton({ complaint }: { complaint: Target }) {
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className={`${secondaryButton} self-start py-2 text-sm`} onClick={() => setOpen(true)}>
        Ask for a re-review
      </button>
      <Dialog open={open} title={`Re-review ${complaint.public_ref}`} onClose={() => setOpen(false)}>
        {open ? (
          <ReasonForm
            path={`/complaints/${complaint.complaint_id}/re-review`}
            intro="A different reviewer will look at the complaint again. You can ask once, within 7 days of the discard."
            label="Anything the reviewer should know?"
            required={false}
            submitLabel="Ask for a re-review"
            onDone={() => setOpen(false)}
          />
        ) : null}
      </Dialog>
    </>
  );
}

export function ReturnRoutingButton({ complaint }: { complaint: Target }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  return (
    <>
      <button type="button" className={`${secondaryButton} py-2 text-sm`} onClick={() => setOpen(true)}>
        Return for routing
      </button>
      <Dialog open={open} title="Return to Complaint Authority" onClose={() => setOpen(false)}>
        {open && (
          <ReasonForm
            path={`/complaints/${complaint.complaint_id}/return-routing`}
            intro="The Authority will review the complaint and choose the correct department."
            label="Why should this complaint be rerouted?"
            required
            submitLabel="Return complaint"
            onCancel={() => setOpen(false)}
            onDone={() => {
              setOpen(false);
              router.replace("/manage");
            }}
          />
        )}
      </Dialog>
    </>
  );
}

function ReasonForm({
  path,
  intro,
  label,
  required,
  submitLabel,
  onDone,
  onCancel = onDone,
}: {
  path: string;
  intro: string;
  label: string;
  required: boolean;
  submitLabel: string;
  onDone: () => void;
  onCancel?: () => void;
}) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const reason = String(new FormData(event.currentTarget).get("note") ?? "").trim();
    if (required && !reason) return setErrors({ note: "Please give the reason" });
    send(path, { reason: reason || null });
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <p>{intro}</p>
      <FormAlert message={errors.form} />
      <Field name="note" label={label} required={required} error={errors.note}>
        <textarea {...fieldAria("note", errors.note)} rows={3} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onCancel}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : submitLabel}
        </button>
      </div>
    </form>
  );
}
