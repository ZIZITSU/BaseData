-- Work assignment and field work (S2-03, S2-04; FR-ASG-02…06, FR-SLA-02,
-- BR-08, BR-10, BR-11, SRS 7.5.2). Run as the API role.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(39);

-- Facilities has worker_a and worker_a2 (Electrical), worker_fan (only the
-- Fans sub-category's parent skill: Electrical, via a sub-category
-- complaint), and an inactive worker. The Library has its own manager.
INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), 'Library', 'ADMINISTRATIVE');
INSERT INTO category (institution_id, parent_id, name) VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'Fans');
INSERT INTO app_user (institution_id, department_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Facilities'), 'worker_a2', 'Worker Second', 'worker_a2@tua.edu', 'WORKER'),
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Facilities'), 'worker_gone', 'Worker Gone', 'worker_gone@tua.edu', 'WORKER'),
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Library'), 'manager_lib', 'Manager Library', 'manager_lib@tua.edu', 'MANAGEMENT');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;
UPDATE app_user SET status = 'DEACTIVATED' WHERE username = 'worker_gone';
INSERT INTO worker_skill (institution_id, user_id, category_id)
SELECT pg_temp.inst('TUA'), pg_temp.usr(u), pg_temp.cat('TUA', 'Electrical')
FROM unnest(ARRAY['worker_a', 'worker_a2', 'worker_gone']) AS u;

-- An APPROVED complaint routed to Facilities (as review_complaint leaves it).
CREATE FUNCTION pg_temp.approved(p_ref text, p_category text DEFAULT 'Electrical',
                                 p_priority complaint_priority DEFAULT 'MEDIUM')
RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         status, priority, responsible_user_id, receipt_hash)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', p_category),
          pg_temp.dept('TUA', 'Facilities'), 'Socket sparks in the lab',
          'The socket next to the window sparks whenever something is plugged in.', 'APPROVED', p_priority,
          pg_temp.usr('manager_a'), repeat('0', 64))
  RETURNING complaint_id
$$;

CREATE FUNCTION pg_temp.as_user(p_username text, p_sql text, VARIADIC p_args text[]) RETURNS text
LANGUAGE sql AS $$ SELECT format('SELECT pg_temp.exec_as(%L, %L)', p_username, format(p_sql, VARIADIC p_args)) $$;

CREATE TEMP TABLE c AS SELECT
  pg_temp.approved('TUA-2026-000010') AS one,
  pg_temp.approved('TUA-2026-000011', 'Fans', 'URGENT') AS fan,
  pg_temp.approved('TUA-2026-000012', 'Harassment') AS nobody;


-- worker_load (SRS 7.5.2: Urgent 3, High 2, Medium 1, Low 1 per open order)
-- (One live order per complaint, so each order gets its own complaint.)
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority, status)
SELECT pg_temp.inst('TUA'), pg_temp.approved(ref), pg_temp.usr('worker_a2'), pg_temp.usr('manager_a'), 'x', p, 'CANCELLED'
FROM (VALUES ('TUA-2026-000020', 'URGENT'::complaint_priority), ('TUA-2026-000021', 'HIGH'),
             ('TUA-2026-000022', 'LOW')) AS v (ref, p);
SELECT is(worker_load(pg_temp.usr('worker_a2')), 0, 'cancelled orders are not load');
UPDATE work_order SET status = 'IN_PROGRESS' WHERE worker_id = pg_temp.usr('worker_a2') AND priority = 'URGENT';
UPDATE work_order SET status = 'OPEN' WHERE worker_id = pg_temp.usr('worker_a2') AND priority = 'LOW';
SELECT is(worker_load(pg_temp.usr('worker_a2')), 4, 'open and in-progress orders count, Urgent 3 and Low 1');
SELECT is(worker_load(pg_temp.usr('worker_a')), 0, 'a worker without orders has no load');

