-- Reports and profile counters (S4-02; FR-RPT-02, FR-RPT-08, FR-RPT-10).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(20);

INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), 'Library', 'ADMINISTRATIVE');
INSERT INTO app_user (institution_id, department_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Library'), 'manager_lib', 'Library Manager', 'manager_lib@tua.edu', 'MANAGEMENT');

-- Besides the fixture's complaint (SUBMITTED, not routed, filed now):
--   501 RESOLVED    Electrical  Facilities  Hall 3     three months ago
--   502 IN_PROGRESS Electrical  Facilities  hall 3     2 days, escalation 1
--   503 APPROVED    Electrical  Facilities  Library    10 days, escalation 2
--   504 APPROVED    Harassment  Facilities  Hall 3     5 hours
--   505 APPROVED    Harassment  Facilities  Hall 3     4 days
--   506 APPROVED    Electrical  Library     Reading    1 hour
--   and one complaint of TUB, which no TUA report may count.
SET LOCAL session_replication_role = replica;
CREATE FUNCTION pg_temp.add(p_ref text, p_status complaint_status, p_category text, p_department text,
                            p_location text, p_created timestamptz, p_escalation int DEFAULT 0) RETURNS void
LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                         location, status, responsible_user_id, receipt_hash, created_at, resolved_at, escalation_level)
  VALUES (pg_temp.inst('TUA'), p_ref, pg_temp.usr('student_a'), pg_temp.cat('TUA', p_category),
          pg_temp.dept('TUA', p_department), 'Broken window in the hall', 'The window by the stairs is broken and lets the rain in.',
          p_location, p_status, pg_temp.usr('manager_a'), repeat('0', 64), p_created,
          CASE WHEN p_status = 'RESOLVED' THEN now() END, p_escalation)
$$;
SELECT pg_temp.add('TUA-2026-000501', 'RESOLVED', 'Electrical', 'Facilities', 'Hall 3',
                   date_trunc('month', now()) - interval '3 months' + interval '1 day');
SELECT pg_temp.add('TUA-2026-000502', 'IN_PROGRESS', 'Electrical', 'Facilities', ' hall 3 ', now() - interval '2 days', 1);
SELECT pg_temp.add('TUA-2026-000503', 'APPROVED', 'Electrical', 'Facilities', 'Library', now() - interval '10 days', 2);
SELECT pg_temp.add('TUA-2026-000504', 'APPROVED', 'Harassment', 'Facilities', 'Hall 3', now() - interval '5 hours');
SELECT pg_temp.add('TUA-2026-000505', 'APPROVED', 'Harassment', 'Facilities', 'Hall 3', now() - interval '4 days');
SELECT pg_temp.add('TUA-2026-000506', 'APPROVED', 'Electrical', 'Library', 'Reading room', now() - interval '1 hour');
INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                       status, responsible_user_id, receipt_hash)
VALUES (pg_temp.inst('TUB'), 'TUB-2026-000501', pg_temp.usr('student_b'), pg_temp.cat('TUB', 'Electrical'),
        pg_temp.dept('TUB', 'Facilities'), 'Broken window in the hall', 'The window by the stairs is broken and lets the rain in.',
        'APPROVED', pg_temp.usr('worker_b'), repeat('0', 64));
SET LOCAL session_replication_role = DEFAULT;

-- Rows of a report, as text, for one user.
CREATE FUNCTION pg_temp.report(p_username text, p_sql text) RETURNS SETOF text LANGUAGE plpgsql AS $$
BEGIN
  PERFORM pg_temp.set_context(p_username);
  SET LOCAL ROLE clearissue_app;
  RETURN QUERY EXECUTE 'SELECT r::text FROM (' || p_sql || ') r';
  RESET ROLE;
END;
$$;


-- Who may read reports (FR-RPT-08)
SELECT throws_ok($$SELECT pg_temp.exec_as('student_a', 'SELECT * FROM report_by_status(NULL, NULL)')$$,
  '42501', NULL, 'a complainant cannot read reports');
SELECT throws_ok($$SELECT pg_temp.exec_as('reviewer_a', 'SELECT * FROM report_backlog_ageing()')$$,
  '42501', NULL, 'nor the Complaint Authority');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'SELECT * FROM report_base(NULL, NULL)')$$,
  '42501', NULL, 'the API role cannot read the unaggregated report source');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'SELECT * FROM report_by_status(''2026-02-01'', ''2026-01-01'')')$$,
  '22023', 'The start date must not be after the end date', 'the date range must be in order');

-- R1: by status, and the ROLLUP summary
SELECT results_eq($$SELECT * FROM pg_temp.report('admin_a', 'SELECT * FROM report_by_status(NULL, NULL)')$$,
  $$VALUES ('(SUBMITTED,1)'), ('(APPROVED,2)'), ('(IN_PROGRESS,1)'), ('(RESOLVED,1)')$$,
  'the Institution Admin counts non-sensitive complaints of their institution');
