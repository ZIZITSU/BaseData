-- Reviewing complaints (S2-01, S2-02; FR-REV-01…04/06/07, BR-03, BR-08,
-- BR-11), the working calendar behind claim expiry, and who may access a
-- complaint. Run as the API role.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(48);

-- More people and places: a second reviewer, a sensitive-case reviewer, a
-- second TUA complainant, a department without Management.
INSERT INTO app_user (institution_id, username, full_name, email, role, is_sensitive_reviewer) VALUES
  (pg_temp.inst('TUA'), 'reviewer_a2', 'Reviewer Second', 'reviewer_a2@tua.edu', 'AUTHORITY', false),
  (pg_temp.inst('TUA'), 'sensitive_a', 'Sensitive Reviewer', 'sensitive_a@tua.edu', 'AUTHORITY', true),
  (pg_temp.inst('TUA'), 'student_x', 'Student Other', 'student_x@tua.edu', 'COMPLAINANT', false);
INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), 'Library', 'ADMINISTRATIVE');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;

-- A complaint by p_username in p_category; returns its id.
CREATE FUNCTION pg_temp.new_complaint(p_ref text, p_category bigint, p_username text DEFAULT 'student_a',
                                      p_visibility complaint_visibility DEFAULT 'PRIVATE')
RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, title, description,
                         visibility, receipt_hash)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr(p_username), p_category, 'Light flickering in hall',
          'The light in the hall flickers all evening and gives people headaches.', p_visibility,
          repeat('0', 64))
  RETURNING complaint_id
$$;

CREATE TEMP TABLE c AS SELECT
  pg_temp.cmp('TUA-2026-000001') AS fan,
  pg_temp.new_complaint('TUA-2026-000002', pg_temp.cat('TUA', 'Harassment')) AS sensitive,
  pg_temp.new_complaint('TUA-2026-000003', pg_temp.cat('TUA', 'Electrical'), 'student_a', 'PUBLIC') AS public_one,
  pg_temp.new_complaint('TUA-2026-000004', pg_temp.cat('TUA', 'Electrical'), 'reviewer_a') AS reviewers_own,
  pg_temp.new_complaint('TUA-2026-000005', pg_temp.cat('TUA', 'Electrical')) AS discard_me,
  pg_temp.new_complaint('TUA-2026-000006', pg_temp.cat('TUA', 'Electrical')) AS auto_one;
GRANT SELECT ON c TO clearissue_app;


-- add_working_hours (TUA: Sunday–Thursday 09:00–17:00, Asia/Dhaka)
CREATE FUNCTION pg_temp.dhaka(p text) RETURNS timestamptz LANGUAGE sql AS
  $$ SELECT p::timestamp AT TIME ZONE 'Asia/Dhaka' $$;
