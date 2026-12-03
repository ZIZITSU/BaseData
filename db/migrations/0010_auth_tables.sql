-- 0010: tables behind sign-up and sign-in (S1-02, FR-AUTH-03/05/06/12).
--
-- These are security infrastructure, not tenant data: they have no
-- institution_id, the API role has no privileges on them, and they are read
-- and written only through the SECURITY DEFINER routines in 0013.
-- Secrets are never stored: session tokens, email codes and link tokens are
-- kept as SHA-256 hashes.

-- FR-AUTH-05: 5 failed sign-ins in a row lock the account for 15 minutes.
-- A timed lock is a timestamp, not the LOCKED status, so it ends by itself.
ALTER TABLE app_user
  ADD COLUMN failed_sign_in_count smallint NOT NULL DEFAULT 0,
  ADD COLUMN locked_until         timestamptz,
  ADD CONSTRAINT ck_app_user_failed_sign_in_count CHECK (failed_sign_in_count BETWEEN 0 AND 5);


-- One row per signed-in browser (NFR-SEC-04). The cookie holds a random
-- token; only its hash is stored. Signing out sets revoked_at.
CREATE TABLE user_session (
  session_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id      bigint      NOT NULL REFERENCES app_user (user_id),
  token_hash   char(64)    NOT NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  -- Staff sessions end after 30 minutes without a request.
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  expires_at   timestamptz NOT NULL,
  revoked_at   timestamptz,

  CONSTRAINT uq_user_session_token_hash UNIQUE (token_hash),
  CONSTRAINT ck_user_session_token_hash CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT ck_user_session_expires    CHECK (expires_at > created_at)
);


-- FR-AUTH-03: 6-digit email verification codes, valid 10 minutes, at most
-- 5 wrong attempts. Issuing a new code ends the previous one.
CREATE TABLE email_otp (
  otp_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id    bigint      NOT NULL REFERENCES app_user (user_id),
  code_hash  char(64)    NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  attempts   smallint    NOT NULL DEFAULT 0,
  used_at    timestamptz,

  CONSTRAINT ck_email_otp_code_hash CHECK (code_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT ck_email_otp_attempts  CHECK (attempts BETWEEN 0 AND 5),
  CONSTRAINT ck_email_otp_expires   CHECK (expires_at > created_at)
);


-- Single-use emailed links: password reset (FR-AUTH-06, 30 minutes) and
-- staff invitations (FR-TEN-07, 7 days). Both end with setting a password.
CREATE TYPE account_token_purpose AS ENUM ('PASSWORD_RESET', 'INVITATION');

CREATE TABLE account_token (
  token_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  user_id    bigint                NOT NULL REFERENCES app_user (user_id),
  purpose    account_token_purpose NOT NULL,
  token_hash char(64)              NOT NULL,
  created_at timestamptz           NOT NULL DEFAULT now(),
  expires_at timestamptz           NOT NULL,
  used_at    timestamptz,

  CONSTRAINT uq_account_token_token_hash UNIQUE (token_hash),
  CONSTRAINT ck_account_token_token_hash CHECK (token_hash ~ '^[0-9a-f]{64}$'),
  CONSTRAINT ck_account_token_expires    CHECK (expires_at > created_at)
);
