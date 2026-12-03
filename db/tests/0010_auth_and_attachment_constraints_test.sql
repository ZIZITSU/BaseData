-- The CHECK, UNIQUE and FOREIGN KEY constraints added in Sprint 1
-- (0010_auth_tables, 0011_attachments), each named, both sides of each
-- boundary. The routines that use these tables are tested in 0007 and 0009.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(25);

-- app_user lockout counter (FR-AUTH-05)
SELECT lives_ok($$UPDATE app_user SET failed_sign_in_count = 5 WHERE username = 'student_a'$$,
  '5 failed sign-ins can be counted');
SELECT throws_like($$UPDATE app_user SET failed_sign_in_count = 6 WHERE username = 'student_a'$$,
  '%"ck_app_user_failed_sign_in_count"%', 'the count never goes past 5');

-- user_session
SELECT lives_ok(format($$INSERT INTO user_session (user_id, token_hash, expires_at) VALUES (%s, %L, now() + interval '1 hour')$$,
                       pg_temp.usr('student_a'), repeat('a', 64)),
  'a session stores a 64-hex-digit token hash');
SELECT throws_like(format($$INSERT INTO user_session (user_id, token_hash, expires_at) VALUES (%s, %L, now() + interval '1 hour')$$,
                          pg_temp.usr('student_b'), repeat('a', 64)),
  '%"uq_user_session_token_hash"%', 'two sessions never share a token');
SELECT throws_like(format($$INSERT INTO user_session (user_id, token_hash, expires_at) VALUES (%s, %L, now() + interval '1 hour')$$,
                          pg_temp.usr('student_a'), repeat('A', 64)),
  '%"ck_user_session_token_hash"%', 'the token hash is lower-case hex');
SELECT throws_like(format($$INSERT INTO user_session (user_id, token_hash, expires_at) VALUES (%s, %L, now())$$,
                          pg_temp.usr('student_a'), repeat('b', 64)),
  '%"ck_user_session_expires"%', 'a session expires after it starts');

-- email_otp
SELECT lives_ok(format($$INSERT INTO email_otp (user_id, code_hash, expires_at, attempts) VALUES (%s, %L, now() + interval '10 minutes', 5)$$,
                       pg_temp.usr('student_a'), repeat('c', 64)),
  'a code can have used all 5 attempts');
SELECT throws_like(format($$INSERT INTO email_otp (user_id, code_hash, expires_at, attempts) VALUES (%s, %L, now() + interval '10 minutes', 6)$$,
                          pg_temp.usr('student_a'), repeat('c', 64)),
  '%"ck_email_otp_attempts"%', 'a code has at most 5 attempts');
SELECT throws_like(format($$INSERT INTO email_otp (user_id, code_hash, expires_at) VALUES (%s, %L, now() + interval '10 minutes')$$,
                          pg_temp.usr('student_a'), '123456'),
  '%"ck_email_otp_code_hash"%', 'the code itself is never stored, only its hash');
SELECT throws_like(format($$INSERT INTO email_otp (user_id, code_hash, expires_at) VALUES (%s, %L, now() - interval '1 second')$$,
                          pg_temp.usr('student_a'), repeat('c', 64)),
  '%"ck_email_otp_expires"%', 'a code expires after it is issued');

-- account_token
SELECT lives_ok(format($$INSERT INTO account_token (user_id, purpose, token_hash, expires_at) VALUES (%s, 'PASSWORD_RESET', %L, now() + interval '30 minutes')$$,
                       pg_temp.usr('student_a'), repeat('d', 64)),
  'a reset link stores its token hash');
SELECT throws_like(format($$INSERT INTO account_token (user_id, purpose, token_hash, expires_at) VALUES (%s, 'INVITATION', %L, now() + interval '7 days')$$,
                          pg_temp.usr('reviewer_a'), repeat('d', 64)),
  '%"uq_account_token_token_hash"%', 'two links never share a token');
SELECT throws_like(format($$INSERT INTO account_token (user_id, purpose, token_hash, expires_at) VALUES (%s, 'INVITATION', %L, now() + interval '7 days')$$,
                          pg_temp.usr('reviewer_a'), 'not-a-hash'),
  '%"ck_account_token_token_hash"%', 'the link token is stored only as a hash');