SELECT is(add_working_hours(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-06 10:00'), 4), pg_temp.dhaka('2026-12-06 14:00'),
  'within a working day the hours simply add up');
SELECT is(add_working_hours(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-06 09:00'), 8), pg_temp.dhaka('2026-12-06 17:00'),
  '8 working hours fill one working day');
SELECT is(add_working_hours(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-03 15:00'), 4), pg_temp.dhaka('2026-12-06 11:00'),
  'Thursday afternoon runs on into Sunday, skipping the weekend');
SELECT is(add_working_hours(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-06 07:00'), 1), pg_temp.dhaka('2026-12-06 10:00'),
  'time before the day starts does not count');
UPDATE institution SET calendar = jsonb_set(calendar, '{holidays}', '["2026-12-06"]') WHERE short_code = 'TUA';
SELECT is(add_working_hours(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-03 15:00'), 4), pg_temp.dhaka('2026-12-07 11:00'),
  'holidays are skipped');
UPDATE institution SET calendar = jsonb_set(calendar, '{working_days}', '[]') WHERE short_code = 'TUB';
SELECT throws_ok(format('SELECT add_working_hours(%s, now(), 1)', pg_temp.inst('TUB')),
  '22023', 'The working calendar has no working time', 'a calendar without working time is an error');
UPDATE institution SET calendar = jsonb_set(calendar, '{holidays}', '[]') WHERE short_code = 'TUA';


-- can_access_complaint (FR-COM-01, FR-REV-07)
SELECT is(pg_temp.value_as('student_a', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'true',
  'the complainant can access their complaint');
SELECT is(pg_temp.value_as('student_x', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'false',
  'another complainant cannot');
SELECT is(pg_temp.value_as('reviewer_a', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'true',
  'a reviewer can access a non-sensitive complaint');
SELECT is(pg_temp.value_as('reviewer_a', format('SELECT can_access_complaint(%s)', (SELECT sensitive FROM c))), 'false',
  'a reviewer who is not a sensitive-case reviewer cannot access a sensitive one');
SELECT is(pg_temp.value_as('sensitive_a', format('SELECT can_access_complaint(%s)', (SELECT sensitive FROM c))), 'true',
  'a sensitive-case reviewer can');
SELECT is(pg_temp.value_as('manager_a', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'false',
  'Management cannot access a complaint not yet routed to their department');
SELECT is(pg_temp.value_as('admin_a', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'false',
  'the Institution Admin cannot access complaints');
SELECT is(pg_temp.value_as('student_b', format('SELECT count(*) FROM v_complaint_overview')), '0',
  'nothing of another institution is visible');


-- claim_complaint (FR-REV-02)
SELECT pg_temp.exec_as('reviewer_a', format('CALL claim_complaint(%s)', (SELECT fan FROM c)));
SELECT results_eq(
  format('SELECT status::text, claimed_by_id, claimed_at IS NOT NULL FROM complaint WHERE complaint_id = %s', (SELECT fan FROM c)),
  format('VALUES (%L, %s::bigint, true)', 'UNDER_REVIEW', pg_temp.usr('reviewer_a')),
  'claiming sets UNDER_REVIEW and locks the complaint to the reviewer');
SELECT is((SELECT count(*)::int FROM action_log WHERE complaint_id = (SELECT fan FROM c) AND action_type = 'CLAIMED'
           AND actor_id = pg_temp.usr('reviewer_a')), 1, 'the claim is logged');
SELECT lives_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL claim_complaint(%s)', (SELECT fan FROM c))),
  'claiming your own claim again changes nothing');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a2', format('CALL claim_complaint(%s)', (SELECT fan FROM c))),
  '55000', 'Another reviewer is already reviewing this complaint', 'another reviewer cannot claim it');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a2',
                        format('CALL review_complaint(%s, %L)', (SELECT fan FROM c), 'APPROVED')),
  '55000', 'Another reviewer is reviewing this complaint', 'nor act on it');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL claim_complaint(%s)', (SELECT sensitive FROM c))),
  'P0002', 'Complaint not found', 'a sensitive complaint is invisible to other reviewers (FR-REV-07)');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a', format('CALL claim_complaint(%s)', (SELECT fan FROM c))),
  '42501', NULL, 'complainants cannot claim');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL claim_complaint(%s)', (SELECT reviewers_own FROM c))),
  '42501', 'You cannot review your own complaint', 'nobody reviews their own complaint (BR-11)');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL review_complaint(%s, %L)', (SELECT public_one FROM c), 'APPROVED')),
  '55000', 'Claim this complaint before reviewing it', 'a complaint must be claimed before review');

-- release_claim and release_expired_claims
SELECT pg_temp.exec_as('reviewer_a2', format('CALL claim_complaint(%s)', (SELECT public_one FROM c)));
SELECT pg_temp.exec_as('reviewer_a2', format('CALL release_claim(%s)', (SELECT public_one FROM c)));
SELECT results_eq(format('SELECT status::text, claimed_by_id FROM complaint WHERE complaint_id = %s', (SELECT public_one FROM c)),
  $$VALUES ('SUBMITTED', NULL::bigint)$$, 'a reviewer can hand a claim back to the queue');

SELECT pg_temp.exec_as('reviewer_a2', format('CALL claim_complaint(%s)', (SELECT discard_me FROM c)));
UPDATE complaint SET claimed_at = pg_temp.dhaka('2026-12-03 15:00') WHERE complaint_id = (SELECT discard_me FROM c);
SELECT is(pg_temp.value_as('reviewer_a', format('SELECT claim_expires_at FROM v_complaint_overview WHERE complaint_id = %s',
                                                (SELECT discard_me FROM c)))::timestamptz,
  pg_temp.dhaka('2026-12-06 11:00'), 'the queue shows when a claim expires: 4 working hours later');
UPDATE complaint SET claimed_at = now() - interval '30 days' WHERE complaint_id = (SELECT discard_me FROM c);
SELECT pg_temp.exec_as('reviewer_a', format('CALL claim_complaint(%s)', (SELECT discard_me FROM c)));
SELECT is((SELECT claimed_by_id FROM complaint WHERE complaint_id = (SELECT discard_me FROM c)), pg_temp.usr('reviewer_a'),
  'a claim older than 4 working hours is released, so another reviewer can claim it');
SELECT results_eq(
  format($$SELECT actor_role::text, actor_id, details ->> 'reason', (details ->> 'released_from')::bigint FROM action_log
           WHERE complaint_id = %s AND action_type = 'STATUS_CHANGED'$$, (SELECT discard_me FROM c)),
  format($$VALUES ('SYSTEM', NULL::bigint, 'claim expired', %s::bigint)$$, pg_temp.usr('reviewer_a2')),
  'the release is logged as a system action');


-- review_complaint: discard (FR-REV-04, BR-03)
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL review_complaint(%s, %L)', (SELECT discard_me FROM c), 'DISCARDED')),
  '22023', 'Choose a reason for discarding', 'a discard needs a reason code');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL review_complaint(%s, %L, p_reason_code => %L)', (SELECT discard_me FROM c), 'DISCARDED', 'OTHER')),
  '22023', 'Please explain the reason', 'reason OTHER needs a note');
