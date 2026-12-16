-- Threaded public comments (0037; FR-PUB-05): add_public_comment with a
-- parent, public_comments returning it.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(9);
SET CONSTRAINTS ALL IMMEDIATE;

UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;

SET LOCAL session_replication_role = replica;
CREATE FUNCTION pg_temp.add(p_ref text) RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         status, visibility, responsible_user_id, receipt_hash)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', 'Electrical'),
          pg_temp.dept('TUA', 'Facilities'), 'Lights out in hall ' || right(p_ref, 1),
          'The corridor lights have been off for two days.',
          'APPROVED', 'PUBLIC', pg_temp.usr('manager_a'), repeat('0', 64))
  RETURNING complaint_id
$$;
CREATE TEMP TABLE k AS SELECT pg_temp.add('TUA-2026-000501') AS one, pg_temp.add('TUA-2026-000502') AS two;
SET LOCAL session_replication_role = DEFAULT;

CREATE FUNCTION pg_temp.comment(p_username text, p_complaint bigint, p_body text, p_parent bigint DEFAULT NULL)
RETURNS bigint LANGUAGE sql AS $$
  SELECT pg_temp.value_as(p_username, format('SELECT add_public_comment(%s, %L, %s)', p_complaint, p_body,
                                             coalesce(p_parent::text, 'NULL')))::bigint
$$;

CREATE TEMP TABLE m AS SELECT pg_temp.comment('manager_a', (SELECT one FROM k), 'We have ordered new tubes') AS top;
ALTER TABLE m ADD COLUMN reply bigint;
UPDATE m SET reply = pg_temp.comment('student_a', (SELECT one FROM k), 'Thank you', (SELECT top FROM m));

SELECT is((SELECT parent_comment_id FROM comment WHERE comment_id = (SELECT reply FROM m)), (SELECT top FROM m),
  'a member replies to a public comment');
SELECT is(pg_temp.value_as('manager_a', format('SELECT string_agg(coalesce(parent_comment_id::text, %L), %L) FROM public_comments(%s)',
                                                '-', ',', (SELECT one FROM k))),
  '-,' || (SELECT top FROM m), 'public_comments returns the comment each one replies to');
SELECT is((SELECT (details->>'parent_comment_id')::bigint FROM action_log
           WHERE action_type = 'COMMENTED' AND (details->>'comment_id')::bigint = (SELECT reply FROM m)),
  (SELECT top FROM m), 'the reply is logged with the comment it answers');
SELECT lives_ok(format('SELECT pg_temp.comment(%L, %s, %L, %s)', 'student_a', (SELECT one FROM k), 'Any date yet?', (SELECT reply FROM m)),
  'replies can be nested');

SELECT throws_ok(format('SELECT pg_temp.comment(%L, %s, %L, %s)', 'manager_a', (SELECT two FROM k), 'Wrong place', (SELECT top FROM m)),
  'P0002', 'The comment you are replying to is not available', 'not to a comment of another complaint');
SELECT throws_ok(format('SELECT pg_temp.comment(%L, %s, %L, %s)', 'manager_a', (SELECT one FROM k), 'Hello', 999999999),
  'P0002', NULL, 'not to a comment that does not exist');

UPDATE comment SET is_hidden = true, hidden_reason = 'Off topic' WHERE comment_id = (SELECT top FROM m);
SELECT throws_ok(format('SELECT pg_temp.comment(%L, %s, %L, %s)', 'manager_a', (SELECT one FROM k), 'Hello', (SELECT top FROM m)),
  'P0002', NULL, 'not to a hidden comment');

SELECT throws_ok(format('INSERT INTO comment (institution_id, complaint_id, author_id, thread, body, parent_comment_id)
                         VALUES (%s, %s, %s, %L, %L, %s)',
                        pg_temp.inst('TUA'), (SELECT one FROM k), pg_temp.usr('manager_a'), 'INTERNAL', 'Note', (SELECT top FROM m)),
  '23514', NULL, 'only public comments are threaded (ck_comment_parent)');
-- The reply still counts on the card although its parent is hidden.
SELECT is(pg_temp.value_as('student_a', format('SELECT comment_count::text FROM v_public_feed WHERE complaint_id = %s', (SELECT one FROM k))),
  '2', 'replies to a hidden comment stay visible');

SELECT * FROM finish();
ROLLBACK;
