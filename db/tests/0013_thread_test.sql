-- The private thread, internal notes, amendments and files on them (S2-02,
-- S2-05; FR-COM-01/02/04/05, FR-SUB-11, BR-02, BR-07). Run as the API role.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(38);

INSERT INTO app_user (institution_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), 'student_x', 'Student Other', 'student_x@tua.edu', 'COMPLAINANT');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;

-- The fixture complaint, approved to Facilities and assigned to worker_a,
-- filed anonymously. (Set up directly: triggers, including the status
-- guard, are off while session_replication_role is replica.)
SET LOCAL session_replication_role = replica;
UPDATE complaint SET status = 'ASSIGNED', department_id = pg_temp.dept('TUA', 'Facilities'), is_anonymous = true,
                     responsible_user_id = pg_temp.usr('worker_a')
WHERE public_ref = 'TUA-2026-000001';
SET LOCAL session_replication_role = DEFAULT;
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('worker_a'), pg_temp.usr('manager_a'),
        'Fix the fan', 'MEDIUM');
-- A second, still SUBMITTED complaint.
INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, title, description, receipt_hash)
VALUES (pg_temp.inst('TUA'), 'TUA-2026-000002', pg_temp.usr('student_a'), pg_temp.cat('TUA', 'Electrical'),
        'Socket sparks in the lab', 'The socket next to the window sparks whenever something is plugged in.',
        repeat('0', 64));

CREATE FUNCTION pg_temp.as_user(p_username text, p_sql text, VARIADIC p_args text[]) RETURNS text
LANGUAGE sql AS $$ SELECT format('SELECT pg_temp.exec_as(%L, %L)', p_username, format(p_sql, VARIADIC p_args)) $$;

-- Post as p_username; returns the new comment_id.
CREATE FUNCTION pg_temp.post(p_username text, p_thread text, p_body text, p_ref text DEFAULT 'TUA-2026-000001')
RETURNS bigint LANGUAGE sql AS $$
  SELECT pg_temp.value_as(p_username, format('SELECT add_comment(%s, %L, %L)', pg_temp.cmp(p_ref), p_thread, p_body))::bigint
$$;

CREATE FUNCTION pg_temp.attach(p_username text, p_comment bigint, p_kind text DEFAULT 'IMAGE') RETURNS void
LANGUAGE sql AS $$
  SELECT pg_temp.exec_as(p_username, format('SELECT add_comment_attachment(%s, %L, %L, %L, 1000, %s, %L, %L)',
    p_comment, p_kind, 'photo.jpg', CASE p_kind WHEN 'VOICE' THEN 'audio/ogg' ELSE 'image/jpeg' END,
    CASE p_kind WHEN 'VOICE' THEN '10' ELSE 'NULL' END, gen_random_uuid()::text, repeat('a', 64)))
$$;

CREATE FUNCTION pg_temp.thread_as(p_username text) RETURNS SETOF text LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.set_context(p_username);
  SET LOCAL ROLE clearissue_app;
  RETURN QUERY SELECT t.thread || ':' || t.author_name || ':' || t.body
               FROM complaint_thread(pg_temp.cmp('TUA-2026-000001')) t;
  RESET ROLE;
END;
$$;


-- add_comment (FR-COM-01/02/04)
CREATE TEMP TABLE m AS SELECT pg_temp.post('student_a', 'PRIVATE', '  Is anyone coming today?  ') AS question;
SELECT results_eq(format('SELECT thread::text, body, author_id FROM comment WHERE comment_id = %s', (SELECT question FROM m)),
  format($$VALUES ('PRIVATE', 'Is anyone coming today?', %s::bigint)$$, pg_temp.usr('student_a')),
  'the complainant writes in the private thread (text trimmed)');
SELECT is((SELECT count(*)::int FROM action_log WHERE action_type = 'COMMENTED'
              AND (details ->> 'comment_id')::bigint = (SELECT question FROM m)),
  1, 'messages are logged');
SELECT throws_ok(pg_temp.as_user('student_a', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'INTERNAL', 'x'),
  '42501', NULL, 'complainants cannot write internal notes');
SELECT throws_ok(pg_temp.as_user('student_a', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'AMENDMENT', 'x'),
  '22023', 'Choose the private thread or an internal note', 'amendments are not written through add_comment');
SELECT throws_ok(pg_temp.as_user('student_a', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'PRIVATE', '   '),
  '22023', 'Write 1–2,000 characters', 'an empty message is refused');
SELECT throws_ok(pg_temp.as_user('student_a', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'PRIVATE',
                                 repeat('x', 2001)),
  '22023', 'Write 1–2,000 characters', 'a message over 2,000 characters is refused');
SELECT lives_ok(pg_temp.as_user('student_a', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'PRIVATE',
                                repeat('x', 2000)),
  'a 2,000-character message is accepted');