SELECT results_eq($$SELECT * FROM pg_temp.report('admin_a', 'SELECT * FROM report_status_summary(NULL, NULL)')$$,
  $$VALUES ('(0,Facilities,Electrical,2,1,3)'),
           ('(0,Facilities,Harassment,Withheld,Withheld,<5)'),
           ('(1,Facilities,"All categories",2,1,3)'),
           ('(0,Library,Electrical,1,0,1)'),
           ('(1,Library,"All categories",1,0,1)'),
           ('(0,"Not routed yet",Electrical,1,0,1)'),
           ('(1,"Not routed yet","All categories",1,0,1)'),
           ('(3,"All departments","All categories",4,1,5)')$$,
  'ROLLUP excludes sensitive complaints from subtotals and the grand total');
SELECT is(pg_temp.value_as('manager_a', 'SELECT total FROM report_status_summary(NULL, NULL) WHERE row_level = 3'),
  '3', 'Management counts only non-sensitive complaints in their own department');
SELECT is(pg_temp.value_as('manager_lib', 'SELECT total FROM report_status_summary(NULL, NULL) WHERE row_level = 3'),
  '1', 'another department''s manager: theirs');
SELECT results_eq(
  format('SELECT * FROM pg_temp.report(%L, %L)', 'admin_a', format('SELECT * FROM report_by_status(%L, %L)', current_date - 1, current_date)),
  $$VALUES ('(SUBMITTED,1)'), ('(APPROVED,1)')$$,
  'the date range limits the complaints by filing date');

-- R3: backlog ageing
SELECT results_eq($$SELECT * FROM pg_temp.report('manager_a', 'SELECT * FROM report_backlog_ageing()')$$,
  $$VALUES ('("< 1 day",0,0,0,0)'), ('("1–3 days",0,1,0,1)'), ('("3–7 days",0,0,0,0)'), ('("> 7 days",0,0,1,1)')$$,
  'ageing counts only open, non-sensitive complaints');

-- Hotspots (RANK)
SELECT results_eq(
  $$SELECT * FROM pg_temp.report('manager_a', 'SELECT hotspot_rank, lower(location), category_name, complaints FROM report_hotspots(NULL, NULL) ORDER BY 1, 3')$$,
  $$VALUES ('(1,"hall 3",Electrical,2)'), ('(2,library,Electrical,1)')$$,
  'places are normalised and sensitive complaints do not affect the ranking');

-- Monthly volume (LAG)
SELECT is(pg_temp.value_as('admin_a', 'SELECT count(*) FROM report_monthly_volume(NULL, NULL)')::int, 4,
  'every month from the first complaint (three months ago) to now is listed');
SELECT is(pg_temp.value_as('admin_a', 'SELECT previous_month FROM report_monthly_volume(NULL, NULL) ORDER BY month LIMIT 1'), NULL,
  'the first month has no month before it');
SELECT is(pg_temp.value_as('admin_a', format(
            'SELECT complaints || '','' || previous_month || '','' || change_pct FROM report_monthly_volume(NULL, NULL) WHERE month = %L',
            (date_trunc('month', now()) - interval '2 months')::date)),
  '0,1,-100.0', 'an empty month is listed with zero, and LAG gives the change from the month before');
SELECT is(pg_temp.value_as('admin_a', 'SELECT sum(complaints) FROM report_monthly_volume(NULL, NULL)')::int, 5,
  'every non-sensitive complaint is counted in one month');

-- Profile counters (FR-RPT-02)
SELECT is(pg_temp.value_as('student_a', 'SELECT (total, resolved, pending)::text FROM my_complaint_counts()'), '(7,1,6)',
  'a complainant''s total, resolved and pending complaints');
SELECT is(pg_temp.value_as('student_b', 'SELECT (total, resolved, pending)::text FROM my_complaint_counts()'), '(1,0,1)',
  'another complainant: theirs');
SELECT is(pg_temp.value_as('admin_a', 'SELECT (total, resolved, pending)::text FROM my_complaint_counts()'), '(0,0,0)',
  'someone who files no complaints: zeros');

SELECT pg_temp.add(format('TUA-2026-000%s', n), 'APPROVED', 'Harassment', 'Facilities', 'Hall 3', now())
FROM generate_series(507, 509) AS n;
SELECT is(pg_temp.value_as('admin_a',
  $$SELECT total FROM report_status_summary(NULL, NULL) WHERE category_name = 'Harassment'$$),
  '5+', 'categories above the threshold also show only a count band');
SELECT is(pg_temp.value_as('admin_a',
  $$SELECT total FROM report_status_summary(NULL, NULL) WHERE row_level = 3$$),
  '5', 'new sensitive complaints do not change the exact grand total');

SELECT * FROM finish();
ROLLBACK;
