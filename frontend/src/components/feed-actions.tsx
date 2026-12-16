"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import type { FeedCard } from "@/lib/types";
import { actionButton, inputClass, primaryButton, secondaryButton } from "@/lib/ui";

/** FR-PUB-04: "me too", once, not on your own complaint. There is no
 * downvote: an upvote says "this affects me too". */
export function UpvoteButton({ complaint }: { complaint: FeedCard }) {
  const router = useRouter();
  const [voted, setVoted] = useState(complaint.has_upvoted);
  const [count, setCount] = useState(complaint.upvote_count);
  const [error, setError] = useState<string | null>(null);
  const [popped, setPopped] = useState(false);
  const disabled = voted || complaint.is_mine;

  async function upvote() {
    setVoted(true);
    setPopped(true);
    setCount(count + 1);
    const result = await apiSend(`/public/complaints/${complaint.complaint_id}/upvote`);
    if (!result.ok) {
      setVoted(false);
      setCount(count);
      setError(result.error.detail);
    } else router.refresh();
  }

  return (
    <div className="relative z-[1] flex flex-col items-center gap-0.5">
      <button
        type="button"
        onClick={upvote}
        disabled={disabled}
        aria-pressed={voted}
        title={complaint.is_mine ? "You cannot upvote your own complaint" : voted ? "You upvoted this" : "Me too"}
        className="group flex size-8 items-center justify-center rounded-md text-muted transition-colors duration-150 hover:bg-upvote/10 hover:text-upvote focus-visible:outline-2 focus-visible:outline-brand disabled:cursor-default disabled:hover:bg-transparent aria-pressed:text-upvote"
      >
        {/* The arrow pops once when it is pressed, not when the page loads. */}
        <svg
          aria-hidden="true"
          viewBox="0 0 24 24"
          className={`size-5 fill-none stroke-current stroke-2 group-aria-pressed:fill-current ${popped ? "motion-safe:animate-pop" : ""}`}
        >
          <path d="M12 4l8 9h-5v7H9v-7H4z" strokeLinejoin="round" />
        </svg>
        <span className="sr-only">Me too</span>
      </button>
      <span className={`text-xs font-semibold tabular-nums transition-colors ${voted ? "text-upvote-fg" : "text-ink"}`}>
        {count}
        <span className="sr-only"> {count === 1 ? "upvote" : "upvotes"}</span>
      </span>
      {error ? (
        <span role="alert" className="max-w-10 text-center text-[0.65rem] leading-tight text-danger sm:max-w-12">
          {error}
        </span>
      ) : null}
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