SELECT pg_temp.exec_as('reviewer_a', format('CALL review_complaint(%s, %L, p_reason_code => %L, p_note => %L)',
                                            (SELECT discard_me FROM c), 'DISCARDED', 'DUPLICATE', ' Same as IUT-1 '));
SELECT results_eq(
  format($$SELECT c.status::text, r.decision::text, r.reason_code::text, r.note::text, r.reviewer_id
           FROM complaint c JOIN review_decision r USING (complaint_id) WHERE c.complaint_id = %s$$, (SELECT discard_me FROM c)),
  format($$VALUES ('DISCARDED', 'DISCARDED', 'DUPLICATE', 'Same as IUT-1', %s::bigint)$$, pg_temp.usr('reviewer_a')),
  'a discard is stored with reason, note and reviewer');
SELECT is((SELECT details ->> 'reason_code' FROM action_log WHERE complaint_id = (SELECT discard_me FROM c)
           AND action_type = 'DISCARDED'), 'DUPLICATE', 'and logged with its reason');
SELECT is(pg_temp.value_as('student_a', format('SELECT reason_code::text FROM review_decision WHERE complaint_id = %s',
                                               (SELECT discard_me FROM c))), 'DUPLICATE',
  'the complainant can read the reason');
SELECT is(pg_temp.value_as('student_x', 'SELECT count(*) FROM review_decision'), '0',
  'other complainants cannot read review decisions');


-- review_complaint: approve (FR-REV-03, FR-ASG-01/05, BR-08)
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL review_complaint(%s, %L, p_department_id => %s)', (SELECT fan FROM c), 'APPROVED',
                               pg_temp.dept('TUA', 'Library'))),
  '22023', 'Library has no active Management user yet, so it cannot take complaints',
  'a complaint cannot be routed to a department nobody manages');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL review_complaint(%s, %L, p_category_id => %s)', (SELECT fan FROM c), 'APPROVED',
                               pg_temp.cat('TUA', 'Harassment'))),
  '22023', 'Only a sensitive-case reviewer can move a complaint into a sensitive category',
  'only sensitive-case reviewers can recategorise into a sensitive category');
UPDATE department SET is_active = false WHERE department_id = pg_temp.dept('TUA', 'Library');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL review_complaint(%s, %L, p_department_id => %s)', (SELECT fan FROM c), 'APPROVED',
                               pg_temp.dept('TUA', 'Library'))),
  '22023', 'Library is not active', 'nor to an inactive department');
UPDATE department SET is_active = true WHERE department_id = pg_temp.dept('TUA', 'Library');

SELECT pg_temp.exec_as('reviewer_a', format('CALL review_complaint(%s, %L, p_priority => %L, p_note => %L)',
                                            (SELECT fan FROM c), 'APPROVED', 'HIGH', 'Checked with the warden'));
