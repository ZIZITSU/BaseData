-- The complaint lifecycle (S3-01; FR-SLA-01/03, FR-RES-01..04, BR-04,
-- BR-05, BR-09, BR-11, BR-12). Run as the API role.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(57);

INSERT INTO app_user (institution_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), 'reviewer_a2', 'Reviewer Second', 'reviewer_a2@tua.edu', 'AUTHORITY');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;

-- A complaint routed to Facilities in a given status (inserted directly:
-- the status guard checks changes, not new rows).
CREATE FUNCTION pg_temp.routed(p_ref text, p_status complaint_status, p_resolved interval DEFAULT NULL)
RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         status, responsible_user_id, receipt_hash, resolved_at, resolution_summary)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', 'Electrical'),
          pg_temp.dept('TUA', 'Facilities'), 'Socket sparks in the lab',
          'The socket next to the window sparks whenever something is plugged in.', p_status,
          pg_temp.usr('manager_a'), repeat('0', 64), now() - p_resolved,
          CASE WHEN p_resolved IS NOT NULL THEN 'Fixed' END)
  RETURNING complaint_id
$$;

CREATE FUNCTION pg_temp.as_user(p_username text, p_sql text, VARIADIC p_args text[]) RETURNS text
LANGUAGE sql AS $$ SELECT format('SELECT pg_temp.exec_as(%L, %L)', p_username, format(p_sql, VARIADIC p_args)) $$;

CREATE FUNCTION pg_temp.status_of(p_id bigint) RETURNS text LANGUAGE sql AS
  $$ SELECT status::text FROM complaint WHERE complaint_id = p_id $$;


-- can_transition and trg_status_guard (FR-SLA-01, SRS 4.2)
SELECT ok(can_transition('SUBMITTED', 'UNDER_REVIEW'), 'SUBMITTED may go to UNDER_REVIEW');
SELECT ok(can_transition('AWAITING_VERIFICATION', 'IN_PROGRESS'), 'a rejected fix goes back to IN_PROGRESS');
SELECT ok(can_transition('RESOLVED', 'APPROVED'), 'a reopen goes back to APPROVED');
SELECT ok(NOT can_transition('SUBMITTED', 'RESOLVED'), 'SUBMITTED cannot jump to RESOLVED');
SELECT ok(NOT can_transition('CLOSED', 'APPROVED'), 'CLOSED is final');
SELECT ok(NOT can_transition('WITHDRAWN', 'SUBMITTED'), 'WITHDRAWN is final');
SELECT is((SELECT count(*)::int FROM unnest(enum_range(NULL::complaint_status)) f,
                                    unnest(enum_range(NULL::complaint_status)) t WHERE can_transition(f, t)),
  17, 'exactly the 17 moves of the state table are allowed');
SELECT throws_ok($$UPDATE complaint SET status = 'RESOLVED', resolved_at = now() WHERE public_ref = 'TUA-2026-000001'$$,
  '55000', 'A complaint cannot move from SUBMITTED to RESOLVED', 'the guard blocks a move not in the table, even for the owner');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'manager_a',
                        format('UPDATE complaint SET status = %L WHERE complaint_id = %s', 'CLOSED',
                               pg_temp.routed('TUA-2026-000100', 'IN_PROGRESS'))),
  '55000', 'A complaint cannot move from IN_PROGRESS to CLOSED', 'and for the API role');
CREATE TEMP TABLE closed AS SELECT pg_temp.routed('TUA-2026-000101', 'RESOLVED', interval '1 day') AS id;
UPDATE complaint SET status = 'CLOSED', closed_at = now() WHERE complaint_id = (SELECT id FROM closed);
SELECT throws_ok(format('UPDATE complaint SET title = %L WHERE complaint_id = %s', 'A changed title here', (SELECT id FROM closed)),
  '55000', 'A closed complaint is read-only', 'a CLOSED complaint is read-only');
SELECT lives_ok(format('UPDATE complaint SET upvote_count = 3 WHERE complaint_id = %s', (SELECT id FROM closed)),
  'its public-feed counters can still change');

CREATE TEMP TABLE returned AS SELECT pg_temp.routed('TUA-2026-000102', 'APPROVED') AS id;
SELECT throws_ok(pg_temp.as_user('reviewer_a', 'CALL return_misrouted_complaint(%s, %L)',
  (SELECT id FROM returned)::text, 'Wrong department'), '42501', NULL, 'only Management returns complaints');
