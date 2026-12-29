"use client";

import { useRouter } from "next/navigation";
import { useId, useState, useTransition, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import type { FeedCard } from "@/lib/types";
import { actionButton, inputClass, primaryButton, secondaryButton } from "@/lib/ui";

/** Public upvotes and a downvote count restricted by the feed API. */
export function FeedVoteButtons({ complaint }: { complaint: FeedCard }) {
  const router = useRouter();
  const [pending, startTransition] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const downvoteHintId = useId();
  const downvotes = complaint.downvote_count;
  const current = complaint.has_upvoted ? 1 : complaint.has_downvoted ? -1 : 0;

  function vote(direction: -1 | 1) {
    setError(null);
    startTransition(async () => {
      const result = await apiSend(
        `/public/complaints/${complaint.complaint_id}/vote`,
        { direction: current === direction ? 0 : direction },
        "PUT",
      );
      if (!result.ok) {
        setError(result.error.detail);
        return;
      }
      router.refresh();
    });
  }

  function arrow(direction: -1 | 1, label: string) {
    return (
      <button
        type="button"
        onClick={() => vote(direction)}
        disabled={pending || complaint.is_mine}
        aria-label={label}
        aria-describedby={direction === -1 && downvotes != null ? downvoteHintId : undefined}
        aria-pressed={current === direction}
        title={direction === 1 ? (complaint.is_mine ? "You cannot vote on your own complaint" : label) : undefined}
        className="group flex size-8 items-center justify-center rounded-md text-muted hover:bg-upvote/10 hover:text-upvote focus-visible:outline-2 focus-visible:outline-brand disabled:cursor-default aria-pressed:text-upvote"
      >
        <svg
          aria-hidden="true"
          viewBox="0 0 24 24"
          className={`size-5 fill-none stroke-current stroke-2 group-aria-pressed:fill-current ${direction === -1 ? "rotate-180" : ""}`}
        >
          <path d="M12 4l8 9h-5v7H9v-7H4z" strokeLinejoin="round" />
        </svg>
      </button>
    );
  }

  return (
    <div className="relative z-[1] flex flex-col items-center gap-0.5">
      {arrow(1, "Upvote")}
      <span className="text-xs font-semibold tabular-nums text-ink">
        {complaint.upvote_count}
        <span className="sr-only"> upvotes</span>
      </span>
      <div
        className="group/downvote relative rounded-md focus-visible:outline-2 focus-visible:outline-brand"
        tabIndex={complaint.is_mine ? 0 : undefined}
        aria-label={complaint.is_mine ? "Downvote total" : undefined}
        aria-describedby={complaint.is_mine ? downvoteHintId : undefined}
      >
        {arrow(-1, "Downvote")}
        <span
          id={downvoteHintId}
          role="tooltip"
          className="pointer-events-none invisible absolute left-full top-1/2 z-10 ml-1 -translate-y-1/2 whitespace-nowrap rounded bg-ink px-2 py-1 text-xs text-canvas group-hover/downvote:visible group-focus-within/downvote:visible"
        >
          {downvotes == null ? "Downvote" : `${downvotes} ${downvotes === 1 ? "downvote" : "downvotes"}`}
        </span>
      </div>
      {error && (
        <span role="alert" className="max-w-16 text-center text-[0.65rem] leading-tight text-danger">
          {error}
        </span>
      )}
    </div>
  );
}

/** FR-PUB-05: a public comment, 1–1,000 characters, or a reply to one. */
export function PublicCommentForm({
  complaintId,
  parentId,
  onDone,
}: {
  complaintId: number;
  parentId?: number;
  onDone?: () => void;
}) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const name = parentId ? `reply-${parentId}` : "body";

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = event.currentTarget;
    const body = String(new FormData(form).get(name) ?? "").trim();
    if (!body || body.length > 1000) return setError("Write your comment in 1–1,000 characters");
    setPending(true);
    const result = await apiSend(`/public/complaints/${complaintId}/comments`, {
      body,
      parent_comment_id: parentId ?? null,
    });
    setPending(false);
    if (!result.ok) return setError(result.error.detail);
    setError(null);
    form.reset();
    onDone?.();
    router.refresh();
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-2">
      <Field name={name} label={parentId ? "Your reply" : "Add a comment"} error={error ?? undefined}>
        <textarea
          {...fieldAria(name, error ?? undefined)}
          rows={parentId ? 2 : 4}
          maxLength={1000}
          placeholder="What are your thoughts?"
          className={inputClass}
        />
      </Field>
      <div className="flex justify-end gap-2">
        {onDone ? (
          <button type="button" className={`${secondaryButton} px-3 py-1`} onClick={onDone}>
            Cancel
          </button>
        ) : null}
        <button type="submit" className={`${primaryButton} px-3 py-1`} disabled={pending}>
          {pending ? "Posting…" : parentId ? "Reply" : "Comment"}
        </button>
      </div>
    </form>
  );
}

/** "Reply" under a comment: opens the reply form in place. */
export function ReplyButton({ complaintId, commentId }: { complaintId: number; commentId: number }) {
  const [open, setOpen] = useState(false);
  if (open) {
    return (
      <div className="mt-1 w-full motion-safe:animate-rise">
        <PublicCommentForm complaintId={complaintId} parentId={commentId} onDone={() => setOpen(false)} />
      </div>
    );
  }
  return (
    <button type="button" className={actionButton} onClick={() => setOpen(true)}>
      <svg aria-hidden="true" viewBox="0 0 24 24" className="size-4 fill-none stroke-current stroke-2">
        <path d="M21 12a8 8 0 0 1-11.8 7L3 21l2-6.2A8 8 0 1 1 21 12z" strokeLinejoin="round" />
      </svg>
      Reply
    </button>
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

  if (done) return <span className="px-2 py-1 text-xs text-muted">Reported. Thank you.</span>;
  return (
    <>
      <button type="button" className={actionButton} onClick={() => setOpen(true)}>
        <svg aria-hidden="true" viewBox="0 0 24 24" className="size-4 fill-none stroke-current stroke-2">
          <path d="M5 21V4h11l-1.5 4L16 12H5" strokeLinejoin="round" />
        </svg>
        Report<span className="sr-only"> this {what}</span>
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