-- eligible_workers and suggest_worker (FR-ASG-02)
SELECT results_eq(format('SELECT user_id, load FROM eligible_workers(%s) ORDER BY user_id', (SELECT one FROM c)),
  format('VALUES (%s::bigint, 0), (%s::bigint, 4)', pg_temp.usr('worker_a'), pg_temp.usr('worker_a2')),
  'eligible: active workers of the department with a skill for the category');
SELECT is(suggest_worker((SELECT one FROM c)), pg_temp.usr('worker_a'), 'the least-loaded worker is suggested');
SELECT is(suggest_worker((SELECT fan FROM c)), pg_temp.usr('worker_a'),
  'a skill for the parent category covers its sub-categories');
SELECT is(suggest_worker((SELECT nobody FROM c)), NULL, 'nobody is suggested when nobody has the skill');
UPDATE work_order SET status = 'CANCELLED' WHERE worker_id = pg_temp.usr('worker_a2');
UPDATE work_order SET assigned_at = now() - interval '1 day' WHERE worker_id = pg_temp.usr('worker_a2');
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority, status, assigned_at)
VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('worker_a'), pg_temp.usr('manager_a'), 'x',
        'LOW', 'CANCELLED', now());
SELECT is(suggest_worker((SELECT one FROM c)), pg_temp.usr('worker_a2'),
  'on equal load, the worker who has waited longest for work is suggested');


-- assign_work_order (FR-ASG-03/04, BR-10, BR-11)
SELECT throws_ok(pg_temp.as_user('manager_lib', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT one FROM c)::text, pg_temp.usr('worker_a')::text, 'Replace the socket'),
  'P0002', 'Complaint not found', 'Management cannot assign outside their department');
SELECT throws_ok(pg_temp.as_user('worker_a', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT one FROM c)::text, pg_temp.usr('worker_a')::text, 'Replace the socket'),
  '42501', NULL, 'workers cannot assign');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT one FROM c)::text, pg_temp.usr('worker_gone')::text, 'Replace the socket'),
  '22023', 'Choose an active worker of this department with a skill for this category',
  'a deactivated worker cannot be assigned');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT nobody FROM c)::text, pg_temp.usr('worker_a')::text, 'Replace the socket'),
  '22023', 'Choose an active worker of this department with a skill for this category',
  'nor a worker without the skill');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT one FROM c)::text, pg_temp.usr('worker_a')::text, '   '),
  '22023', 'Describe the task in 1–500 characters', 'the task needs a description');

UPDATE complaint SET is_no_capacity = true WHERE complaint_id = (SELECT one FROM c);
SELECT pg_temp.exec_as('manager_a', format('CALL assign_work_order(%s, %s, %L)',
                                           (SELECT one FROM c), pg_temp.usr('worker_a'), ' Replace the socket '));
SELECT results_eq(
  format($$SELECT c.status::text, c.responsible_user_id, c.is_no_capacity, w.status::text, w.task_description::text,
                  w.priority::text, w.assigned_by_id
           FROM complaint c JOIN work_order w ON w.complaint_id = c.complaint_id AND w.status <> 'CANCELLED'
           WHERE c.complaint_id = %s$$, (SELECT one FROM c)),
  format($$VALUES ('ASSIGNED', %s::bigint, false, 'OPEN', 'Replace the socket', 'MEDIUM', %s::bigint)$$,
         pg_temp.usr('worker_a'), pg_temp.usr('manager_a')),
  'assigning creates an open work order, sets ASSIGNED, makes the worker responsible and clears no capacity');
SELECT is((SELECT (details ->> 'worker_id')::bigint FROM action_log WHERE complaint_id = (SELECT one FROM c)
           AND action_type = 'ASSIGNED'), pg_temp.usr('worker_a'), 'the assignment is logged');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT one FROM c)::text, pg_temp.usr('worker_a')::text, 'Again'),
  '55000', 'This complaint is already assigned to that worker', 'assigning the same worker again is refused');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L)',
                                 (SELECT one FROM c)::text, pg_temp.usr('worker_a2')::text, 'Replace the socket'),
  '22023', 'Please say why you are reassigning', 'reassigning needs a note');
