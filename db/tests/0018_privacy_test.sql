-- Privacy in the rows themselves (S3-05; FR-PRV-01/02, FR-PUB-01/08, BR-07, BR-10).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(23);
SET CONSTRAINTS ALL IMMEDIATE;

INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), 'Library', 'ADMINISTRATIVE');
INSERT INTO app_user (institution_id, department_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), NULL, 'student_a2', 'Student Two', 'student_a2@tua.edu', 'COMPLAINANT'),
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Library'), 'manager_lib', 'Library Manager', 'manager_lib@tua.edu', 'MANAGEMENT'),
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Facilities'), 'worker_a2', 'Worker Two', 'worker_a2@tua.edu', 'WORKER'),
  (pg_temp.inst('TUA'), NULL, 'reviewer_s', 'Sensitive Reviewer', 'reviewer_s@tua.edu', 'AUTHORITY');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;
UPDATE app_user SET is_sensitive_reviewer = true WHERE username = 'reviewer_s';

-- Five complaints of student_a, all routed to Facilities (inserted
-- directly; the status guard is off for the setup).
SET LOCAL session_replication_role = replica;
CREATE FUNCTION pg_temp.add(p_ref text, p_status complaint_status, p_visibility complaint_visibility,
                            p_category text DEFAULT 'Electrical') RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         status, visibility, responsible_user_id, receipt_hash)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', p_category),
          pg_temp.dept('TUA', 'Facilities'), 'Broken window in hall 2', 'The window by the stairs in hall 2 is broken.',
          p_status, p_visibility, pg_temp.usr('manager_a'), repeat('0', 64))
  RETURNING complaint_id
$$;
CREATE TEMP TABLE k AS SELECT
  pg_temp.add('TUA-2026-000301', 'APPROVED', 'PUBLIC') AS pub,
  pg_temp.add('TUA-2026-000302', 'APPROVED', 'PRIVATE') AS priv,
  pg_temp.add('TUA-2026-000303', 'SUBMITTED', 'PUBLIC') AS unverified,
  pg_temp.add('TUA-2026-000304', 'APPROVED', 'PUBLIC', 'Harassment') AS sensitive,
  pg_temp.add('TUA-2026-000305', 'ASSIGNED', 'PRIVATE') AS assigned;
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
VALUES (pg_temp.inst('TUA'), (SELECT assigned FROM k), pg_temp.usr('worker_a'), pg_temp.usr('manager_a'), 'Fix', 'MEDIUM');
INSERT INTO comment (institution_id, complaint_id, author_id, thread, body) VALUES
  (pg_temp.inst('TUA'), (SELECT pub FROM k), pg_temp.usr('student_a2'), 'PUBLIC', 'Same in hall 3'),
  (pg_temp.inst('TUA'), (SELECT pub FROM k), pg_temp.usr('manager_a'), 'PRIVATE', 'Which window exactly?'),
  (pg_temp.inst('TUA'), (SELECT pub FROM k), pg_temp.usr('manager_a'), 'INTERNAL', 'Glass is on order');
INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
SELECT institution_id, complaint_id, 1, title, description, category_id FROM complaint WHERE complaint_id = (SELECT pub FROM k);
INSERT INTO attachment (institution_id, complaint_id, uploader_id, kind, file_name, mime_type, size_bytes, storage_key, sha256)
VALUES (pg_temp.inst('TUA'), (SELECT pub FROM k), pg_temp.usr('student_a'), 'IMAGE', 'window.jpg', 'image/jpeg', 1000, 'k/window', repeat('0', 64));
SET LOCAL session_replication_role = DEFAULT;

CREATE FUNCTION pg_temp.sees(p_username text) RETURNS SETOF text LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.set_context(p_username);
  SET LOCAL ROLE clearissue_app;
  RETURN QUERY SELECT public_ref::text FROM complaint WHERE public_ref LIKE 'TUA-2026-0003%' ORDER BY public_ref;
  RESET ROLE;
END;
$$;
CREATE FUNCTION pg_temp.count_as(p_username text, p_sql text) RETURNS int LANGUAGE sql AS
  $$ SELECT pg_temp.value_as(p_username, p_sql)::int $$;


-- Complaint rows (FR-PRV-01, FR-PUB-01/08)
SELECT results_eq($$SELECT * FROM pg_temp.sees('student_a')$$,
  $$VALUES ('TUA-2026-000301'), ('TUA-2026-000302'), ('TUA-2026-000303'), ('TUA-2026-000304'), ('TUA-2026-000305')$$,
  'the complainant sees all of their own');
SELECT results_eq($$SELECT * FROM pg_temp.sees('student_a2')$$, $$VALUES ('TUA-2026-000301')$$,
  'another member sees only the public, verified, non-sensitive one');
SELECT results_eq($$SELECT * FROM pg_temp.sees('manager_lib')$$, $$VALUES ('TUA-2026-000301')$$,
  'Management of another department: the same');
