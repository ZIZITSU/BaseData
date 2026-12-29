-- The public feed (S4-01; FR-PUB-01..08, BR-07).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(45);
SET CONSTRAINTS ALL IMMEDIATE;

INSERT INTO app_user (institution_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), 'student_a2', 'Student Two', 'student_a2@tua.edu', 'COMPLAINANT'),
  (pg_temp.inst('TUA'), 'student_a3', 'Student Three', 'student_a3@tua.edu', 'COMPLAINANT');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;

SET LOCAL session_replication_role = replica;
CREATE FUNCTION pg_temp.add(p_ref text, p_status complaint_status, p_visibility complaint_visibility,
                            p_anonymous boolean DEFAULT false, p_category text DEFAULT 'Electrical') RETURNS bigint
LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         status, visibility, is_anonymous, responsible_user_id, receipt_hash, created_at, resolved_at)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', p_category),
          pg_temp.dept('TUA', 'Facilities'), 'Broken window in hall ' || right(p_ref, 1),
          'The window by the stairs is broken and lets the rain in.',
          p_status, p_visibility, p_anonymous, pg_temp.usr('manager_a'), repeat('0', 64),
          now() - (right(p_ref, 1)::int * interval '1 hour'),
          CASE WHEN p_status = 'RESOLVED' THEN now() END)
  RETURNING complaint_id
$$;
CREATE TEMP TABLE k AS SELECT
  pg_temp.add('TUA-2026-000401', 'APPROVED', 'PUBLIC') AS pub,
  pg_temp.add('TUA-2026-000402', 'RESOLVED', 'PUBLIC', true) AS anon,
  pg_temp.add('TUA-2026-000403', 'APPROVED', 'PRIVATE') AS priv,
  pg_temp.add('TUA-2026-000404', 'SUBMITTED', 'PUBLIC') AS unverified,
  pg_temp.add('TUA-2026-000405', 'APPROVED', 'PUBLIC', false, 'Harassment') AS sensitive;
INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type, prev_status, new_status, prev_hash, entry_hash)
SELECT pg_temp.inst('TUA'), (SELECT pub FROM k), u, r::user_role, a::action_type, p::complaint_status, n::complaint_status, repeat('0', 64), repeat('0', 64)
FROM (VALUES (pg_temp.usr('student_a'), 'COMPLAINANT', 'SUBMITTED', NULL, 'SUBMITTED'),
             (pg_temp.usr('reviewer_a'), 'AUTHORITY', 'CLAIMED', 'SUBMITTED', 'UNDER_REVIEW'),
             (pg_temp.usr('reviewer_a'), 'AUTHORITY', 'APPROVED', 'UNDER_REVIEW', 'APPROVED')) v(u, r, a, p, n);
SET LOCAL session_replication_role = DEFAULT;

CREATE FUNCTION pg_temp.feed(p_username text) RETURNS SETOF text LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.set_context(p_username);
  SET LOCAL ROLE clearissue_app;
  RETURN QUERY SELECT public_ref::text FROM v_public_feed ORDER BY created_at DESC;
  RESET ROLE;
END;
$$;
CREATE FUNCTION pg_temp.card(p_username text, p_column text, p_id bigint) RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.value_as(p_username, format('SELECT %I::text FROM v_public_feed WHERE complaint_id = %s', p_column, p_id))
$$;


-- The feed (FR-PUB-01/03/08)
SELECT results_eq($$SELECT * FROM pg_temp.feed('student_a2')$$, $$VALUES ('TUA-2026-000401'), ('TUA-2026-000402')$$,
  'members see public, verified, non-sensitive complaints, newest first');
SELECT results_eq($$SELECT * FROM pg_temp.feed('manager_a')$$, $$VALUES ('TUA-2026-000401'), ('TUA-2026-000402')$$,
  'staff see the same feed, not their private work');
SELECT is((SELECT count(*)::int FROM pg_temp.feed('student_b')), 0, 'another institution sees nothing');
SELECT is(pg_temp.card('student_a2', 'author_name', (SELECT pub FROM k)), 'Student Alpha', 'the author is named');
SELECT is(pg_temp.card('student_a2', 'author_name', (SELECT anon FROM k)), NULL, 'unless anonymous (FR-PUB-03)');
SELECT is(pg_temp.card('student_a2', 'display_status', (SELECT anon FROM k)), 'RESOLVED', 'display status for the card');
SELECT is(pg_temp.value_as('student_a2', format('SELECT public_author_name(%s)', (SELECT priv FROM k))), NULL,
  'public_author_name answers only for feed complaints');