SELECT throws_ok(pg_temp.as_user('student_x', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'PRIVATE', 'Hi'),
  'P0002', 'Complaint not found', 'another complainant cannot write in the thread');
SELECT throws_ok(pg_temp.as_user('worker_b', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'PRIVATE', 'Hi'),
  'P0002', 'Complaint not found', 'nor can another institution''s worker');
INSERT INTO m SELECT pg_temp.post('manager_a', 'INTERNAL', 'Parts ordered from the store');
INSERT INTO m SELECT pg_temp.post('worker_a', 'PRIVATE', 'Coming at 3 pm');
INSERT INTO m SELECT pg_temp.post('reviewer_a', 'PRIVATE', 'Thanks for reporting');
SELECT pass('Management, the assigned worker and the reviewer can all write');


-- complaint_thread: who sees what (FR-COM-02, FR-COM-05, BR-07)
SELECT ok(NOT EXISTS (SELECT 1 FROM pg_temp.thread_as('student_a') t WHERE t LIKE 'INTERNAL:%'),
  'the complainant does not see internal notes');
SELECT ok(EXISTS (SELECT 1 FROM pg_temp.thread_as('worker_a') t WHERE t = 'INTERNAL:Manager Alpha:Parts ordered from the store'),
  'staff with access see internal notes');
SELECT is(pg_temp.value_as('student_a', 'SELECT count(*) FROM comment WHERE thread = ''INTERNAL'''), '0',
  'row-level security hides internal notes from complainants, not just the function');
SELECT ok(EXISTS (SELECT 1 FROM pg_temp.thread_as('student_a') t WHERE t = 'PRIVATE:Worker Alpha:Coming at 3 pm'),
  'the complainant sees the names of the staff who write');
SELECT ok(EXISTS (SELECT 1 FROM pg_temp.thread_as('manager_a') t WHERE t = 'PRIVATE:Complainant:Is anyone coming today?'),
  'on an anonymous complaint Management sees "Complainant"');
SELECT ok(EXISTS (SELECT 1 FROM pg_temp.thread_as('worker_a') t WHERE t = 'PRIVATE:Complainant:Is anyone coming today?'),
  'and so does the worker');
SELECT ok(EXISTS (SELECT 1 FROM pg_temp.thread_as('reviewer_a') t WHERE t = 'PRIVATE:Student Alpha:Is anyone coming today?'),
  'the Complaint Authority sees who it is (BR-07)');
SELECT is(pg_temp.value_as('manager_a', format('SELECT coalesce(complainant_name, %L) FROM v_complaint_overview WHERE complaint_id = %s',
                                               '-', pg_temp.cmp('TUA-2026-000001'))), '-',
  'the overview hides an anonymous complainant from Management');
SELECT is(pg_temp.value_as('reviewer_a', format('SELECT complainant_name FROM v_complaint_overview WHERE complaint_id = %s',
                                                pg_temp.cmp('TUA-2026-000001'))), 'Student Alpha',
  'but not from the Complaint Authority');
SELECT is(pg_temp.value_as('student_x', format('SELECT count(*) FROM comment WHERE complaint_id = %s', pg_temp.cmp('TUA-2026-000001'))),
  '0', 'other complainants read none of the thread');
SELECT throws_ok(format('SELECT * FROM pg_temp.thread_as(%L)', 'student_x'),
  'P0002', 'Complaint not found', 'nor can they open it');
SELECT is(pg_temp.value_as('student_a', format('SELECT (user_label(%s)).full_name', pg_temp.usr('student_x'))), NULL,
  'a complainant never learns another complainant''s name');


-- edit_comment (FR-COM-04)
SELECT pg_temp.exec_as('student_a', format('CALL edit_comment(%s, %L)', (SELECT question FROM m LIMIT 1), 'Is anyone coming today, please?'));
SELECT results_eq(format('SELECT body, edited_at IS NOT NULL FROM comment WHERE comment_id = %s', (SELECT question FROM m LIMIT 1)),
  $$VALUES ('Is anyone coming today, please?', true)$$, 'the author can edit within 5 minutes');
SELECT is((SELECT details ->> 'previous_body' FROM action_log WHERE details ->> 'edited' = 'true'
              AND (details ->> 'comment_id')::bigint = (SELECT question FROM m LIMIT 1)), 'Is anyone coming today?',
  'the earlier text is kept in the log');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL edit_comment(%s, %L)', (SELECT question FROM m LIMIT 1)::text, 'x'),
  '42501', NULL, 'only the author can edit');
UPDATE comment SET created_at = now() - interval '6 minutes' WHERE comment_id = (SELECT question FROM m LIMIT 1);
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL edit_comment(%s, %L)', (SELECT question FROM m LIMIT 1)::text, 'x'),
  '55000', 'A message can only be edited within 5 minutes', 'after 5 minutes a message is final');