SELECT lives_ok(pg_temp.as_user('manager_a', 'CALL return_misrouted_complaint(%s, %L)',
  (SELECT id FROM returned)::text, 'Wrong department'), 'Management returns an approved complaint');
SELECT results_eq(format('SELECT status::text, department_id IS NULL, review_due_at IS NOT NULL FROM complaint WHERE complaint_id = %s',
  (SELECT id FROM returned)), $$VALUES ('SUBMITTED', true, true)$$, 'routing is cleared and a review is due');
SELECT is((SELECT details->>'reason' FROM action_log WHERE complaint_id = (SELECT id FROM returned)
  AND action_type = 'ROUTING_RETURNED'), 'Wrong department', 'return reason is recorded');


-- resolve_complaint (FR-RES-01)
CREATE TEMP TABLE c AS SELECT
  pg_temp.routed('TUA-2026-000110', 'AWAITING_VERIFICATION') AS fixed,
  pg_temp.routed('TUA-2026-000111', 'AWAITING_VERIFICATION') AS rejected,
  pg_temp.routed('TUA-2026-000112', 'APPROVED') AS office,
  pg_temp.routed('TUA-2026-000113', 'IN_PROGRESS') AS working;
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority, status, completed_at)
SELECT pg_temp.inst('TUA'), id, pg_temp.usr('worker_a'), pg_temp.usr('manager_a'), 'Fix it', 'MEDIUM', 'DONE', now()
FROM (SELECT fixed AS id FROM c UNION ALL SELECT rejected FROM c) x;

SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, true, NULL)', (SELECT fixed FROM c)::text),
  '22023', 'Please write a resolution summary', 'accepting needs a resolution summary');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, true, %L)', (SELECT fixed FROM c)::text, repeat('x', 501)),
  '22023', 'Note exceeds maximum length of 500 characters', 'the summary is at most 500 characters');
SELECT throws_ok(pg_temp.as_user('reviewer_a', 'CALL resolve_complaint(%s, true, %L)', (SELECT fixed FROM c)::text, 'Done'),
  '42501', NULL, 'only Management resolves');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, true, %L)', (SELECT working FROM c)::text, 'Done'),
  '55000', NULL, 'work still in progress cannot be resolved');
SELECT lives_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, true, %L)', (SELECT fixed FROM c)::text, 'New socket fitted'),
  'Management accepts the fix');
SELECT results_eq(format('SELECT status::text, resolution_summary, resolved_at IS NOT NULL, responsible_user_id FROM complaint WHERE complaint_id = %s', (SELECT fixed FROM c)),
  format('VALUES (%L, %L, true, %s::bigint)', 'RESOLVED', 'New socket fitted', pg_temp.usr('manager_a')),
  'it is RESOLVED with the summary, and the manager is responsible');
SELECT results_eq(format('SELECT action_type::text, prev_status::text, new_status::text FROM action_log WHERE complaint_id = %s', (SELECT fixed FROM c)),
  $$VALUES ('RESOLVED', 'AWAITING_VERIFICATION', 'RESOLVED')$$, 'the resolution is logged');

SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, false, NULL)', (SELECT rejected FROM c)::text),
  '22023', 'Please say why the fix is not accepted', 'rejecting needs a reason');
SELECT lives_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, false, %L)', (SELECT rejected FROM c)::text, 'Still sparks'),
  'Management rejects the fix');
SELECT results_eq(format('SELECT c.status::text, c.responsible_user_id, w.status::text, w.completed_at IS NULL FROM complaint c JOIN work_order w USING (complaint_id) WHERE c.complaint_id = %s', (SELECT rejected FROM c)),
  format('VALUES (%L, %s::bigint, %L, true)', 'IN_PROGRESS', pg_temp.usr('worker_a'), 'IN_PROGRESS'),
  'the complaint and the same work order go back to IN_PROGRESS, the worker responsible');
SELECT is((SELECT body FROM comment WHERE complaint_id = (SELECT rejected FROM c)), 'Fix not accepted: Still sparks',
  'the worker reads the reason in the private thread');

SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, false, %L)', (SELECT office FROM c)::text, 'No'),
  '55000', 'Only a fix waiting for checking can be rejected', 'only a fix can be rejected');
SELECT lives_ok(pg_temp.as_user('manager_a', 'CALL resolve_complaint(%s, true, %L)', (SELECT office FROM c)::text, 'Handled by the office'),
  'an approved complaint can be resolved without field work');