-- Upvotes (FR-PUB-04)
SELECT lives_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a2', format('CALL upvote_complaint(%s)', (SELECT pub FROM k))),
  'a member upvotes');
SELECT is((SELECT upvote_count FROM complaint WHERE complaint_id = (SELECT pub FROM k)), 1, 'trg_upvote_count counts it');
SELECT is(pg_temp.card('student_a2', 'has_upvoted', (SELECT pub FROM k)), 'true', 'the card shows it');
INSERT INTO upvote (institution_id, complaint_id, user_id)
SELECT pg_temp.inst('TUA'), (SELECT anon FROM k), pg_temp.usr(u) FROM unnest(ARRAY['student_a2', 'student_a3']) u;
SELECT is((SELECT upvote_count FROM complaint WHERE complaint_id = (SELECT anon FROM k)), 2,
  'one statement inserting two upvotes: the statement trigger counts both');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a2', format('CALL upvote_complaint(%s)', (SELECT pub FROM k))),
  '55000', 'You have already upvoted this complaint', 'once only');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a', format('CALL upvote_complaint(%s)', (SELECT pub FROM k))),
  '55000', 'You cannot upvote your own complaint', 'never your own');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a2', format('CALL upvote_complaint(%s)', (SELECT priv FROM k))),
  'P0002', NULL, 'a private complaint cannot be upvoted');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a2', format('CALL upvote_complaint(%s)', (SELECT sensitive FROM k))),
  'P0002', NULL, 'nor a sensitive one');
UPDATE institution SET upvote_threshold = 2 WHERE institution_id = pg_temp.inst('TUA');
SELECT pg_temp.exec_as('student_a3', format('CALL upvote_complaint(%s)', (SELECT pub FROM k)));
SELECT is(pg_temp.value_as('manager_a', format('SELECT is_trending::text FROM v_complaint_overview WHERE complaint_id = %s', (SELECT pub FROM k))),
  'true', 'at the threshold, the complaint is highlighted to staff');
SELECT is(pg_temp.value_as('manager_a', format('SELECT count(*) FROM action_log WHERE complaint_id = %s AND action_type = %L', (SELECT pub FROM k), 'UPVOTED')),
  '2', 'upvotes are logged');

-- Vote switching and private downvote totals.
SELECT lives_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a2',
  format('CALL set_complaint_vote(%s, -1)', (SELECT pub FROM k))), 'switch to downvote');
SELECT is(pg_temp.card('student_a3', 'upvote_count', (SELECT pub FROM k)), '1',
  'trg_update_upvote_count removes the switched upvote');
SELECT is(pg_temp.card('student_a2', 'has_downvoted', (SELECT pub FROM k)), 'true', 'voter sees their own selection');
SELECT is(pg_temp.card('student_a2', 'downvote_count', (SELECT pub FROM k)), NULL, 'member cannot see the count');
SELECT is(pg_temp.card('student_a', 'downvote_count', (SELECT pub FROM k)), '1', 'owner can see the count');
SELECT is(pg_temp.card('admin_a', 'downvote_count', (SELECT pub FROM k)), '1', 'institution admin can see the count');
SELECT is(pg_temp.value_as('student_b', format('SELECT public_downvote_count(%s)', (SELECT pub FROM k))),
  NULL, 'another institution cannot read the aggregate directly');
SELECT pg_temp.exec_as('student_a2', format('CALL set_complaint_vote(%s, 0)', (SELECT pub FROM k)));
SELECT is(pg_temp.card('student_a', 'downvote_count', (SELECT pub FROM k)), '0', 'clearing removes the downvote');

-- Public comments (FR-PUB-05)
CREATE TEMP TABLE m AS SELECT pg_temp.value_as('student_a2', format('SELECT add_public_comment(%s, %L)', (SELECT pub FROM k), '  Same in hall 3  '))::bigint AS id;
SELECT is((SELECT body FROM comment WHERE comment_id = (SELECT id FROM m)), 'Same in hall 3', 'a member comments (trimmed)');
SELECT is(pg_temp.card('student_a3', 'comment_count', (SELECT pub FROM k)), '1', 'the card counts it');
SELECT is(pg_temp.value_as('student_a3', format('SELECT author_name FROM public_comments(%s)', (SELECT pub FROM k))), 'Student Two',
  'comments show their author');