SELECT results_eq(
  format($$SELECT status::text, department_id, responsible_user_id, priority::text, is_no_capacity
           FROM complaint WHERE complaint_id = %s$$, (SELECT fan FROM c)),
  format($$VALUES ('APPROVED', %s::bigint, %s::bigint, 'HIGH', true)$$,
         pg_temp.dept('TUA', 'Facilities'), pg_temp.usr('manager_a')),
  'approval routes to the category''s default department, makes its manager responsible and, with no skilled worker, flags no capacity');
SELECT results_eq(
  format($$SELECT details ->> 'priority', details ->> 'previous_priority', details ->> 'note', new_status::text
           FROM action_log WHERE complaint_id = %s AND action_type = 'APPROVED'$$, (SELECT fan FROM c)),
  $$VALUES ('HIGH', 'MEDIUM', 'Checked with the warden', 'APPROVED')$$,
  'the approval and its corrections are logged');
SELECT is((SELECT decision::text FROM review_decision WHERE complaint_id = (SELECT fan FROM c)), 'APPROVED',
  'the decision is recorded');
SELECT is(pg_temp.value_as('manager_a', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'true',
  'the department''s Management now has the complaint');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a', format('CALL claim_complaint(%s)', (SELECT fan FROM c))),
  '55000', 'This complaint is no longer waiting for review', 'a reviewed complaint cannot be claimed again');

-- Automatic assignment (FR-ASG-02): the suggested worker gets it at once.
INSERT INTO worker_skill (institution_id, user_id, category_id)
VALUES (pg_temp.inst('TUA'), pg_temp.usr('worker_a'), pg_temp.cat('TUA', 'Electrical'));
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL assign_work_order(%s, %s, %L)', (SELECT fan FROM c), pg_temp.usr('worker_a'), 'Fix it')),
  '42501', NULL, 'a reviewer cannot assign work by hand');
UPDATE department SET auto_assign = true WHERE department_id = pg_temp.dept('TUA', 'Facilities');
SELECT pg_temp.exec_as('reviewer_a', format('CALL claim_complaint(%s)', (SELECT auto_one FROM c)));
SELECT pg_temp.exec_as('reviewer_a', format('CALL review_complaint(%s, %L)', (SELECT auto_one FROM c), 'APPROVED'));
SELECT results_eq(
  format($$SELECT c.status::text, c.responsible_user_id, w.worker_id, w.task_description::text, w.assigned_by_id, c.is_no_capacity
           FROM complaint c JOIN work_order w USING (complaint_id) WHERE c.complaint_id = %s$$, (SELECT auto_one FROM c)),
  format($$VALUES ('ASSIGNED', %1$s::bigint, %1$s::bigint, 'Light flickering in hall', %2$s::bigint, false)$$,
         pg_temp.usr('worker_a'), pg_temp.usr('reviewer_a')),
  'in a department that assigns automatically, approval assigns the suggested worker');
SELECT is((SELECT details ->> 'automatic' FROM action_log WHERE complaint_id = (SELECT auto_one FROM c)
           AND action_type = 'ASSIGNED'), 'true', 'the automatic assignment is logged as such');


-- make_complaint_private (FR-REV-06)
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL make_complaint_private(%s, %L)', (SELECT public_one FROM c), '  ')),
  '22023', 'Please give the reason, in at most 500 characters', 'making a complaint private needs a reason');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a',
                        format('CALL make_complaint_private(%s, %L)', (SELECT public_one FROM c), 'x')),
  '42501', NULL, 'only reviewers make complaints private');
SELECT pg_temp.exec_as('reviewer_a', format('CALL make_complaint_private(%s, %L)', (SELECT public_one FROM c), 'Names a student'));
SELECT results_eq(
  format($$SELECT c.visibility::text, l.details ->> 'reason' FROM complaint c
           JOIN action_log l ON l.complaint_id = c.complaint_id AND l.action_type = 'VISIBILITY_CHANGED'
           WHERE c.complaint_id = %s$$, (SELECT public_one FROM c)),
  $$VALUES ('PRIVATE', 'Names a student')$$, 'a reviewer can make a public complaint private, with the reason logged');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('CALL make_complaint_private(%s, %L)', (SELECT public_one FROM c), 'again')),
  '55000', 'This complaint is already private', 'a private complaint stays as it is');

SELECT * FROM finish();
ROLLBACK;
