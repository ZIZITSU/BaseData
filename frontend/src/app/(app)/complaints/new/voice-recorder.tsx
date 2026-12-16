"use client";

import { useEffect, useMemo, useRef, useState } from "react";

import { formatSeconds } from "@/lib/format";
import { secondaryButton } from "@/lib/ui";

const MAX_SECONDS = 180; // SRS 8.1.4: voice message up to 3 minutes
// What the browser can record, in order of preference (all accepted by the API).
const RECORDING_TYPES = ["audio/webm", "audio/mp4", "audio/ogg"];
const EXTENSIONS: Record<string, string> = { "audio/webm": "webm", "audio/mp4": "m4a", "audio/ogg": "ogg" };

// Records one voice message in the browser (FR-SUB-14), stopping by itself
// at 3 minutes. The recording is handed to the form as a File.
export function VoiceRecorder({
  value,
  onChange,
  error,
}: {
  value: File | null;
  onChange: (file: File | null) => void;
  error?: string;
}) {
  const [seconds, setSeconds] = useState(0);
  const [recording, setRecording] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const recorder = useRef<MediaRecorder | null>(null);

  // A playable URL for the current recording, released when it changes.
  const url = useMemo(() => (value ? URL.createObjectURL(value) : null), [value]);
  useEffect(() => () => (url ? URL.revokeObjectURL(url) : undefined), [url]);

  useEffect(() => {
    if (!recording) return;
    if (seconds >= MAX_SECONDS) {
      recorder.current?.stop();
      return;
    }
    const timer = setTimeout(() => setSeconds((s) => s + 1), 1000);
    return () => clearTimeout(timer);
  }, [recording, seconds]);

  // Stop the microphone if the user leaves mid-recording.
  useEffect(() => () => recorder.current?.stream.getTracks().forEach((track) => track.stop()), []);

  async function start() {
    setProblem(null);
    const type = RECORDING_TYPES.find((t) => typeof MediaRecorder !== "undefined" && MediaRecorder.isTypeSupported(t));
    if (!type || !navigator.mediaDevices) {
      setProblem("This browser cannot record audio. You can attach an audio file instead.");
      return;
    }
    let stream: MediaStream;
    try {
      stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    } catch {
      setProblem("Allow microphone access to record, or attach an audio file instead.");
      return;
    }
    const chunks: Blob[] = [];
    const mediaRecorder = new MediaRecorder(stream, { mimeType: type });
    mediaRecorder.ondataavailable = (event) => chunks.push(event.data);
    mediaRecorder.onstop = () => {
      stream.getTracks().forEach((track) => track.stop());
      setRecording(false);
      onChange(new File(chunks, `voice-message.${EXTENSIONS[type]}`, { type }));
    };
    recorder.current = mediaRecorder;
    mediaRecorder.start();
    setSeconds(0);
    setRecording(true);
  }

  const message = error ?? problem;
  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-wrap items-center gap-3">
        {recording ? (
          <>
            <button type="button" className={secondaryButton} onClick={() => recorder.current?.stop()}>
              <span aria-hidden="true" className="size-2.5 rounded-full bg-danger" /> Stop recording
            </button>
            <span role="timer" aria-live="off" className="font-mono tabular-nums">
              {formatSeconds(seconds)} / 3:00
            </span>
          </>
        ) : value ? (
          <>
            {url ? <audio controls src={url} className="h-10 max-w-full" aria-label="Your voice message" /> : null}
            <button type="button" className={secondaryButton} onClick={() => onChange(null)}>
              Remove voice message
            </button>
          </>
        ) : (
          <>
            <button type="button" className={secondaryButton} onClick={start}>
              Record voice (up to 3 min)
            </button>
            <label className={`${secondaryButton} cursor-pointer has-focus-visible:outline-2 has-focus-visible:outline-brand`}>
              Choose audio file
              <input
                type="file"
                accept=".m4a,.mp3,.ogg,.webm,.wav,audio/*"
                className="sr-only"
                onChange={(event) => {
                  onChange(event.target.files?.[0] ?? null);
                  event.target.value = "";
                }}
              />
            </label>
          </>
        )}
      </div>
      {message ? (
        <p role="status" className="text-sm text-danger">
          {message}
        </p>
      ) : null}
    </div>
  );
}
