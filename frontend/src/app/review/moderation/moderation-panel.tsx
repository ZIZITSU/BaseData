"use client";

import Link from "next/link";
import { useState, type FormEvent } from "react";

import { Dialog } from "@/components/dialog";
import { Field, fieldAria } from "@/components/field";
import { FormAlert } from "@/components/form-alert";
import { formatDateTime } from "@/lib/format";
import type { AbuseReport } from "@/lib/types";
import { useApiForm } from "@/lib/use-api-form";
import { dangerButton, inputClass, primaryButton, secondaryButton, textLink } from "@/lib/ui";

type Action = "HIDE" | "PRIVATE" | "DISMISS";
const ACTIONS: Record<Action, string> = {
  HIDE: "Hide comment",
  PRIVATE: "Make complaint private",
  DISMISS: "Dismiss",
};

export function ModerationPanel({ reports }: { reports: AbuseReport[] }) {
  const [acting, setActing] = useState<{ report: AbuseReport; action: Action } | null>(null);

  if (reports.length === 0) return <p className="rounded-xl bg-subtle px-4 py-3">No open reports.</p>;
  return (
    <>
      <ul className="flex flex-col gap-3">
        {reports.map((report) => (
          <li key={report.report_id} className="flex flex-col gap-2 rounded-2xl border border-line p-4">
            <div className="flex flex-wrap items-center gap-2 text-sm text-muted">
              <span className="font-mono">{report.public_ref}</span>
              <span>· {report.comment_id ? "Comment" : "Complaint"} reported {formatDateTime(report.created_at)}</span>
              {report.report_count > 1 ? <span>· {report.report_count} reports</span> : null}
            </div>
            <Link href={`/public/${report.complaint_id}`} className={`${textLink} self-start`}>
              {report.title}
            </Link>
            {report.comment_body ? (
              <blockquote className="border-l-2 border-line pl-3 break-words whitespace-pre-line">{report.comment_body}</blockquote>
            ) : null}
            <p className="text-sm">
              <span className="font-medium text-ink">Reason: </span>
              {report.reason}
            </p>
            <div className="flex flex-wrap gap-2">
              {(Object.keys(ACTIONS) as Action[])
                .filter((action) => action !== "HIDE" || report.comment_id)
                .map((action) => (
                  <button
                    key={action}
                    type="button"
                    className={`${action === "DISMISS" ? secondaryButton : dangerButton} py-1.5 text-sm`}
                    onClick={() => setActing({ report, action })}
                  >
                    {ACTIONS[action]}
                  </button>
                ))}
            </div>
          </li>
        ))}
      </ul>
      <Dialog open={acting !== null} title={acting ? ACTIONS[acting.action] : ""} onClose={() => setActing(null)}>
        {acting ? <ResolveForm key={acting.report.report_id + acting.action} {...acting} onDone={() => setActing(null)} /> : null}
      </Dialog>
    </>
  );
}

function ResolveForm({ report, action, onDone }: { report: AbuseReport; action: Action; onDone: () => void }) {
  const { errors, setErrors, pending, send } = useApiForm(onDone);

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const note = String(new FormData(event.currentTarget).get("note") ?? "").trim();
    if (!note) return setErrors({ note: "Please give the reason" });
    send(`/moderation/reports/${report.report_id}`, { action, note });
  }

  return (
    <form onSubmit={submit} noValidate className="flex flex-col gap-4">
      <FormAlert message={errors.form} />
      <p className="text-muted">
        {action === "DISMISS"
          ? "The report is closed and nothing changes."
          : action === "HIDE"
            ? "The comment is hidden from members. It is kept and logged."
            : "The complaint leaves the public feed. The complainant still sees it."}
      </p>
      <Field name="note" label="Reason" required error={errors.note}>
        <textarea {...fieldAria("note", errors.note)} rows={3} maxLength={500} className={inputClass} />
      </Field>
      <div className="flex justify-end gap-3">
        <button type="button" className={secondaryButton} onClick={onDone}>
          Cancel
        </button>
        <button type="submit" className={primaryButton} disabled={pending}>
          {pending ? "Saving…" : ACTIONS[action]}
        </button>
      </div>
    </form>
  );
}