-- Files on messages (FR-COM-04: at most 3; voice only on the complaint)
CREATE TEMP TABLE photo AS SELECT pg_temp.post('worker_a', 'PRIVATE', 'Before and after') AS id;
SELECT pg_temp.attach('worker_a', (SELECT id FROM photo)) FROM generate_series(1, 3);
SELECT throws_ok(format('SELECT pg_temp.attach(%L, %s)', 'worker_a', (SELECT id FROM photo)),
  '22023', 'A message can carry at most 3 files', 'a message carries at most 3 files');
SELECT throws_ok(format('SELECT pg_temp.attach(%L, %s, %L)', 'worker_a', (SELECT id FROM photo), 'VOICE'),
  '22023', 'A voice message can only be added to the complaint itself', 'voice messages are not attached to messages');
SELECT throws_ok(format('SELECT pg_temp.attach(%L, %s)', 'manager_a', (SELECT id FROM photo)),
  '42501', NULL, 'only the author attaches files to a message');
CREATE TEMP TABLE note AS SELECT pg_temp.post('manager_a', 'INTERNAL', 'Invoice attached') AS id;
SELECT pg_temp.attach('manager_a', (SELECT id FROM note));
SELECT is(pg_temp.value_as('student_a', 'SELECT count(*) FROM attachment WHERE comment_id IS NOT NULL'), '3',
  'files on internal notes are hidden from the complainant');
SELECT throws_ok(format($$INSERT INTO attachment (institution_id, complaint_id, comment_id, uploader_id, kind, file_name,
                            mime_type, size_bytes, storage_key, sha256)
                   VALUES (%s, %s, %s, %s, 'IMAGE', 'x.jpg', 'image/jpeg', 1, 'k', repeat('a', 64))$$,
                  pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000002'), (SELECT id FROM note), pg_temp.usr('manager_a')),
  '23503', NULL, 'a file stays on the complaint of its message (fk_attachment_comment)');


-- Amendments (FR-SUB-11, BR-02)
SELECT throws_ok(pg_temp.as_user('student_a', 'SELECT add_amendment(%s, %L)', pg_temp.cmp('TUA-2026-000002')::text, 'More detail'),
  '55000', 'Until review starts, edit the complaint instead', 'before review the complaint is edited, not amended');
CREATE TEMP TABLE amendment AS
  SELECT pg_temp.value_as('student_a', format('SELECT add_amendment(%s, %L)', pg_temp.cmp('TUA-2026-000001'),
                                              'It also makes a grinding noise'))::bigint AS id;
SELECT results_eq(format('SELECT thread::text, body FROM comment WHERE comment_id = %s', (SELECT id FROM amendment)),
  $$VALUES ('AMENDMENT', 'It also makes a grinding noise')$$, 'after review starts the complainant adds an amendment');
SELECT is((SELECT count(*)::int FROM action_log WHERE action_type = 'AMENDED'
              AND complaint_id = pg_temp.cmp('TUA-2026-000001')), 1, 'amendments are logged');
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL edit_comment(%s, %L)', (SELECT id FROM amendment)::text, 'x'),
  '55000', 'Amendments cannot be changed', 'amendments cannot be edited');
SELECT throws_ok(pg_temp.as_user('manager_a', 'SELECT add_amendment(%s, %L)', pg_temp.cmp('TUA-2026-000001')::text, 'x'),
  '42501', NULL, 'only the complainant amends');
SELECT pg_temp.attach('student_a', (SELECT id FROM amendment)) FROM generate_series(1, 3);
INSERT INTO amendment
  SELECT pg_temp.value_as('student_a', format('SELECT add_amendment(%s, %L)', pg_temp.cmp('TUA-2026-000001'), 'Photos'))::bigint;
SELECT pg_temp.attach('student_a', (SELECT max(id) FROM amendment)) FROM generate_series(1, 2);
SELECT throws_ok(format('SELECT pg_temp.attach(%L, %s)', 'student_a', (SELECT max(id) FROM amendment)),
  '22023', 'Amendments can add at most 5 files in all', 'amendments add at most 5 files in all');

-- Closed to messages once withdrawn
UPDATE complaint SET status = 'WITHDRAWN' WHERE public_ref = 'TUA-2026-000002';
SELECT throws_ok(pg_temp.as_user('student_a', 'SELECT add_comment(%s, %L, %L)', pg_temp.cmp('TUA-2026-000002')::text, 'PRIVATE', 'Hi'),
  '55000', 'This complaint is closed to new messages', 'a withdrawn complaint takes no messages');

SELECT * FROM finish();
ROLLBACK;
