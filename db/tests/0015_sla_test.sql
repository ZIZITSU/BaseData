-- SLA deadlines and escalation (S3-02; FR-SLA-04/05/06, SRS 4.4).
-- TUA's calendar: Sunday–Thursday 09:00–17:00, Asia/Dhaka (the default).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(37);

UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;
INSERT INTO category (institution_id, parent_id, name) VALUES
  (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'Fans'),
  (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Harassment'), 'Online');

CREATE FUNCTION pg_temp.dhaka(p text) RETURNS timestamptz LANGUAGE sql AS $$ SELECT (p || ' Asia/Dhaka')::timestamptz $$;

-- A complaint in a given status, category and priority (inserted directly).
CREATE FUNCTION pg_temp.add(p_ref text, p_status complaint_status, p_category text DEFAULT 'Electrical',
                            p_priority complaint_priority DEFAULT 'MEDIUM') RETURNS bigint LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         status, priority, responsible_user_id, receipt_hash)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', p_category),
          CASE WHEN p_status NOT IN ('SUBMITTED', 'UNDER_REVIEW') THEN pg_temp.dept('TUA', 'Facilities') END,
          'Socket sparks in the lab', 'The socket next to the window sparks whenever something is plugged in.',
          p_status, p_priority,
          CASE WHEN p_status NOT IN ('SUBMITTED', 'UNDER_REVIEW') THEN pg_temp.usr('manager_a') END, repeat('0', 64))
  RETURNING complaint_id
$$;

-- Put a complaint's running phase at p_started ago with p_allowed in total.
CREATE FUNCTION pg_temp.phase(p_id bigint, p_started interval, p_allowed interval) RETURNS void LANGUAGE sql AS $$
  UPDATE complaint SET sla_started_at = now() - p_started,
                       review_due_at = now() - p_started + p_allowed,
                       resolution_due_at = now() - p_started + p_allowed
  WHERE complaint_id = p_id
$$;

CREATE FUNCTION pg_temp.log_count(p_id bigint, p_action action_type) RETURNS int LANGUAGE sql AS
  $$ SELECT count(*)::int FROM action_log WHERE complaint_id = p_id AND action_type = p_action $$;


-- sla_hours: policy, parent's policy, SRS defaults
SELECT is(sla_hours(pg_temp.cat('TUA', 'Electrical'), 'MEDIUM', 'REVIEW'), 16, 'no policy: the default review hours (Medium 16)');
SELECT is(sla_hours(pg_temp.cat('TUA', 'Electrical'), 'URGENT', 'RESOLUTION'), 24, 'no policy: the default resolution hours (Urgent 24)');
INSERT INTO sla_policy (institution_id, category_id, priority, review_hours, resolution_hours)
VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'MEDIUM', 10, 30);
SELECT is(sla_hours(pg_temp.cat('TUA', 'Electrical'), 'MEDIUM', 'REVIEW'), 10, 'the category''s policy wins');
SELECT is(sla_hours(pg_temp.cat('TUA', 'Fans'), 'MEDIUM', 'RESOLUTION'), 30, 'a sub-category uses its parent''s policy');

-- sla_uses_calendar (FR-SLA-04)
SELECT ok(sla_uses_calendar(pg_temp.cat('TUA', 'Electrical'), 'URGENT'), 'Urgent uses calendar hours');
SELECT ok(sla_uses_calendar(pg_temp.cat('TUA', 'Harassment'), 'LOW'), 'a sensitive category uses calendar hours');
SELECT ok(sla_uses_calendar(pg_temp.cat('TUA', 'Online'), 'LOW'), 'so does a sub-category of a sensitive one');
SELECT ok(NOT sla_uses_calendar(pg_temp.cat('TUA', 'Electrical'), 'HIGH'), 'everything else uses working hours');

-- compute_due_at
SELECT is(compute_due_at(pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'MEDIUM', pg_temp.dhaka('2026-12-06 09:00'), 'REVIEW'),
  pg_temp.dhaka('2026-12-07 11:00'), '10 working hours from Sunday 09:00 is Monday 11:00');
SELECT is(compute_due_at(pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'HIGH', pg_temp.dhaka('2026-12-10 16:00'), 'REVIEW'),
  pg_temp.dhaka('2026-12-13 16:00'), '8 working hours from Thursday 16:00 skip the weekend: Sunday 16:00');
