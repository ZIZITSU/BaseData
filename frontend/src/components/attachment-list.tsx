import { formatBytes, formatSeconds } from "@/lib/format";
import type { Attachment } from "@/lib/types";
import { textLink } from "@/lib/ui";

// Files of a complaint or of one message, each a link to download it
// (images open in the browser). The API checks access on every download.
export function AttachmentList({ complaintId, attachments }: { complaintId: number; attachments: Attachment[] }) {
  const base = `/api/v1/complaints/${complaintId}/attachments`;
  return (
    <ul className="flex flex-col gap-2">
      {attachments.map((attachment) => (
        <li key={attachment.attachment_id} className="flex flex-col gap-2 rounded-xl bg-subtle px-3 py-2">
          {attachment.kind === "VOICE" ? (
            <audio
              controls
              preload="none"
              src={`${base}/${attachment.attachment_id}`}
              className="max-w-full"
              aria-label="Voice message"
            />
          ) : null}
          <a href={`${base}/${attachment.attachment_id}`} className={`${textLink} min-w-0 truncate`}>
            {attachment.kind === "VOICE" ? "Voice message" : attachment.file_name}
          </a>
          <span className="text-sm text-muted">
            {formatBytes(attachment.size_bytes)}
            {attachment.duration_seconds !== null ? ` · ${formatSeconds(attachment.duration_seconds)}` : ""}
          </span>
        </li>
      ))}
    </ul>
  );
}
