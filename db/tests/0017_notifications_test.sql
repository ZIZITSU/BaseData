-- Notifications (S3-04; FR-NOT-01..05, SRS Table 11).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(25);
-- trg_notify is deferred to commit; run it at each statement here.
SET CONSTRAINTS ALL IMMEDIATE;

UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;
UPDATE category SET default_department_id = pg_temp.dept('TUA', 'Facilities') WHERE category_id = pg_temp.cat('TUA', 'Electrical');
INSERT INTO app_user (institution_id, username, full_name, email, role, status, password_hash) VALUES
  (pg_temp.inst('TUA'), 'reviewer_a2', 'Reviewer Two', 'reviewer_a2@tua.edu', 'AUTHORITY', 'ACTIVE', 'test');
INSERT INTO worker_skill (institution_id, user_id, category_id)
VALUES (pg_temp.inst('TUA'), pg_temp.usr('worker_a'), pg_temp.cat('TUA', 'Electrical'));

CREATE FUNCTION pg_temp.inbox(p_username text) RETURNS SETOF text LANGUAGE sql AS $$
  SELECT message::text FROM notification WHERE user_id = pg_temp.usr(p_username) ORDER BY notification_id
$$;
CREATE FUNCTION pg_temp.count_for(p_username text) RETURNS int LANGUAGE sql AS
  $$ SELECT count(*)::int FROM notification WHERE user_id = pg_temp.usr(p_username) $$;

SELECT pg_temp.exec_as('student_a', format('CALL submit_complaint(%s, %L, %L, %L, %L, false)',
  pg_temp.cat('TUA', 'Electrical'), 'Socket sparks in lab 3', 'The socket by the window sparks when used.', 'Lab 3', 'PUBLIC'));
CREATE TEMP TABLE f AS SELECT complaint_id AS id, public_ref AS ref FROM complaint ORDER BY complaint_id DESC LIMIT 1;

-- Submitted (Table 11 row 1)
SELECT results_eq($$SELECT email_status::text, link::text FROM notification WHERE user_id = pg_temp.usr('student_a')$$,
  format('VALUES (%L, %L)', 'SKIPPED', '/complaints/' || (SELECT id FROM f)),
  'the complainant gets the receipt in-app (the receipt email went already), with a deep link');
SELECT is(pg_temp.count_for('reviewer_a') + pg_temp.count_for('reviewer_a2'), 2, 'every reviewer hears of the new complaint');
SELECT is(pg_temp.count_for('manager_a'), 0, 'Management does not, yet');

-- Approved: complainant (mandatory) and the department's Management
SELECT pg_temp.exec_as('reviewer_a', format('CALL claim_complaint(%s)', (SELECT id FROM f)));
SELECT pg_temp.exec_as('reviewer_a', format('CALL review_complaint(%s, %L, NULL, %s, %L)',
  (SELECT id FROM f), 'APPROVED', pg_temp.dept('TUA', 'Facilities'), 'MEDIUM'));
SELECT results_eq($$SELECT is_mandatory, email_status::text FROM notification WHERE user_id = pg_temp.usr('student_a') ORDER BY notification_id DESC LIMIT 1$$,
  $$VALUES (true, 'PENDING')$$, 'approval is a mandatory email to the complainant');
SELECT is(pg_temp.count_for('manager_a'), 1, 'Management hears of the routed complaint');
SELECT is(pg_temp.count_for('reviewer_a'), 1, 'the actor is not notified of their own action');

-- Assigned: complainant and the worker
SELECT pg_temp.exec_as('manager_a', format('CALL assign_work_order(%s, %s, %L)', (SELECT id FROM f), pg_temp.usr('worker_a'), 'Replace the socket'));
SELECT results_eq($$SELECT link::text FROM notification WHERE user_id = pg_temp.usr('worker_a')$$,
  $$VALUES ('/tasks')$$, 'the worker hears of the new task');