SELECT is(compute_due_at(pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'URGENT', pg_temp.dhaka('2026-12-11 22:00'), 'REVIEW'),
  pg_temp.dhaka('2026-12-12 00:00'), 'Urgent: 2 calendar hours, even on a Friday night');
SELECT is(compute_due_at(pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Harassment'), 'MEDIUM', pg_temp.dhaka('2026-12-06 09:00'), 'REVIEW'),
  pg_temp.dhaka('2026-12-07 01:00'), 'sensitive: 16 calendar hours');
SELECT throws_ok($$SELECT compute_due_at(1, 1, 'LOW', now(), 'LUNCH')$$, '22023', NULL, 'an unknown phase is refused');

-- working_hours_between
SELECT is(working_hours_between(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-06 09:00'), pg_temp.dhaka('2026-12-07 13:00')),
  12::numeric, 'Sunday 09:00 to Monday 13:00 is 12 working hours');
SELECT is(working_hours_between(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-10 16:00'), pg_temp.dhaka('2026-12-13 10:00')),
  2::numeric, 'Thursday 16:00 to Sunday 10:00 is 2 (Friday and Saturday are off)');
SELECT is(working_hours_between(pg_temp.inst('TUA'), pg_temp.dhaka('2026-12-07 13:00'), pg_temp.dhaka('2026-12-06 09:00')),
  0::numeric, 'backwards is 0');

-- trg_complaint_sla: deadlines when a phase starts
CREATE TEMP TABLE c AS SELECT pg_temp.add('TUA-2026-000200', 'SUBMITTED') AS id;
SELECT ok((SELECT review_due_at = compute_due_at(institution_id, category_id, priority, created_at, 'REVIEW')
                  AND sla_started_at = created_at FROM complaint WHERE complaint_id = (SELECT id FROM c)),
  'a new complaint gets its review deadline');
SELECT ok((SELECT resolution_due_at IS NULL FROM complaint WHERE complaint_id = (SELECT id FROM c)), 'and no resolution deadline yet');
UPDATE complaint SET status = 'UNDER_REVIEW', claimed_by_id = pg_temp.usr('reviewer_a'), claimed_at = now(),
                     escalation_level = 1 WHERE complaint_id = (SELECT id FROM c);
UPDATE complaint SET status = 'APPROVED', department_id = pg_temp.dept('TUA', 'Facilities'),
                     responsible_user_id = pg_temp.usr('manager_a') WHERE complaint_id = (SELECT id FROM c);
SELECT ok((SELECT resolution_due_at = compute_due_at(institution_id, category_id, priority, sla_started_at, 'RESOLUTION')
                  AND sla_started_at > now() - interval '1 minute' FROM complaint WHERE complaint_id = (SELECT id FROM c)),
  'approval starts the resolution deadline');
SELECT is((SELECT escalation_level::int FROM complaint WHERE complaint_id = (SELECT id FROM c)), 0,
  'and starts escalation afresh');

-- sla_used_pct
CREATE TEMP TABLE u AS SELECT pg_temp.add('TUA-2026-000210', 'SUBMITTED', 'Electrical', 'URGENT') AS id;
SELECT pg_temp.phase((SELECT id FROM u), interval '90 minutes', interval '2 hours');
SELECT is(sla_used_pct((SELECT id FROM u)), 75.0, '90 minutes of 2 calendar hours is 75%');
UPDATE complaint SET status = 'WITHDRAWN' WHERE complaint_id = (SELECT id FROM u);
SELECT is(sla_used_pct((SELECT id FROM u)), NULL, 'no SLA runs on a finished complaint');
SELECT ok(pg_temp.value_as('manager_a', format('SELECT sla_used_pct FROM v_complaint_overview WHERE complaint_id = %s', (SELECT id FROM c))) IS NOT NULL,
  'the overview shows it to the staff');


-- escalate_overdue (SRS 4.4)
CREATE TEMP TABLE e AS SELECT
  pg_temp.add('TUA-2026-000220', 'SUBMITTED', 'Harassment', 'MEDIUM') AS warn,
  pg_temp.add('TUA-2026-000221', 'ASSIGNED', 'Harassment', 'HIGH') AS breach,
  pg_temp.add('TUA-2026-000222', 'IN_PROGRESS', 'Harassment', 'URGENT') AS late,
  pg_temp.add('TUA-2026-000223', 'APPROVED', 'Harassment', 'URGENT') AS unassigned,
  pg_temp.add('TUA-2026-000224', 'ASSIGNED', 'Harassment', 'LOW') AS fine;
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
VALUES (pg_temp.inst('TUA'), (SELECT breach FROM e), pg_temp.usr('worker_a'), pg_temp.usr('manager_a'), 'Fix', 'HIGH');
SELECT pg_temp.phase((SELECT warn FROM e), interval '13 hours', interval '16 hours');       -- 81%
SELECT pg_temp.phase((SELECT breach FROM e), interval '9 hours', interval '8 hours');       -- 112%
SELECT pg_temp.phase((SELECT late FROM e), interval '40 hours', interval '24 hours');       -- 167%, level 1 already
SELECT pg_temp.phase((SELECT unassigned FROM e), interval '30 hours', interval '24 hours'); -- 125%, level 1 long ago
SELECT pg_temp.phase((SELECT fine FROM e), interval '1 hour', interval '24 hours');         -- 4%
UPDATE complaint SET escalation_level = 1, escalated_at = now() - interval '1 hour', sla_warned_at = now()
WHERE complaint_id = (SELECT late FROM e);
UPDATE complaint SET escalation_level = 1, escalated_at = pg_temp.dhaka('2026-11-01 10:00'), sla_warned_at = now()
WHERE complaint_id = (SELECT unassigned FROM e);

SELECT lives_ok($$SELECT pg_temp.exec_as('student_a', 'CALL run_timers()')$$, 'run_timers escalates');
SELECT is(pg_temp.log_count((SELECT warn FROM e), 'SLA_WARNING'), 1, '75%: an SLA warning is logged');
SELECT ok((SELECT sla_warned_at IS NOT NULL AND escalation_level = 0 FROM complaint WHERE complaint_id = (SELECT warn FROM e)),
  'the warning is remembered; no escalation yet');
SELECT results_eq(format('SELECT c.escalation_level::int, c.priority::text, w.priority::text FROM complaint c JOIN work_order w USING (complaint_id) WHERE c.complaint_id = %s', (SELECT breach FROM e)),
  $$VALUES (1, 'URGENT', 'URGENT')$$, '100%: level 1, priority raised one level, on the work order too');
SELECT results_eq(format('SELECT details ->> %L, details ->> %L, details ->> %L, actor_role::text FROM action_log WHERE complaint_id = %s AND action_type = %L', 'level', 'from', 'to', (SELECT breach FROM e), 'ESCALATED'),
  $$VALUES ('1', 'HIGH', 'URGENT', 'SYSTEM')$$, 'the escalation is logged as a SYSTEM action with the priority change');
SELECT ok((SELECT responsible_user_id = pg_temp.usr('manager_a') FROM complaint WHERE complaint_id = (SELECT breach FROM e)),
  'escalation never reassigns (FR-SLA-06)');
SELECT is((SELECT escalation_level::int FROM complaint WHERE complaint_id = (SELECT late FROM e)), 2, '150%: level 2');
SELECT is((SELECT escalation_level::int FROM complaint WHERE complaint_id = (SELECT unassigned FROM e)), 2,
  'still unassigned 4 working hours after level 1: level 2');
SELECT is((SELECT escalation_level::int FROM complaint WHERE complaint_id = (SELECT fine FROM e)), 0, 'a complaint within its SLA is left alone');
SELECT is(pg_temp.log_count((SELECT fine FROM e), 'SLA_WARNING'), 0, 'and not warned');

CALL escalate_overdue();
SELECT is(pg_temp.log_count((SELECT warn FROM e), 'SLA_WARNING'), 1, 'the warning is sent once per phase');
SELECT is(pg_temp.log_count((SELECT breach FROM e), 'ESCALATED'), 1, 'a level is reached once');

-- escalated_complaints: the admin dashboard list
SELECT is(pg_temp.value_as('admin_a', 'SELECT count(*) FROM escalated_complaints()'), '2',
  'the Institution Admin sees the level-2 escalations');
SELECT throws_ok($$SELECT pg_temp.value_as('manager_a', 'SELECT count(*) FROM escalated_complaints()')$$,
  '42501', NULL, 'nobody else does');

SELECT * FROM finish();
ROLLBACK;
