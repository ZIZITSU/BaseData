-- 0009: the action log, one row per state-changing event (FR-AUD-01).
-- S3-03 adds: trg_log_hash (fills prev_hash/entry_hash, then both become
-- NOT NULL), trg_log_locked (append-only) and trg_audit.

CREATE TABLE action_log (
  log_id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint           NOT NULL REFERENCES institution (institution_id),
  -- NULL for events not about one complaint (sign-in, configuration change).
  complaint_id   bigint,
  -- NULL only for automatic actions, which use actor_role = 'SYSTEM'.
  -- Plain FK (not tenant-composite): the Platform Operator has no institution.
  actor_id       bigint           REFERENCES app_user (user_id),
  actor_role     user_role        NOT NULL,
  action_type    action_type      NOT NULL,
  prev_status    complaint_status,
  new_status     complaint_status,
  -- Context: reason code, note, old and new values. Never secrets.
  details        jsonb            NOT NULL DEFAULT '{}',
  created_at     timestamptz      NOT NULL DEFAULT now(),
  -- entry_hash = SHA-256(prev_hash || canonical entry), per institution (FR-AUD-03).
  prev_hash      char(64),
  entry_hash     char(64),

  CONSTRAINT fk_action_log_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT ck_action_log_system_actor CHECK ((actor_id IS NULL) = (actor_role = 'SYSTEM')),
  CONSTRAINT ck_action_log_details CHECK (
    jsonb_typeof(details) = 'object' AND octet_length(details::text) <= 4096
  ),
  CONSTRAINT ck_action_log_hashes CHECK (
    (prev_hash IS NULL OR prev_hash ~ '^[0-9a-f]{64}$')
    AND (entry_hash IS NULL OR entry_hash ~ '^[0-9a-f]{64}$')
  )
);
