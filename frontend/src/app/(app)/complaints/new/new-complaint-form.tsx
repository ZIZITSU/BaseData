"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";

import { FormAlert } from "@/components/form-alert";
import { apiSend } from "@/lib/client-api";
import { formatBytes } from "@/lib/format";
import type { Category } from "@/lib/types";
import { checkComplaint, type Errors } from "@/lib/validation";
import { primaryButton, secondaryButton } from "@/lib/ui";

import { ComplaintFields } from "../complaint-fields";
import { VoiceRecorder } from "./voice-recorder";

const MB = 1024 * 1024;
const MAX_FILES = 5; // all attachments together, the voice message included
const ACCEPT = ".jpg,.jpeg,.png,.webp,.heic,.heif,.mp4,.mov,.pdf";

// SRS 8.1.4 limits, for instant feedback. The API reads the real type from
// the file's content and enforces the same limits.
function fileProblem(file: File): string | null {
  const name = file.name.toLowerCase();
  if (/\.(jpe?g|png|webp|heic|heif)$/.test(name))
    return file.size > 10 * MB ? `${file.name} is larger than 10 MB` : null;
  if (/\.(mp4|mov)$/.test(name)) return file.size > 50 * MB ? `${file.name} is larger than 50 MB` : null;
  if (name.endsWith(".pdf")) return file.size > 10 * MB ? `${file.name} is larger than 10 MB` : null;
  return `${file.name}: use JPG, PNG, WEBP, HEIC, MP4, MOV or PDF`;
}

export function NewComplaintForm({ categories }: { categories: Category[] }) {
  const router = useRouter();
  const [errors, setErrors] = useState<Errors>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [sensitive, setSensitive] = useState(false);
  const [files, setFiles] = useState<File[]>([]);
  const [voice, setVoice] = useState<File | null>(null);

  function addFiles(chosen: FileList | null) {
    const added = Array.from(chosen ?? []);
    const problem = added.map(fileProblem).find(Boolean);
    const total = files.length + added.length + (voice ? 1 : 0);
    if (problem) setErrors((e) => ({ ...e, files: problem }));
    else if (total > MAX_FILES) setErrors((e) => ({ ...e, files: "You can attach at most 5 files" }));
    else {
      setErrors((current) => {
        const next = { ...current };
        delete next.files;
        return next;
      });
      setFiles([...files, ...added]);
    }
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const formElement = event.currentTarget;
    const form = new FormData(formElement);
    const value = (name: string) => String(form.get(name) ?? "");

    const found = checkComplaint({
      title: value("title"),
      description: value("description"),
      category_id: value("category_id"),
      location: value("location"),
    });
    if (files.length + (voice ? 1 : 0) > MAX_FILES) found.files = "You can attach at most 5 files";
    if (voice && voice.size > 10 * MB) found.voice = "The voice message is larger than 10 MB";
    setErrors(found);
    setFormError(null);
    if (Object.keys(found).length > 0) {
      formElement.querySelector<HTMLElement>(`[name="${Object.keys(found)[0]}"]`)?.focus();
      return;
    }

    const body = new FormData();
    body.set("category_id", value("category_id"));
    body.set("title", value("title"));
    body.set("description", value("description"));
    body.set("location", value("location"));
    body.set("visibility", sensitive ? "PRIVATE" : value("visibility"));
    body.set("is_anonymous", form.get("is_anonymous") === "on" ? "true" : "false");
    for (const file of files) body.append("files", file);
    if (voice) body.set("voice", voice);

    setPending(true);
    const result = await apiSend<{ complaint_id: number }>("/complaints", body);
    if (result.ok) {
      router.push(`/complaints/${result.data.complaint_id}/receipt`);
      return;
    }
    setPending(false);
    if (result.error.field) {
      setErrors({ [result.error.field]: result.error.detail });
      formElement.querySelector<HTMLElement>(`[name="${result.error.field}"]`)?.focus();
    } else {
      setFormError(result.error.detail);
    }
  }

  return (
    <form onSubmit={submit} className="flex flex-col gap-5" noValidate>
      <FormAlert message={formError} />
      <ComplaintFields
        categories={categories}
        errors={errors}
        onCategoryChange={(category) => setSensitive(category?.is_sensitive ?? false)}
      />

      <fieldset className="flex flex-col gap-2">
        <legend className="mb-1.5 font-medium text-ink">Visibility</legend>
        {sensitive ? (
          <p className="rounded-md bg-subtle px-4 py-3">
            This category is sensitive, so your complaint is private: only the designated reviewers and the
            people who handle it can see it.
          </p>
        ) : (
          <div className="grid grid-cols-2 overflow-hidden rounded-md border border-line">
            {(["PRIVATE", "PUBLIC"] as const).map((option) => (
              <label
                key={option}
                className="cursor-pointer py-2.5 text-center has-checked:bg-brand has-checked:text-canvas has-focus-visible:outline-2 has-focus-visible:-outline-offset-4 has-focus-visible:outline-brand"
              >
                <input
                  type="radio"
                  name="visibility"
                  value={option}
                  defaultChecked={option === "PRIVATE"}
                  className="sr-only"
                />
                {option === "PRIVATE" ? "Private" : "Public"}
              </label>
            ))}
          </div>
        )}
        <p className="text-sm text-muted">
          Private: only you and the staff handling it. Public: members of your institution can see and
          support it once approved.
        </p>
        <label className="mt-1 flex items-center gap-2">
          <input type="checkbox" name="is_anonymous" className="size-4 accent-ink" />
          Hide my name from the public, Management and workers
        </label>
      </fieldset>

      <div className="flex flex-col gap-2">
        <span id="files-label" className="font-medium text-ink">
          Photos, videos or PDF
        </span>
        <label className={`${secondaryButton} cursor-pointer self-start has-focus-visible:outline-2 has-focus-visible:outline-brand`}>
          Add files
          <input
            type="file"
            name="files"
            multiple
            accept={ACCEPT}
            className="sr-only"
            aria-labelledby="files-label"
            aria-describedby="files-hint"
            onChange={(event) => {
              addFiles(event.target.files);
              event.target.value = "";
            }}
          />
        </label>
        {files.length > 0 ? (
          <ul className="flex flex-col gap-2">
            {files.map((file, index) => (
              <li key={`${file.name}-${index}`} className="flex items-center justify-between gap-3 rounded-md bg-subtle px-3 py-2">
                <span className="min-w-0 truncate">
                  {file.name} <span className="text-muted">· {formatBytes(file.size)}</span>
                </span>
                <button
                  type="button"
                  className="shrink-0 rounded text-sm font-medium text-ink underline underline-offset-4 focus-visible:outline-2 focus-visible:outline-brand"
                  onClick={() => setFiles(files.filter((_, i) => i !== index))}
                  aria-label={`Remove ${file.name}`}
                >
                  Remove
                </button>
              </li>
            ))}
          </ul>
        ) : null}
        {errors.files ? <p className="text-sm text-danger">{errors.files}</p> : null}
        <p id="files-hint" className="text-sm text-muted">
          Up to 5 files in all. Images and PDFs up to 10 MB, videos up to 50 MB and 2 minutes. Location data is
          removed from photos and videos.
        </p>
      </div>

      <div className="flex flex-col gap-2">
        <span className="font-medium text-ink">Voice message</span>
        <VoiceRecorder value={voice} onChange={setVoice} error={errors.voice} />
      </div>

      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Submitting…" : "Submit complaint"}
      </button>
    </form>
  );
}
