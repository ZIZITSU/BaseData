-- Row-level security, role privileges and the request-context helpers
-- (S1-03; NFR-SEC-05/08, FR-TEN-03, FR-AUTH-10). Everything here runs as
-- the API's role, clearissue_app, through pg_temp.value_as / exec_as.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(26);

-- One TUB complaint, so each institution has something to hide.
INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, title, description, receipt_hash)
VALUES (pg_temp.inst('TUB'), 'TUB-2026-000001', pg_temp.usr('student_b'), pg_temp.cat('TUB', 'Electrical'),
        'Lights out in the TUB library',
        'All the lights on the second floor of the library are out since noon.',
        repeat('b', 64));

-- Tenant isolation (NFR-SEC-08)
SELECT is(pg_temp.value_as('reviewer_a', 'SELECT count(*) FROM complaint'), '1',
  'staff see only their own institution''s complaints');
SELECT is(pg_temp.value_as('reviewer_a', 'SELECT count(*) FROM complaint WHERE public_ref LIKE ''TUB%'''), '0',
  'asking for another institution''s complaint by its ID finds nothing');
SELECT is(pg_temp.value_as('worker_b', 'SELECT count(*) FROM department'), '1',
  'departments are filtered by institution');
SELECT is(pg_temp.value_as('worker_b', 'SELECT string_agg(name, '','') FROM category'), 'Electrical',
  'categories are filtered by institution');
SELECT is(pg_temp.value_as('admin_a', 'SELECT count(*) FROM institution'), '1',
  'a member sees only their own institution');

-- Complainants see only their own complaints and their own user row.
INSERT INTO app_user (institution_id, username, full_name, email)
VALUES (pg_temp.inst('TUA'), 'student_c', 'Student Gamma', 'student_c@tua.edu');
SELECT is(pg_temp.value_as('student_a', 'SELECT count(*) FROM complaint'), '1',
  'a complainant sees their own complaint');
SELECT is(pg_temp.value_as('student_c', 'SELECT count(*) FROM complaint'), '0',
  'a complainant does not see another complainant''s complaint');
SELECT is(pg_temp.value_as('student_c', 'SELECT count(*) FROM complaint_revision'), '0',
  'revisions follow their complaint''s visibility');
SELECT is(pg_temp.value_as('student_a', 'SELECT string_agg(username, '','') FROM app_user'), 'student_a',
  'a complainant sees only their own user row');
SELECT is(pg_temp.value_as('reviewer_a', 'SELECT count(*) FROM app_user'),
  (SELECT count(*)::text FROM app_user WHERE institution_id = pg_temp.inst('TUA')),
  'staff see the users of their institution only');

-- FR-TEN-03: the Platform Operator sees institutions, never complaint content.
SELECT is(pg_temp.value_as('platform_op', 'SELECT count(*) FROM institution'),
  (SELECT count(*)::text FROM institution), 'the Platform Operator sees every institution');
SELECT is(pg_temp.value_as('platform_op', 'SELECT count(*) FROM complaint'), '0',
  'the Platform Operator sees no complaints');
SELECT is(pg_temp.value_as('platform_op', 'SELECT count(*) FROM comment'), '0',
  'the Platform Operator sees no comments');

-- Signed out: nothing at all.
SELECT is(pg_temp.value_as(NULL, 'SELECT count(*) FROM complaint'), '0', 'without a session no complaint is visible');
SELECT is(pg_temp.value_as(NULL, 'SELECT count(*) FROM institution'), '0', 'without a session no institution is visible');

-- Writes are checked too.
SELECT throws_like(
  $$SELECT pg_temp.exec_as('admin_a', format('INSERT INTO department (institution_id, name, type) VALUES (%s, %L, %L)',
                                              pg_temp.inst('TUB'), 'Planted', 'ACADEMIC'))$$,
  '%row-level security%', 'nobody can write a row into another institution');
SELECT throws_like(
  $$SELECT pg_temp.exec_as('student_a', format('INSERT INTO action_log (institution_id, actor_id, actor_role, action_type) VALUES (%s, %s, %L, %L)',
                                                pg_temp.inst('TUA'), pg_temp.usr('reviewer_a'), 'AUTHORITY', 'APPROVED'))$$,
  '%row-level security%', 'a log entry can only be written in your own name');

-- Privileges of the API role (two roles with different privileges).
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'DELETE FROM complaint')$$, '42501', NULL,
  'the API role cannot delete complaints (no physical deletes)');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'UPDATE action_log SET details = ''{}''')$$, '42501', NULL,
  'the API role cannot change the action log (append-only)');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'SELECT count(*) FROM user_session')$$, '42501', NULL,
  'the API role cannot read sessions directly');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'SELECT count(*) FROM email_otp')$$, '42501', NULL,
  'the API role cannot read email codes directly');

-- Request context helpers.
SELECT is(pg_temp.value_as('admin_a', 'SELECT app_role()::text || '':'' || (app_user_id() = ' || pg_temp.usr('admin_a') || ')::text'),
  'INSTITUTION_ADMIN:true', 'app_role() and app_user_id() return the signed-in user');
SELECT throws_ok($$SELECT pg_temp.exec_as('student_a', 'SELECT require_role(''INSTITUTION_ADMIN'', ''AUTHORITY'')')$$,
  '42501', 'You do not have permission to do this.', 'require_role rejects other roles');
SELECT lives_ok($$SELECT pg_temp.exec_as('reviewer_a', 'SELECT require_role(''INSTITUTION_ADMIN'', ''AUTHORITY'')')$$,
  'require_role accepts any listed role');
SELECT throws_ok($$SELECT pg_temp.exec_as(NULL, 'SELECT require_role(''COMPLAINANT'')')$$,
  '42501', NULL, 'require_role rejects a request without a user');

SELECT pg_temp.exec_as('admin_a', $$SELECT log_action('CONFIG_CHANGED', NULL, '{"entity": "test"}')$$);
SELECT results_eq(
  $$SELECT institution_id, actor_id, actor_role::text FROM action_log WHERE details ->> 'entity' = 'test'$$,
  $$SELECT pg_temp.inst('TUA'), pg_temp.usr('admin_a'), 'INSTITUTION_ADMIN'$$,
  'log_action records the signed-in user, role and institution');

SELECT * FROM finish();
ROLLBACK;
