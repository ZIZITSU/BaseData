"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useRef, useState, type FormEvent } from "react";

import { FormAlert } from "@/components/form-alert";
import { apiRead, apiSend } from "@/lib/client-api";
import { formatBytes } from "@/lib/format";
import type { Category, FeedCard, IntakeSuggestion } from "@/lib/types";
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
  const formRef = useRef<HTMLFormElement>(null);
  const voiceRequest = useRef<AbortController | null>(null);
  const [matches, setMatches] = useState<FeedCard[]>([]);
  const continuedTitle = useRef("");
  const [voting, setVoting] = useState<number | null>(null);
  const [voteMessage, setVoteMessage] = useState("");
  const [suggestion, setSuggestion] = useState<(IntakeSuggestion & { suggestion_id: number }) | null>(null);
  const [appliedSuggestionId, setAppliedSuggestionId] = useState<number>();
  const [suggesting, setSuggesting] = useState(false);
  const [photoStartedAt, setPhotoStartedAt] = useState<number | null>(null);
  const [photoElapsed, setPhotoElapsed] = useState(0);
  const [photoFinished, setPhotoFinished] = useState(false);
  const [suggestionMessage, setSuggestionMessage] = useState("");
  const [draft, setDraft] = useState<{
    id: number; title: string; description: string; category_id: number; location: string;
  }>();
  const [errors, setErrors] = useState<Errors>({});
  const [formError, setFormError] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [sensitive, setSensitive] = useState(false);
  const [visibility, setVisibility] = useState<"PRIVATE" | "PUBLIC">("PRIVATE");
  const [files, setFiles] = useState<File[]>([]);
  const [voice, setVoice] = useState<File | null>(null);
  const [voiceLanguage, setVoiceLanguage] = useState<"en" | "bn">("en");
  const [transcribing, setTranscribing] = useState(false);
  const [transcriptionMessage, setTranscriptionMessage] = useState("");

  useEffect(() => {
    if (photoStartedAt === null) return;
    const update = () => setPhotoElapsed(Math.floor((Date.now() - photoStartedAt) / 1000));
    const timer = window.setInterval(update, 1000);
    return () => window.clearInterval(timer);
  }, [photoStartedAt]);

  const photo = files.find((file) => /\.(jpe?g|png|webp|heic|heif)$/i.test(file.name));
  const preview = suggestion && appliedSuggestionId !== suggestion.suggestion_id ? suggestion : null;

  async function checkMatches(title: string) {
    const query = title.trim();
    if (query.length < 5 || query.toLowerCase() === continuedTitle.current) return [];
    const result = await apiRead<{ items: FeedCard[] }>(
      "/public/complaints?" + new URLSearchParams({ title_match: query }),
    );
    const current = formRef.current && new FormData(formRef.current).get("title");
    if (String(current ?? "").trim() !== query || query.toLowerCase() === continuedTitle.current) return [];
    const found = result.ok ? result.data.items.slice(0, 3) : [];
    setMatches(found);
    return found;
  }

  async function supportMatch(match: FeedCard) {
    setVoting(match.complaint_id);
    const result = await apiSend("/public/complaints/" + match.complaint_id + "/vote", { direction: 1 }, "PUT");
    setVoting(null);
    setVoteMessage(result.ok ? "You upvoted the existing complaint." : result.error.detail);
    if (result.ok) {
      setMatches((items) => items.map((item) => item.complaint_id === match.complaint_id
        ? { ...item, has_upvoted: true } : item));
    }
  }

  async function requestSuggestion(transcript?: string, image?: File, cancel?: AbortSignal) {
    if (!formRef.current) return;
    const form = new FormData(formRef.current);
    const title = String(form.get("title") ?? "").trim();
    const description = [String(form.get("description") ?? "").trim(), transcript]
      .filter(Boolean).join("\n\n").slice(0, 5000);
    if (!image && !transcript && title.length < 10 && description.length < 10) {
      setSuggestionMessage("Add a title, description, photo, or voice recording.");
      return;
    }
    setSuggesting(true);
    if (image) {
      setPhotoElapsed(0);
      setPhotoFinished(false);
      setPhotoStartedAt(Date.now());
    }
    setSuggestionMessage("");
    try {
      const signal = AbortSignal.timeout(330000);
      const media = new FormData();
      if (image) {
        media.set("photo", image);
        media.set("title", title);
        media.set("description", description);
      }
      const response = await fetch(image ? "/api/v1/intake/photo-suggestions" : "/api/v1/intake/suggestions", {
        method: "POST",
        headers: image ? undefined : { "Content-Type": "application/json" },
        body: image ? media : JSON.stringify({ title, description }),
        signal: cancel ? AbortSignal.any([cancel, signal]) : signal,
      });
      if (!response.ok) throw new Error("Suggestion unavailable");
      const result = await response.json();
      if (cancel?.aborted) return;
      setSuggestion(result);
      if (image && result.source === "ollama") {
        setSuggestionMessage("Photo analyzed. Press Tab in the title or description to use the suggestion.");
      }
      if (image && result.source === "local") {
        setSuggestionMessage("Photo analysis is unavailable. This draft uses the title and description.");
      }
    } catch {
      if (!cancel?.aborted) setSuggestionMessage("Suggestions are unavailable. You can still file manually.");
    } finally {
      setSuggesting(false);
      if (image) {
        setPhotoStartedAt(null);
        setPhotoFinished(true);
      }
    }
  }

  async function transcribeVoice(file: File, language: "en" | "bn") {
    voiceRequest.current?.abort();
    const request = new AbortController();
    voiceRequest.current = request;
    const form = new FormData();
    form.set("voice", file);
    form.set("language", language);
    setTranscribing(true);
    setTranscriptionMessage("");
    try {
      const response = await fetch("/api/v1/intake/transcription", {
        method: "POST", body: form,
        signal: AbortSignal.any([request.signal, AbortSignal.timeout(30000)]),
      });
      const result = await response.json();
      if (request.signal.aborted) return;
      if (!response.ok) {
        setTranscriptionMessage(typeof result.detail === "string" ? result.detail : "Try typing your complaint.");
        return;
      }
      setTranscriptionMessage("Voice transcribed. Review the suggested draft.");
      await requestSuggestion(result.text, undefined, request.signal);
    } catch {
      if (!request.signal.aborted) setTranscriptionMessage("Transcription is unavailable. You can still type or attach your voice message.");
    } finally {
      if (voiceRequest.current === request) setTranscribing(false);
    }
  }

  function applySuggestion(selected = suggestion) {
    if (!selected || !formRef.current) return;
    const form = new FormData(formRef.current);
    const categoryId = selected.category_id ?? Number(form.get("category_id"));
    setDraft({
      id: selected.suggestion_id,
      title: String(form.get("title") ?? "").trim() || selected.title,
      description: String(form.get("description") ?? "").trim() || selected.description,
      category_id: categoryId,
      location: String(form.get("location") ?? ""),
    });
    setAppliedSuggestionId(selected.suggestion_id);
    setSensitive(categories.some((category) => category.category_id === categoryId && category.is_sensitive));
    setErrors({});
  }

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

  function focusField(form: HTMLFormElement, name: string) {
    const field = form.elements.namedItem(name);
    if (!(field instanceof HTMLElement)) return;
    const details = field.closest("details");
    if (details) details.open = true;
    field.focus();
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    const formElement = event.currentTarget;
    const form = new FormData(formElement);
    const value = (name: string) => String(form.get(name) ?? "");

    setPending(true);
    if (value("title").trim().toLowerCase() !== continuedTitle.current &&
        (await checkMatches(value("title"))).length > 0) {
      setPending(false);
      return;
    }
    const hasMedia = Boolean(photo || voice);
    const description = value("description").trim() ||
      (hasMedia ? `Reported campus issue: ${value("title").trim()}.` : "");
    const category = value("category_id") ||
      (hasMedia ? String(categories.find((option) => option.name === "Other")?.category_id ?? "") : "");
    const found = checkComplaint({
      title: value("title"),
      description,
      category_id: category,
      location: value("location"),
    });
    if (files.length + (voice ? 1 : 0) > MAX_FILES) found.files = "You can attach at most 5 files";
    if (voice && voice.size > 10 * MB) found.voice = "The voice message is larger than 10 MB";
    setErrors(found);
    setFormError(null);
    const firstInvalidField = ["title", "description", "category_id", "location", "files", "voice"]
      .find((name) => found[name]);
    if (firstInvalidField) {
      setPending(false);
      focusField(formElement, firstInvalidField);
      return;
    }

    const body = new FormData();
    body.set("category_id", category);
    body.set("title", value("title"));
    body.set("description", description);
    body.set("location", value("location"));
    body.set("visibility", sensitive || !value("category_id") ? "PRIVATE" : visibility);
    body.set("is_anonymous", form.get("is_anonymous") === "on" ? "true" : "false");
    for (const file of files) body.append("files", file);
    if (voice) body.set("voice", voice);
    if (suggestion) {
      body.set("suggestion_id", String(suggestion.suggestion_id));
      body.set("suggestion_applied", String(appliedSuggestionId === suggestion.suggestion_id));
    }

    const result = await apiSend<{ complaint_id: number }>("/complaints", body);
    if (result.ok) {
      router.push(`/complaints/${result.data.complaint_id}/receipt`);
      return;
    }
    setPending(false);
    if (result.error.field) {
      setErrors({ [result.error.field]: result.error.detail });
      focusField(formElement, result.error.field);
    } else {
      setFormError(result.error.detail);
    }
  }

  return (
    <form
      ref={formRef}
      onSubmit={submit}
      onBlur={(event) => {
        if (event.target instanceof HTMLInputElement && event.target.name === "title") {
          void checkMatches(event.target.value);
        }
      }}
      onChange={(event) => {
        if (event.target instanceof HTMLInputElement && event.target.name === "title") {
          continuedTitle.current = "";
          setMatches([]);
          setVoteMessage("");
        }
      }}
      onKeyDown={(event) => {
        if (event.key === "Tab" && !event.shiftKey && preview &&
            ((event.target instanceof HTMLTextAreaElement && event.target.name === "description") ||
              (event.target instanceof HTMLInputElement && event.target.name === "title")) &&
            !event.target.value.trim()) {
          const targetName = event.target.name;
          event.preventDefault();
          applySuggestion();
          requestAnimationFrame(() => {
            const field = formRef.current?.elements.namedItem(targetName);
            if (field instanceof HTMLElement) field.focus();
          });
        }
      }}
      className="flex flex-col gap-4"
      noValidate
    >
      <FormAlert message={formError} />
      <ComplaintFields
        key={draft?.id}
        compact
        categories={categories}
        errors={errors}
        initial={draft}
        titlePreview={preview?.title}
        descriptionPreview={preview?.description}
        onCategoryChange={(category) => setSensitive(category?.is_sensitive ?? false)}
      />

      {matches.length > 0 && (
        <section aria-label="Matching complaints" className="flex flex-col gap-2 rounded-md border border-line px-3 py-2 text-sm">
          <p className="font-semibold">Is this the same issue?</p>
          {matches.map((match) => (
            <div key={match.complaint_id} className="flex flex-wrap items-center gap-x-3 gap-y-1">
              <Link href={`/public/${match.complaint_id}`} className="font-medium underline">{match.title}</Link>
              {match.location && <span className="text-muted">{match.location}</span>}
              <button type="button" className={secondaryButton}
                disabled={voting !== null || match.has_upvoted || match.is_mine}
                onClick={() => supportMatch(match)}>
                {match.has_upvoted ? "Upvoted" : "Upvote existing post"}
              </button>
            </div>
          ))}
          {voteMessage && <p role="status">{voteMessage}</p>}
          <button type="button" className={`${secondaryButton} self-start`} onClick={() => {
            const title = formRef.current && new FormData(formRef.current).get("title");
            continuedTitle.current = String(title ?? "").trim().toLowerCase();
            setMatches([]);
          }}>Continue with a different issue</button>
        </section>
      )}

      <div className="flex flex-col items-start gap-2">
        <button type="button" className={secondaryButton} disabled={suggesting || transcribing || pending} onClick={() => requestSuggestion()}>
          {suggesting ? "Getting suggestions…" : "Suggest details"}
        </button>
        {photo && (
          <div className="flex flex-wrap items-center gap-3">
            <button type="button" className={secondaryButton} disabled={suggesting || transcribing || pending}
              onClick={() => requestSuggestion(undefined, photo)}>
              Analyze photo
            </button>
            {(photoStartedAt !== null || photoFinished) && (
              <span className="text-sm tabular-nums text-muted" role="timer" aria-label="Photo analysis elapsed time">
                {photoStartedAt !== null ? "Analyzing" : "Elapsed"} · {Math.floor(photoElapsed / 60)}:{String(photoElapsed % 60).padStart(2, "0")}
              </span>
            )}
          </div>
        )}
        {photo && <p className="text-xs text-muted">Only send photos without faces or personal information.</p>}
        {suggestionMessage && <p role="status" className="text-sm text-muted">{suggestionMessage}</p>}
        {suggestion && (
          <div className="flex w-full flex-col gap-1 rounded-md bg-subtle px-3 py-2 text-sm">
            <p className="font-medium">{suggestion.title}</p>
            <p>{suggestion.description}</p>
            {preview && <p className="text-muted">Press Tab in an empty Title or Description to apply this draft.</p>}
            <p className="text-muted">
              {categories.find((category) => category.category_id === suggestion.category_id)?.name ?? "Category needs review"}
              {suggestion.department_name && ` · ${suggestion.department_name}`}
              {` · ${suggestion.priority} priority · ${Math.round(suggestion.confidence * 100)}% estimated confidence`}
            </p>
            {suggestion.clarification && <p>{suggestion.clarification}</p>}
            {suggestion.sensitive && <p>Potentially sensitive. A reviewer should check this complaint.</p>}
            {suggestion.emergency && <p>Possible emergency. <a href="/emergency" className="underline">Open emergency contacts</a>.</p>}
            <button
              type="button"
              className={`${secondaryButton} self-start`}
              onClick={() => applySuggestion()}
              disabled={appliedSuggestionId === suggestion.suggestion_id}
            >
              {appliedSuggestionId === suggestion.suggestion_id ? "Applied" : "Use suggestion"}
            </button>
          </div>
        )}
      </div>

      <details className="rounded-md border border-line px-3 py-2.5">
        <summary className="cursor-pointer rounded font-medium text-ink focus-visible:outline-2 focus-visible:outline-brand">
          Visibility <span className="ml-2 text-sm font-normal text-muted">{!sensitive && visibility === "PUBLIC" ? "Public" : "Private"}</span>
        </summary>
        <fieldset aria-label="Visibility" className="mt-3 flex flex-col gap-2">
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
                    checked={visibility === option}
                    onChange={() => setVisibility(option)}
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
      </details>

      <details className="rounded-md border border-line px-3 py-2.5">
        <summary className="cursor-pointer rounded font-medium text-ink focus-visible:outline-2 focus-visible:outline-brand">
          Attachments <span className="ml-2 text-sm font-normal text-muted">
            {files.length + Number(Boolean(voice)) || "Optional"}
          </span>
        </summary>
        <div className="mt-3 flex flex-col gap-3">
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
            <div className="flex flex-wrap items-end gap-2">
              <label className="flex flex-col gap-1 text-sm">
                Voice language
                <select
                  value={voiceLanguage}
                  onChange={(event) => {
                    const language = event.target.value === "bn" ? "bn" : "en";
                    setVoiceLanguage(language);
                    if (voice) void transcribeVoice(voice, language);
                  }}
                  className="rounded-md border border-line bg-canvas px-2 py-1.5"
                >
                  <option value="en">English</option>
                  <option value="bn">Bangla</option>
                </select>
              </label>
              <button
                type="button"
                className={secondaryButton}
                disabled={!voice || transcribing || pending}
                onClick={() => voice && transcribeVoice(voice, voiceLanguage)}
              >
                {transcribing ? "Transcribing…" : "Transcribe voice"}
              </button>
            </div>
            <VoiceRecorder value={voice} onChange={(file) => {
              setVoice(file);
              if (file) void transcribeVoice(file, voiceLanguage);
              else {
                voiceRequest.current?.abort();
                setTranscribing(false);
                setTranscriptionMessage("");
              }
            }} error={errors.voice} />
            {transcriptionMessage && <p role="status" className="text-sm text-muted">{transcriptionMessage}</p>}
          </div>

        </div>
      </details>

      <button type="submit" className={primaryButton} disabled={pending}>
        {pending ? "Submitting…" : "Submit complaint"}
      </button>
    </form>
  );
}