UPDATE app_user SET role = 'MANAGEMENT', department_id = pg_temp.dept('TUA', 'Facilities') WHERE username = 'reviewer_a2';
UPDATE complaint SET complainant_id = pg_temp.usr('reviewer_a2') WHERE public_ref = 'TUA-2026-000113';
UPDATE complaint SET status = 'AWAITING_VERIFICATION' WHERE public_ref = 'TUA-2026-000113';
SELECT throws_ok(pg_temp.as_user('reviewer_a2', 'CALL resolve_complaint(%s, true, %L)', (SELECT working FROM c)::text, 'Done'),
  '42501', 'You cannot resolve your own complaint', 'nobody resolves their own complaint (BR-11)');
UPDATE app_user SET role = 'AUTHORITY', department_id = NULL WHERE username = 'reviewer_a2';


-- confirm_resolution (FR-RES-02/04)
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL confirm_resolution(%s)', (SELECT rejected FROM c)::text),
  '55000', NULL, 'only a resolved complaint can be confirmed');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL confirm_resolution(%s)', (SELECT fixed FROM c)::text),
  '42501', NULL, 'only the complainant confirms');
SELECT lives_ok(pg_temp.as_user('student_a', 'CALL confirm_resolution(%s)', (SELECT fixed FROM c)::text),
  'the complainant confirms');
SELECT is(pg_temp.status_of((SELECT fixed FROM c)), 'CLOSED', 'it is CLOSED');
SELECT ok((SELECT closed_at IS NOT NULL FROM complaint WHERE complaint_id = (SELECT fixed FROM c)), 'with closed_at');


-- reopen_complaint (FR-RES-03, BR-05)
CREATE TEMP TABLE r AS SELECT
  pg_temp.routed('TUA-2026-000120', 'RESOLVED', interval '2 days') AS recent,
  pg_temp.routed('TUA-2026-000121', 'RESOLVED', interval '8 days') AS old;
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL reopen_complaint(%s, NULL)', (SELECT recent FROM r)::text),
  '22023', 'Please say why you are reopening', 'reopening needs a reason');
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL reopen_complaint(%s, %L)', (SELECT old FROM r)::text, 'Broken again'),
  '55000', 'A complaint can be reopened only within 7 days of resolution. Please file a new complaint',
  'not more than 7 days after resolution');
SELECT lives_ok(pg_temp.as_user('student_a', 'CALL reopen_complaint(%s, %L)', (SELECT recent FROM r)::text, 'Broken again'),
  'the complainant reopens within 7 days');
SELECT results_eq(format('SELECT status::text, reopen_count::int, resolved_at IS NULL, resolution_summary IS NULL, responsible_user_id FROM complaint WHERE complaint_id = %s', (SELECT recent FROM r)),
  format('VALUES (%L, 1, true, true, %s::bigint)', 'APPROVED', pg_temp.usr('manager_a')),
  'it is APPROVED again, counted, with the department''s manager responsible');
SELECT is((SELECT details ->> 'reason' FROM action_log WHERE complaint_id = (SELECT recent FROM r) AND action_type = 'REOPENED'),
  'Broken again', 'the reopen and its reason are logged');
UPDATE complaint SET status = 'ASSIGNED' WHERE complaint_id = (SELECT recent FROM r);
UPDATE complaint SET status = 'IN_PROGRESS' WHERE complaint_id = (SELECT recent FROM r);
UPDATE complaint SET status = 'AWAITING_VERIFICATION' WHERE complaint_id = (SELECT recent FROM r);
UPDATE complaint SET status = 'RESOLVED', resolved_at = now(), reopen_count = 2 WHERE complaint_id = (SELECT recent FROM r);
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL reopen_complaint(%s, %L)', (SELECT recent FROM r)::text, 'Again'),
  '55000', 'This complaint has already been reopened twice. Please file a new complaint', 'the complainant reopens at most twice');
SELECT lives_ok(pg_temp.as_user('manager_a', 'CALL reopen_complaint(%s, %L)', (SELECT old FROM r)::text, 'Inspection failed'),
  'Management can reopen, also after 7 days');
SELECT is((SELECT reopen_count::int FROM complaint WHERE complaint_id = (SELECT old FROM r)), 0,
  'a reopen by Management does not use up the complainant''s two');
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL reopen_complaint(%s, %L)', (SELECT id FROM closed)::text, 'Again'),
  '55000', 'Only a resolved complaint can be reopened', 'a closed complaint cannot be reopened');