SELECT throws_like(format($$INSERT INTO account_token (user_id, purpose, token_hash, expires_at) VALUES (%s, 'INVITATION', %L, now())$$,
                          pg_temp.usr('reviewer_a'), repeat('e', 64)),
  '%"ck_account_token_expires"%', 'a link expires after it is issued');

-- attachment
CREATE FUNCTION pg_temp.attachment_sql(p_institution text, p_complaint text, p_uploader text,
                                       p_file_name text DEFAULT 'photo.jpg', p_sha text DEFAULT repeat('f', 64),
                                       p_key text DEFAULT 'key-1')
RETURNS text LANGUAGE sql AS $$
  SELECT format($q$INSERT INTO attachment (institution_id, complaint_id, uploader_id, kind, file_name, mime_type,
                                           size_bytes, storage_key, sha256)
                   VALUES (%s, %s, %s, 'IMAGE', %L, 'image/jpeg', 1000, %L, %L)$q$,
                pg_temp.inst(p_institution), pg_temp.cmp(p_complaint), pg_temp.usr(p_uploader),
                p_file_name, p_key, p_sha)
$$;

SELECT lives_ok(pg_temp.attachment_sql('TUA', 'TUA-2026-000001', 'student_a'), 'an attachment is stored');
SELECT throws_like(pg_temp.attachment_sql('TUA', 'TUA-2026-000001', 'student_a'),
  '%"uq_attachment_storage_key"%', 'two attachments never share a stored file');
SELECT throws_like(pg_temp.attachment_sql('TUA', 'TUA-2026-000001', 'student_a', '  ', p_key => 'key-2'),
  '%"ck_attachment_file_name"%', 'a file name cannot be blank');
SELECT throws_like(pg_temp.attachment_sql('TUA', 'TUA-2026-000001', 'student_a', p_sha => repeat('F', 64), p_key => 'key-3'),
  '%"ck_attachment_sha256"%', 'the checksum is lower-case hex SHA-256');
SELECT throws_like(pg_temp.attachment_sql('TUB', 'TUA-2026-000001', 'student_b', p_key => 'key-4'),
  '%"fk_attachment_complaint"%', 'an attachment cannot point at another institution''s complaint');
SELECT throws_like(pg_temp.attachment_sql('TUA', 'TUA-2026-000001', 'student_b', p_key => 'key-5'),
  '%"fk_attachment_uploader"%', 'an attachment cannot be uploaded by another institution''s user');

-- Boundaries of the size and length limits (8.1.4).
CREATE FUNCTION pg_temp.sized(p_kind text, p_mime text, p_size integer, p_seconds numeric, p_key text)
RETURNS text LANGUAGE sql AS $$
  SELECT format($q$INSERT INTO attachment (institution_id, complaint_id, uploader_id, kind, file_name, mime_type,
                                           size_bytes, duration_seconds, storage_key, sha256)
                   VALUES (%s, %s, %s, %L, 'f', %L, %s, %s, %L, %L)$q$,
                pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a'),
                p_kind, p_mime, p_size, coalesce(p_seconds::text, 'NULL'), p_key, repeat('0', 64))
$$;
SELECT lives_ok(pg_temp.sized('PDF', 'application/pdf', 10 * 1024 * 1024, NULL, 's1'), 'a 10 MB PDF is accepted');
SELECT throws_like(pg_temp.sized('PDF', 'application/pdf', 10 * 1024 * 1024 + 1, NULL, 's2'),
  '%"ck_attachment_size"%', 'a PDF over 10 MB is refused');
SELECT throws_like(pg_temp.sized('VIDEO', 'video/mp4', 50 * 1024 * 1024 + 1, 60, 's3'),
  '%"ck_attachment_size"%', 'a video over 50 MB is refused');
-- (Over the limit first: a second voice message would hit the one-per-complaint rule.)
SELECT throws_like(pg_temp.sized('VOICE', 'audio/ogg', 1000, 180.1, 's5'),
  '%"ck_attachment_duration"%', 'a voice message over 3 minutes is refused');
SELECT lives_ok(pg_temp.sized('VOICE', 'audio/ogg', 1000, 180, 's4'), 'a 3-minute voice message is accepted');

SELECT * FROM finish();
ROLLBACK;