SELECT pg_temp.exec_as('manager_a', format('CALL assign_work_order(%s, %s, %L, %L)',
                                           (SELECT one FROM c), pg_temp.usr('worker_a2'), 'Replace the socket', 'Worker A is ill'));
SELECT results_eq(
  format('SELECT worker_id, status::text FROM work_order WHERE complaint_id = %s ORDER BY work_order_id', (SELECT one FROM c)),
  format($$VALUES (%s::bigint, 'CANCELLED'), (%s::bigint, 'OPEN')$$, pg_temp.usr('worker_a'), pg_temp.usr('worker_a2')),
  'reassigning cancels the old work order and opens a new one');
SELECT results_eq(
  format($$SELECT (details ->> 'previous_worker_id')::bigint, details ->> 'note' FROM action_log
           WHERE complaint_id = %s AND action_type = 'ASSIGNED' ORDER BY log_id DESC LIMIT 1$$, (SELECT one FROM c)),
  format($$VALUES (%s::bigint, 'Worker A is ill')$$, pg_temp.usr('worker_a')),
  'the reassignment is logged with the previous worker and the reason');
SELECT is(pg_temp.value_as('worker_a', format('SELECT can_access_complaint(%s)', (SELECT one FROM c))), 'false',
  'the previous worker no longer has the complaint');

-- BR-11: nobody assigns their own complaint (here a manager's, inserted directly).
UPDATE complaint SET complainant_id = pg_temp.usr('manager_a') WHERE complaint_id = pg_temp.cmp('TUA-2026-000022');
UPDATE work_order SET status = 'CANCELLED' WHERE complaint_id = pg_temp.cmp('TUA-2026-000022');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L)',
                                 pg_temp.cmp('TUA-2026-000022')::text, pg_temp.usr('worker_a')::text, 'x'),
  '42501', 'You cannot assign your own complaint', 'Management cannot assign their own complaint (BR-11)');

-- unassign_work_order (ASSIGNED → APPROVED)
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL unassign_work_order(%s, %L)', (SELECT one FROM c)::text, ''),
  '22023', 'Please say why, in at most 500 characters', 'unassigning needs a reason');
SELECT pg_temp.exec_as('manager_a', format('CALL unassign_work_order(%s, %L)', (SELECT one FROM c), 'Needs a contractor'));
SELECT results_eq(
  format($$SELECT c.status::text, c.responsible_user_id,
                  (SELECT count(*)::int FROM work_order w WHERE w.complaint_id = c.complaint_id AND w.status = 'OPEN')
           FROM complaint c WHERE c.complaint_id = %s$$, (SELECT one FROM c)),
  format($$VALUES ('APPROVED', %s::bigint, 0)$$, pg_temp.usr('manager_a')),
  'unassigning returns it to APPROVED with the manager responsible (BR-08)');


-- Worker: start and mark fixed (FR-SLA-02)
SELECT pg_temp.exec_as('manager_a', format('CALL assign_work_order(%s, %s, %L)',
                                           (SELECT fan FROM c), pg_temp.usr('worker_a'), 'Fix the fan'));
CREATE TEMP TABLE wo AS
  SELECT work_order_id AS id FROM work_order WHERE complaint_id = (SELECT fan FROM c) AND status = 'OPEN';
SELECT is((SELECT priority::text FROM work_order WHERE work_order_id = (SELECT id FROM wo)), 'URGENT',
  'the work order carries the complaint''s priority');
SELECT is(pg_temp.value_as('worker_a', 'SELECT count(*) FROM v_my_work_orders'), '1',
  'the worker sees the work order in their task list');
SELECT is(pg_temp.value_as('worker_a2', 'SELECT count(*) FROM v_my_work_orders'), '0', 'other workers do not');
SELECT throws_ok(pg_temp.as_user('worker_a2', 'CALL start_work_order(%s)', (SELECT id FROM wo)::text),
  'P0002', NULL, 'a worker cannot start another worker''s order: it is out of their sight (BR-10, S3-05)');