-- set_priority (BR-12)
CREATE TEMP TABLE p AS SELECT pg_temp.routed('TUA-2026-000130', 'APPROVED') AS id;
SELECT lives_ok(pg_temp.as_user('reviewer_a', 'CALL set_priority(%s, %L, NULL)', (SELECT id FROM p)::text, 'HIGH'),
  'a reviewer can raise the priority without a note');
SELECT throws_ok(pg_temp.as_user('reviewer_a', 'CALL set_priority(%s, %L, %L)', (SELECT id FROM p)::text, 'LOW', 'Not urgent'),
  '42501', 'Only Management can lower a priority', 'a reviewer cannot lower it');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL set_priority(%s, %L, NULL)', (SELECT id FROM p)::text, 'LOW'),
  '22023', 'Please say why the priority is lowered', 'lowering needs a note');
SELECT lives_ok(pg_temp.as_user('manager_a', 'CALL set_priority(%s, %L, %L)', (SELECT id FROM p)::text, 'LOW', 'Cosmetic only'),
  'Management lowers it with a note');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL set_priority(%s, %L, NULL)', (SELECT id FROM p)::text, 'LOW'),
  '22023', 'Choose a different priority', 'the same priority is refused');
SELECT results_eq(format('SELECT details ->> %L, details ->> %L, details ->> %L FROM action_log WHERE complaint_id = %s AND action_type = %L ORDER BY log_id', 'from', 'to', 'note', (SELECT id FROM p), 'PRIORITY_CHANGED'),
  $$VALUES ('MEDIUM', 'HIGH', NULL), ('HIGH', 'LOW', 'Cosmetic only')$$, 'both changes are logged with old and new priority');


-- request_re_review and claim_complaint (BR-04)
CREATE TEMP TABLE d AS SELECT pg_temp.routed('TUA-2026-000140', 'DISCARDED') AS id;
UPDATE complaint SET department_id = NULL, responsible_user_id = NULL WHERE complaint_id = (SELECT id FROM d);
INSERT INTO review_decision (institution_id, complaint_id, reviewer_id, decision, reason_code)
VALUES (pg_temp.inst('TUA'), (SELECT id FROM d), pg_temp.usr('reviewer_a'), 'DISCARDED', 'INSUFFICIENT_DETAIL');
SELECT lives_ok(pg_temp.as_user('student_a', 'CALL request_re_review(%s, %L)', (SELECT id FROM d)::text, 'I added photos'),
  'the complainant asks for a re-review');
SELECT is(pg_temp.status_of((SELECT id FROM d)), 'SUBMITTED', 'it is back in the queue');
SELECT throws_ok(pg_temp.as_user('reviewer_a', 'CALL claim_complaint(%s)', (SELECT id FROM d)::text),
  '55000', 'You discarded this complaint, so a different reviewer must handle the re-review',
  'the reviewer who discarded it cannot take the re-review');
SELECT lives_ok(pg_temp.as_user('reviewer_a2', 'CALL claim_complaint(%s)', (SELECT id FROM d)::text),
  'a different reviewer can');
UPDATE complaint SET status = 'DISCARDED' WHERE complaint_id = (SELECT id FROM d);
SELECT throws_ok(pg_temp.as_user('student_a', 'CALL request_re_review(%s, NULL)', (SELECT id FROM d)::text),
  '55000', 'A complaint can be reviewed again only once', 'only one re-review per complaint');


-- close_resolved_complaints and run_timers (BR-09)
CREATE TEMP TABLE t AS SELECT
  pg_temp.routed('TUA-2026-000150', 'RESOLVED', interval '8 days') AS due,
  pg_temp.routed('TUA-2026-000151', 'RESOLVED', interval '6 days') AS waiting;
SELECT lives_ok($$SELECT pg_temp.exec_as('student_a', 'CALL run_timers()')$$, 'the scheduler runs the timers through the API role');
SELECT results_eq(format('SELECT pg_temp.status_of(%s), pg_temp.status_of(%s)', (SELECT due FROM t), (SELECT waiting FROM t)),
  $$VALUES ('CLOSED', 'RESOLVED')$$, 'a complaint resolved more than 7 days ago closes by itself; a newer one waits');
SELECT results_eq(format('SELECT actor_role::text, action_type::text, actor_id IS NULL FROM action_log WHERE complaint_id = %s', (SELECT due FROM t)),
  $$VALUES ('SYSTEM', 'CLOSED', true)$$, 'the auto-close is logged as a SYSTEM action');

SELECT * FROM finish();
ROLLBACK;
