-- 0011: files attached to a complaint (S1-04, SRS 6.2.4 Attachment).
-- The database holds only the reference; the bytes live in file storage
-- (the api container's upload volume in development).

CREATE TYPE attachment_kind AS ENUM ('IMAGE', 'VIDEO', 'PDF', 'VOICE');

-- NFR-SEC-07 asks for malware scanning. No scanner runs yet (TH-03), so
-- every file is recorded as NOT_SCANNED until one does.
CREATE TYPE scan_status AS ENUM ('NOT_SCANNED', 'CLEAN', 'INFECTED');

CREATE TABLE attachment (
  attachment_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id   bigint          NOT NULL REFERENCES institution (institution_id),
  complaint_id     bigint          NOT NULL,
  uploader_id      bigint          NOT NULL,
  kind             attachment_kind NOT NULL,
  -- The name the user gave the file, shown in the UI. Never used as a path.
  file_name        varchar(255)    NOT NULL,
  -- Detected from the file content by the API, not from the extension.
  mime_type        varchar(100)    NOT NULL,
  size_bytes       integer         NOT NULL,
  -- Length of a video or voice message.
  duration_seconds numeric(6, 1),
  -- Random name in file storage.
  storage_key      varchar(255)    NOT NULL,
  -- SHA-256 of the stored bytes (after metadata was removed).
  sha256           char(64)        NOT NULL,
  scan_status      scan_status     NOT NULL DEFAULT 'NOT_SCANNED',
  created_at       timestamptz     NOT NULL DEFAULT now(),

  CONSTRAINT uq_attachment_storage_key UNIQUE (storage_key),
  CONSTRAINT fk_attachment_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_attachment_uploader FOREIGN KEY (institution_id, uploader_id)
    REFERENCES app_user (institution_id, user_id),

  CONSTRAINT ck_attachment_file_name CHECK (btrim(file_name) <> ''),
  CONSTRAINT ck_attachment_sha256    CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  -- Allowed types per kind (SRS 8.1.4).
  CONSTRAINT ck_attachment_mime_type CHECK (
    CASE kind
      WHEN 'IMAGE' THEN mime_type IN ('image/jpeg', 'image/png', 'image/webp')
      WHEN 'VIDEO' THEN mime_type IN ('video/mp4', 'video/quicktime')
      WHEN 'PDF'   THEN mime_type = 'application/pdf'
      WHEN 'VOICE' THEN mime_type IN ('audio/mp4', 'audio/mpeg', 'audio/ogg', 'audio/webm', 'audio/wav')
    END
  ),
  -- Size limits: video 50 MB; images, PDFs and voice messages 10 MB.
  CONSTRAINT ck_attachment_size CHECK (
    size_bytes > 0
    AND size_bytes <= CASE kind WHEN 'VIDEO' THEN 50 * 1024 * 1024 ELSE 10 * 1024 * 1024 END
  ),
  -- Videos at most 2 minutes, voice messages at most 3 minutes.
  CONSTRAINT ck_attachment_duration CHECK (
    (kind IN ('VIDEO', 'VOICE')) = (duration_seconds IS NOT NULL)
    AND (duration_seconds IS NULL
         OR duration_seconds BETWEEN 0 AND CASE kind WHEN 'VIDEO' THEN 120 ELSE 180 END)
  )
);