SELECT throws_ok(pg_temp.as_user('worker_a', 'SELECT mark_work_order_fixed(%s, %L)', (SELECT id FROM wo)::text, 'Done'),
  '55000', 'Start the work before marking it fixed', 'work must be started before it is fixed');
SELECT pg_temp.exec_as('worker_a', format('CALL start_work_order(%s)', (SELECT id FROM wo)));
SELECT results_eq(
  format($$SELECT w.status::text, c.status::text FROM work_order w JOIN complaint c USING (complaint_id)
           WHERE w.work_order_id = %s$$, (SELECT id FROM wo)),
  $$VALUES ('IN_PROGRESS', 'IN_PROGRESS')$$, 'starting sets the work order and the complaint IN_PROGRESS');
SELECT throws_ok(pg_temp.as_user('worker_a', 'CALL start_work_order(%s)', (SELECT id FROM wo)::text),
  '55000', 'This work has already started', 'work is started once');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL unassign_work_order(%s, %L)', (SELECT fan FROM c)::text, 'x'),
  '55000', 'Only a complaint whose work has not started can be unassigned', 'started work cannot be unassigned');
SELECT throws_ok(pg_temp.as_user('worker_a', 'SELECT mark_work_order_fixed(%s, %L)', (SELECT id FROM wo)::text, '  '),
  '22023', 'Describe what was fixed (1–2,000 characters)', 'marking fixed needs a note');
SELECT pg_temp.exec_as('worker_a', format('SELECT mark_work_order_fixed(%s, %L)', (SELECT id FROM wo), 'New capacitor fitted'));
SELECT results_eq(
  format($$SELECT w.status::text, w.completed_at IS NOT NULL, c.status::text FROM work_order w JOIN complaint c USING (complaint_id)
           WHERE w.work_order_id = %s$$, (SELECT id FROM wo)),
  $$VALUES ('DONE', true, 'AWAITING_VERIFICATION')$$,
  'marking fixed completes the work order and awaits verification');
SELECT results_eq(
  format($$SELECT thread::text, body, author_id FROM comment WHERE complaint_id = %s$$, (SELECT fan FROM c)),
  format($$VALUES ('PRIVATE', 'New capacitor fitted', %s::bigint)$$, pg_temp.usr('worker_a')),
  'the completion note goes into the private thread');
SELECT is((SELECT count(*)::int FROM action_log WHERE complaint_id = (SELECT fan FROM c)
           AND action_type = 'STATUS_CHANGED' AND new_status IN ('IN_PROGRESS', 'AWAITING_VERIFICATION')), 2,
  'start and fixed are logged');
SELECT throws_ok(pg_temp.as_user('worker_a', 'CALL start_work_order(%s)', (SELECT id FROM wo)::text),
  '55000', 'This work order is closed', 'a finished work order cannot be changed');
SELECT throws_ok(pg_temp.as_user('manager_a', 'CALL assign_work_order(%s, %s, %L, %L)',
                                 (SELECT fan FROM c)::text, pg_temp.usr('worker_a2')::text, 'x', 'y'),
  '55000', 'A complaint can be assigned only after approval and before the work is done',
  'a complaint awaiting verification cannot be reassigned');
SELECT is(pg_temp.value_as('worker_a', format('SELECT can_access_complaint(%s)', (SELECT fan FROM c))), 'true',
  'the worker keeps access to work they finished');

-- Every APPROVED-or-later complaint has a responsible user (BR-08).
SELECT is((SELECT count(*)::int FROM complaint
           WHERE status NOT IN ('SUBMITTED', 'UNDER_REVIEW', 'DISCARDED', 'WITHDRAWN') AND responsible_user_id IS NULL), 0,
  'no routed complaint is without a responsible user');

SELECT * FROM finish();
ROLLBACK;
