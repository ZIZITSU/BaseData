"use client";

import { useRouter } from "next/navigation";
import { useRef, useState, type FormEvent } from "react";

import { AttachmentList } from "@/components/attachment-list";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { Badge } from "@/components/status-pill";
import { apiSend } from "@/lib/client-api";
import { formatDateTime } from "@/lib/format";
import { ROLE_LABELS, type Message } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { inputClass, primaryButton, secondaryButton } from "@/lib/ui";
import { FILE_ACCEPT } from "@/lib/validation";

type Tab = "PRIVATE" | "INTERNAL";

// FR-COM-01/02/04: the private thread between the complainant and the staff
// on the complaint (amendments appear in it too), and internal notes for
// staff only. The database decides who may write and what each person sees.
export function Thread({
  complaintId,
  messages,
  isStaff,
  isOpen,
}: {
  complaintId: number;
  messages: Message[];
  isStaff: boolean;
  /** False once withdrawn or closed: no new messages. */
  isOpen: boolean;
}) {
  const [tab, setTab] = useState<Tab>("PRIVATE");
  const shown = messages.filter((m) => (tab === "INTERNAL" ? m.thread === "INTERNAL" : m.thread !== "INTERNAL"));

  return (
    <section className="flex flex-col gap-3" aria-labelledby="thread-title">
      <h2 id="thread-title" className="font-semibold text-ink">
        Messages
      </h2>
      {isStaff ? (
        <div role="group" aria-label="Thread" className="flex gap-2">
          {(
            [
              ["PRIVATE", "With the complainant"],
              ["INTERNAL", "Internal notes"],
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
      ) : null}
      {tab === "INTERNAL" ? <p className="text-sm text-muted">Only staff working on this complaint see internal notes.</p> : null}
      {shown.length === 0 ? (
        <p className="rounded-md bg-subtle px-4 py-3 text-muted">No messages yet.</p>
      ) : (
        <ol className="flex flex-col gap-3">
          {shown.map((message) => (
            <MessageItem key={message.comment_id} complaintId={complaintId} message={message} />
          ))}
        </ol>
      )}
      {isOpen ? <Composer key={tab} complaintId={complaintId} thread={tab} /> : null}
    </section>
  );
}

function MessageItem({ complaintId, message }: { complaintId: number; message: Message }) {
  const [editing, setEditing] = useState(false);
  return (
    <li
      className={`flex flex-col gap-2 rounded-md border px-4 py-3 ${message.is_mine ? "border-ink/30 bg-subtle" : "border-line"}`}
    >
      <div className="flex flex-wrap items-center gap-2 text-sm">
        <span className="font-semibold text-ink">{message.is_mine ? "You" : message.author_name}</span>
        {message.author_role && message.author_role !== "COMPLAINANT" ? (
          <span className="text-muted">{ROLE_LABELS[message.author_role]}</span>
        ) : null}
        {message.thread === "AMENDMENT" ? <Badge>Added to the complaint</Badge> : null}
        <span className="flex-1" />
        <span className="text-muted">
          {formatDateTime(message.created_at)}
          {message.edited_at ? " · edited" : ""}
        </span>
      </div>
      {editing ? (
        <EditForm complaintId={complaintId} message={message} onDone={() => setEditing(false)} />
      ) : (
        <p className="whitespace-pre-line break-words">{message.body}</p>
      )}
      {message.attachments.length > 0 ? (
        <AttachmentList complaintId={complaintId} attachments={message.attachments} />
      ) : null}
      {message.can_edit && !editing ? (
        <button type="button" className={`${secondaryButton} self-start py-1 text-sm`} onClick={() => setEditing(true)}>
          Edit
        </button>
      ) : null}
    </li>
  );
}

function EditForm({ complaintId, message, onDone }: { complaintId: number; message: Message; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const body = String(new FormData(event.currentTarget).get("body") ?? "").trim();
    if (!body) return setErrors({ body: "Write 1–2,000 characters" });
    send(`/complaints/${complaintId}/messages/${message.comment_id}`, { body }, "PUT");
  }

  const name = `edit-${message.comment_id}`;
  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-2">
      <FormAlert message={errors.form} />
      <label htmlFor={name} className="sr-only">
        Message
      </label>
      <textarea
        id={name}
        name="body"
        rows={3}
        maxLength={2000}
        defaultValue={message.body}
        aria-invalid={errors.body ? true : undefined}
        aria-describedby={errors.body ? `${name}-error` : undefined}
        className={inputClass}
      />
      {errors.body ? (
        <p id={`${name}-error`} className="text-sm text-danger">
          {errors.body}
        </p>
      ) : null}
      <div className="flex gap-2">
        <button type="submit" className={`${primaryButton} py-1.5 text-sm`} disabled={pending}>
          {pending ? "Saving…" : "Save"}
        </button>
        <button type="button" className={`${secondaryButton} py-1.5 text-sm`} onClick={onDone}>
          Cancel
        </button>
      </div>
    </form>
  );
}

/** Write a message (or, with `amendment`, add to the complaint) with files. */
export function Composer({
  complaintId,
  thread,
  amendment = false,
}: {
  complaintId: number;
  thread?: Tab;
  amendment?: boolean;
}) {
  const router = useRouter();
  const formRef = useRef<HTMLFormElement>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [pending, setPending] = useState(false);
  const maxFiles = amendment ? 5 : 3;
  const prefix = amendment ? "amendment" : `message-${thread}`;

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const body = String(form.get("body") ?? "").trim();
    const files = form.getAll("files").filter((f) => f instanceof File && f.size > 0);
    const found: Record<string, string> = {};
    if (!body) found.body = "Write 1–2,000 characters";
    if (files.length > maxFiles) found.files = `Add at most ${maxFiles} files`;
    setErrors(found);
    if (Object.keys(found).length > 0) return;
    if (thread) form.set("thread", thread);

    setPending(true);
    const result = await apiSend(`/complaints/${complaintId}/${amendment ? "amendments" : "messages"}`, form);
    setPending(false);
    if (!result.ok) {
      setErrors({ [result.error.field ?? "form"]: result.error.detail });
      return;
    }
    formRef.current?.reset();
    router.refresh();
  }

  return (
    <form ref={formRef} onSubmit={submit} noValidate className="flex flex-col gap-3 rounded-md border border-line p-4">
      <FormAlert message={errors.form} />
      <Field
        name={`${prefix}-body`}
        label={amendment ? "Add to your complaint" : thread === "INTERNAL" ? "Internal note" : "Message"}
        error={errors.body}
        hint={amendment ? "Review has started, so the complaint itself can no longer be edited." : undefined}
      >
        <textarea
          {...fieldAria(`${prefix}-body`, errors.body, amendment)}
          name="body"
          rows={3}
          maxLength={2000}
          className={inputClass}
        />
      </Field>
      <Field name={`${prefix}-files`} label={`Files (up to ${maxFiles}${amendment ? " in all" : ""})`} error={errors.files}>
        <input
          {...fieldAria(`${prefix}-files`, errors.files)}
          name="files"
          type="file"
          multiple
          accept={FILE_ACCEPT}
          className="text-sm"
        />
      </Field>
      <button type="submit" className={`${primaryButton} self-end py-2 text-sm`} disabled={pending}>
        {pending ? "Sending…" : amendment ? "Add" : "Send"}
      </button>
    </form>
  );
}