SELECT results_eq($$SELECT * FROM pg_temp.sees('manager_a')$$,
  $$VALUES ('TUA-2026-000301'), ('TUA-2026-000302'), ('TUA-2026-000303'), ('TUA-2026-000304'), ('TUA-2026-000305')$$,
  'Management sees everything routed to their department');
SELECT results_eq($$SELECT * FROM pg_temp.sees('worker_a')$$, $$VALUES ('TUA-2026-000301'), ('TUA-2026-000305')$$,
  'a worker sees their own orders'' complaints, and the feed');
SELECT results_eq($$SELECT * FROM pg_temp.sees('worker_a2')$$, $$VALUES ('TUA-2026-000301')$$,
  'another worker only the feed (BR-10)');
SELECT results_eq($$SELECT * FROM pg_temp.sees('reviewer_a')$$,
  $$VALUES ('TUA-2026-000301'), ('TUA-2026-000302'), ('TUA-2026-000303'), ('TUA-2026-000305')$$,
  'a reviewer sees all but the sensitive one');
SELECT results_eq($$SELECT * FROM pg_temp.sees('reviewer_s')$$,
  $$VALUES ('TUA-2026-000301'), ('TUA-2026-000302'), ('TUA-2026-000303'), ('TUA-2026-000304'), ('TUA-2026-000305')$$,
  'a sensitive-case reviewer sees it too (BR-10)');
SELECT results_eq($$SELECT * FROM pg_temp.sees('admin_a')$$, $$VALUES ('TUA-2026-000301')$$,
  'the Institution Admin sees only the feed');
SELECT is(pg_temp.count_as('student_b', 'SELECT count(*) FROM complaint'), 0, 'another institution sees nothing');

-- What hangs off a visible public complaint
SELECT results_eq(format('SELECT pg_temp.value_as(%L, %L)', 'student_a2',
                         format('SELECT string_agg(thread::text, %L ORDER BY comment_id) FROM comment WHERE complaint_id = %s', ',', (SELECT pub FROM k))),
  $$VALUES ('PUBLIC')$$, 'a member sees the public comments only');
SELECT results_eq(format('SELECT pg_temp.value_as(%L, %L)', 'student_a',
                         format('SELECT string_agg(thread::text, %L ORDER BY comment_id) FROM comment WHERE complaint_id = %s', ',', (SELECT pub FROM k))),
  $$VALUES ('PUBLIC,PRIVATE')$$, 'the complainant also the private thread, never internal notes');
SELECT results_eq(format('SELECT pg_temp.value_as(%L, %L)', 'manager_a',
                         format('SELECT count(*) FROM comment WHERE complaint_id = %s', (SELECT pub FROM k))),
  $$VALUES ('3')$$, 'staff in scope see all three');
SELECT is(pg_temp.count_as('student_a2', format('SELECT count(*) FROM attachment WHERE complaint_id = %s', (SELECT pub FROM k))), 1,
  'a member sees the complaint''s photo (FR-PUB-02)');
SELECT is(pg_temp.count_as('student_a2', format('SELECT count(*) FROM complaint_revision WHERE complaint_id = %s', (SELECT pub FROM k))), 0,
  'but not its revisions');
SELECT is(pg_temp.count_as('student_a2', format('SELECT count(*) FROM action_log WHERE complaint_id = %s', (SELECT pub FROM k))), 0,
  'nor its log');
SELECT is(pg_temp.count_as('manager_lib', format('SELECT count(*) FROM work_order WHERE complaint_id = %s', (SELECT assigned FROM k))), 0,
  'nor anyone''s work orders out of scope');

-- The working routines still refuse the feed's readers
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a2',
                        format('SELECT add_comment(%s, %L, %L)', (SELECT pub FROM k), 'PRIVATE', 'Hello')),
  'P0002', NULL, 'seeing a public complaint is not working on it');
SELECT is(pg_temp.count_as('manager_lib', 'SELECT count(*) FROM v_complaint_overview'), 0,
  'and the staff screens list only complaints in scope');
SELECT pg_temp.exec_as('student_a2', format('UPDATE complaint SET title = %L WHERE complaint_id = %s', 'Changed by someone else', (SELECT pub FROM k)));
SELECT is((SELECT title::text FROM complaint WHERE complaint_id = (SELECT pub FROM k)), 'Broken window in hall 2',
  'a member cannot change a complaint they only see in the feed');

-- Log entries about no complaint
SELECT pg_temp.exec_as('manager_a', 'SELECT log_action(''ACCESS_DENIED'', NULL, ''{"path": "/x"}'')');
SELECT is(pg_temp.count_as('manager_a', 'SELECT count(*) FROM action_log WHERE complaint_id IS NULL'), 1,
  'a user reads their own entries that are about no complaint');
SELECT is(pg_temp.count_as('manager_lib', 'SELECT count(*) FROM action_log WHERE complaint_id IS NULL'), 0,
  'not other people''s');
SELECT is(pg_temp.count_as('admin_a', 'SELECT count(*) FROM action_log WHERE complaint_id IS NULL'), 1,
  'the Institution Admin reads them all');

SELECT * FROM finish();
ROLLBACK;
