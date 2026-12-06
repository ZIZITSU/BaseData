"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import type { FeedCard } from "@/lib/types";
import { inputClass, primaryButton, secondaryButton, textLink } from "@/lib/ui";

/** FR-PUB-04: "me too", once, not on your own complaint. */
export function UpvoteButton({ complaint }: { complaint: FeedCard }) {
  const router = useRouter();
  const [voted, setVoted] = useState(complaint.has_upvoted);
  const [count, setCount] = useState(complaint.upvote_count);
  const [error, setError] = useState<string | null>(null);
  const disabled = voted || complaint.is_mine;

  async function upvote() {
    setVoted(true);
    setCount(count + 1);
    const result = await apiSend(`/public/complaints/${complaint.complaint_id}/upvote`);
    if (!result.ok) {
      setVoted(false);
      setCount(count);
      setError(result.error.detail);
    } else router.refresh();
  }

  return (
    <span className="inline-flex items-center gap-2">
      <button
        type="button"
        onClick={upvote}
        disabled={disabled}
        aria-pressed={voted}
        title={complaint.is_mine ? "You cannot upvote your own complaint" : undefined}
        className="inline-flex items-center gap-1.5 rounded-full border border-line px-3 py-1 font-medium text-ink hover:bg-subtle focus-visible:outline-2 focus-visible:outline-ink disabled:cursor-default disabled:hover:bg-transparent aria-pressed:border-ink"
      >
        <span aria-hidden="true">▲</span> Me too <span className="tabular-nums">{count}</span>
      </button>
      {error ? (
        <span role="alert" className="text-danger">
          {error}
        </span>
      ) : null}
    </span>
  );
}

/** FR-PUB-05: a public comment, 1–1,000 characters. */
export function PublicCommentForm({ complaintId }: { complaintId: number }) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const body = String(new FormData(form).get("body") ?? "").trim();
    if (!body || body.length > 1000) return setError("Write your comment in 1–1,000 characters");
    setPending(true);
    const result = await apiSend(`/public/complaints/${complaintId}/comments`, { body });
    setPending(false);
    if (!result.ok) return setError(result.error.detail);
    setError(null);
    form.reset();
    router.refresh();
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-3">
      <Field name="body" label="Add a comment" error={error ?? undefined}>
        <textarea {...fieldAria("body", error ?? undefined)} rows={3} maxLength={1000} className={inputClass} />
      </Field>
      <button type="submit" className={`${primaryButton} self-end`} disabled={pending}>
        {pending ? "Posting…" : "Post comment"}
      </button>
    </form>
  );
}

/** FR-PUB-05: report the complaint or a comment as abusive, with a reason. */
export function ReportButton({ complaintId, commentId }: { complaintId: number; commentId?: number }) {
  const [open, setOpen] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const what = commentId ? "comment" : "complaint";

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const reason = String(new FormData(event.currentTarget).get("reason") ?? "").trim();
    if (!reason) return setError("Please say what is wrong");
    setPending(true);
    const result = await apiSend(`/public/complaints/${complaintId}/reports`, {
      comment_id: commentId ?? null,
      reason,
    });
    setPending(false);
    if (!result.ok) return setError(result.error.detail);
    setDone(true);
    setOpen(false);
  }

  if (done) return <span className="text-sm text-muted">Reported. Thank you.</span>;
  return (
    <>
      <button type="button" className={`${textLink} text-sm font-normal text-muted`} onClick={() => setOpen(true)}>
        Report {what}
      </button>
      <Dialog open={open} title={`Report this ${what}`} onClose={() => setOpen(false)}>
        <form onSubmit={submit} noValidate className="flex flex-col gap-4">
          <FormAlert message={error && error !== "Please say what is wrong" ? error : null} />
          <Field name="reason" label="What is wrong?" required error={error === "Please say what is wrong" ? error : undefined}>
            <textarea {...fieldAria("reason")} rows={3} maxLength={500} className={inputClass} />
          </Field>
          <div className="flex justify-end gap-3">
            <button type="button" className={secondaryButton} onClick={() => setOpen(false)}>
              Cancel
            </button>
            <button type="submit" className={primaryButton} disabled={pending}>
              {pending ? "Sending…" : "Report"}
            </button>
          </div>
        </form>
      </Dialog>
    </>
  );
}