-- Messages: private thread to everyone on it, internal notes to staff only
SELECT pg_temp.exec_as('worker_a', format('SELECT add_comment(%s, %L, %L)', (SELECT id FROM f), 'PRIVATE', 'I will come at 3 pm'));
-- student_a so far: received, under review, approved, assigned.
SELECT is(pg_temp.count_for('student_a'), 5, 'a private message reaches the complainant');
SELECT is(pg_temp.count_for('manager_a'), 2, 'and Management');
SELECT is(pg_temp.count_for('reviewer_a'), 2, 'and the reviewer of the complaint');
SELECT is(pg_temp.count_for('reviewer_a2'), 1, 'but not every reviewer');
SELECT pg_temp.exec_as('manager_a', format('SELECT add_comment(%s, %L, %L)', (SELECT id FROM f), 'INTERNAL', 'Check the wiring'));
SELECT is(pg_temp.count_for('student_a'), 5, 'an internal note never reaches the complainant');
SELECT is(pg_temp.count_for('worker_a'), 2, 'it reaches the worker');

-- FR-NOT-03: optional emails off; mandatory ones still go
SELECT pg_temp.exec_as('student_a', 'CALL set_email_preference(false)');
SELECT pg_temp.exec_as('manager_a', format('SELECT add_comment(%s, %L, %L)', (SELECT id FROM f), 'PRIVATE', 'Any update?'));
SELECT is((SELECT email_status::text FROM notification WHERE user_id = pg_temp.usr('student_a') ORDER BY notification_id DESC LIMIT 1),
  'SKIPPED', 'with optional emails off, a message is in-app only');
SELECT throws_ok($$SELECT pg_temp.exec_as('student_a', 'CALL set_email_preference(NULL)')$$, '22023', NULL, 'the preference is on or off');

-- Escalation level 2 reaches the Institution Admin
INSERT INTO action_log (institution_id, complaint_id, actor_role, action_type, details)
VALUES (pg_temp.inst('TUA'), (SELECT id FROM f), 'SYSTEM', 'ESCALATED', '{"level": 2}');
SELECT is(pg_temp.count_for('admin_a'), 1, 'a level-2 escalation reaches the Institution Admin');

-- Reading
SELECT is(pg_temp.value_as('student_a', 'SELECT count(*) FROM notification'), pg_temp.count_for('student_a')::text,
  'users read their own notifications');
SELECT is(pg_temp.value_as('student_b', 'SELECT count(*) FROM notification'), '0', 'and nobody else''s');
SELECT pg_temp.exec_as('student_a', format('CALL mark_notifications_read(%s)',
  (SELECT min(notification_id) FROM notification WHERE user_id = pg_temp.usr('student_a'))));
SELECT is((SELECT count(*)::int FROM notification WHERE user_id = pg_temp.usr('student_a') AND read_at IS NULL),
  pg_temp.count_for('student_a') - 1, 'one marked read');
SELECT pg_temp.exec_as('student_a', 'CALL mark_notifications_read()');
SELECT is((SELECT count(*)::int FROM notification WHERE user_id = pg_temp.usr('student_a') AND read_at IS NULL), 0, 'then all');
SELECT throws_ok($$SELECT pg_temp.exec_as('student_a', 'UPDATE notification SET message = ''x''')$$, '42501', NULL,
  'only read_at can be changed');

-- Email delivery with retries (FR-NOT-05)
CREATE TEMP TABLE taken AS SELECT * FROM take_notification_emails(100);
SELECT ok((SELECT count(*) FROM taken) > 0 AND (SELECT bool_and(email IS NOT NULL) FROM taken), 'due emails are taken with the address');
SELECT is((SELECT count(*)::int FROM take_notification_emails(100)), 0, 'a taken email is not taken twice');
SELECT min(notification_id) AS first_id, max(notification_id) AS last_id FROM taken \gset
CALL email_result(:first_id, true);
SELECT is((SELECT email_status::text FROM notification WHERE notification_id = (SELECT min(notification_id) FROM taken)), 'SENT', 'a sent email is SENT');
UPDATE notification SET created_at = now() - interval '25 hours' WHERE notification_id = (SELECT max(notification_id) FROM taken);
CALL email_result(:last_id, false);
SELECT is((SELECT email_status::text FROM notification WHERE notification_id = (SELECT max(notification_id) FROM taken)), 'FAILED',
  'after 24 hours a failure is final');

SELECT * FROM finish();
ROLLBACK;