SELECT is((SELECT count(*)::int FROM notification WHERE user_id = pg_temp.usr('student_a') AND message LIKE '%public comment%'), 1,
  'the complainant is notified');
SELECT throws_ok(format('SELECT pg_temp.value_as(%L, %L)', 'student_a2', format('SELECT add_public_comment(%s, %L)', (SELECT pub FROM k), repeat('x', 1001))),
  '22023', NULL, 'at most 1,000 characters');
SELECT throws_ok(format('SELECT pg_temp.value_as(%L, %L)', 'student_a2', format('SELECT add_public_comment(%s, %L)', (SELECT unverified FROM k), 'Hello')),
  'P0002', NULL, 'not on an unverified complaint');

-- Abuse reports and moderation (FR-PUB-05/06)
CREATE TEMP TABLE r AS SELECT
  pg_temp.value_as('student_a3', format('SELECT report_abuse(%s, %s, %L)', (SELECT pub FROM k), (SELECT id FROM m), 'Rude')) ::bigint AS comment_report,
  pg_temp.value_as('student_a2', format('SELECT report_abuse(%s, NULL, %L)', (SELECT anon FROM k), 'Names a person')) ::bigint AS complaint_report;
SELECT throws_ok(format('SELECT pg_temp.value_as(%L, %L)', 'student_a3', format('SELECT report_abuse(%s, %s, %L)', (SELECT pub FROM k), (SELECT id FROM m), 'Again')),
  '55000', 'You have already reported this', 'a member reports something once');
SELECT is(pg_temp.value_as('student_a2', 'SELECT count(*) FROM abuse_report'), '1', 'reporters see their own reports');
SELECT is(pg_temp.value_as('reviewer_a', 'SELECT count(*) FROM abuse_report'), '2', 'the Authority sees them all');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'manager_a', format('CALL resolve_abuse_report(%s, %L, %L)', (SELECT comment_report FROM r), 'HIDE', 'Rude')),
  '42501', NULL, 'only the Authority moderates');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL resolve_abuse_report(%s, %L, %L)', (SELECT comment_report FROM r), 'HIDE', '')),
  '22023', NULL, 'with a reason');
SELECT lives_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL resolve_abuse_report(%s, %L, %L)', (SELECT comment_report FROM r), 'HIDE', 'Insulting')),
  'the Authority hides the comment');
SELECT results_eq(format('SELECT is_hidden, hidden_reason::text FROM comment WHERE comment_id = %s', (SELECT id FROM m)),
  $$VALUES (true, 'Insulting')$$, 'it is kept, hidden, with the reason');
SELECT is(pg_temp.card('student_a3', 'comment_count', (SELECT pub FROM k)), '0', 'and leaves the card''s count');
SELECT is(pg_temp.value_as('student_a3', format('SELECT count(*) FROM public_comments(%s)', (SELECT pub FROM k))), '0',
  'members no longer see it');
SELECT is(pg_temp.value_as('reviewer_a', format('SELECT hidden_reason FROM public_comments(%s)', (SELECT pub FROM k))), 'Insulting',
  'the Authority sees it marked, with the reason');
SELECT lives_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL resolve_abuse_report(%s, %L, %L)', (SELECT complaint_report FROM r), 'PRIVATE', 'Names a staff member')),
  'the Authority makes a reported complaint private');
SELECT results_eq($$SELECT * FROM pg_temp.feed('student_a2')$$, $$VALUES ('TUA-2026-000401')$$, 'it leaves the feed');
SELECT results_eq('SELECT status::text FROM abuse_report ORDER BY report_id', $$VALUES ('ACTIONED'), ('ACTIONED')$$,
  'both reports are closed');

-- public_timeline (FR-PUB-02)
SELECT results_eq(format('SELECT pg_temp.value_as(%L, %L)', 'student_a2',
                         format('SELECT string_agg(new_status::text, %L) FROM public_timeline(%s)', ',', (SELECT pub FROM k))),
  $$VALUES ('SUBMITTED,APPROVED')$$, 'the public timeline shows status changes, not the review steps');

SELECT * FROM finish();
ROLLBACK;
