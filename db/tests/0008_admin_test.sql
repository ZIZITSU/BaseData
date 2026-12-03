-- Institution administration (S1-01; FR-TEN-01/04/05/07/08/11, FR-AUTH-07).
-- Run as the API role through pg_temp.exec_as, so row-level security applies.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(46);

-- A config-change log entry: entity, id and the old/new values.
CREATE FUNCTION pg_temp.last_change(p_entity text) RETURNS jsonb LANGUAGE sql AS $$
  SELECT details FROM action_log
  WHERE action_type = 'CONFIG_CHANGED' AND details ->> 'entity' = p_entity
  ORDER BY log_id DESC LIMIT 1
$$;

-- create_institution (FR-TEN-01)
SELECT lives_ok($$SELECT pg_temp.exec_as('platform_op',
  'SELECT * FROM create_institution(''North South University'', ''nsu'', ARRAY[''NSU.edu'', '' nsu.edu '', ''''],
                                    ''nsu_admin'', ''Nsu  Admin'', ''admin@nsu.edu'')')$$,
  'the Platform Operator creates an institution with its domains and first Admin');
SELECT results_eq(
  $$SELECT i.short_code::text, (SELECT array_agg(d.domain::text) FROM institution_domain d WHERE d.institution_id = i.institution_id),
           u.role::text, u.status::text, u.full_name::text, u.password_hash IS NULL
    FROM institution i JOIN app_user u ON u.institution_id = i.institution_id
    WHERE i.short_code = 'NSU'$$,
  $$VALUES ('NSU', ARRAY['nsu.edu'], 'INSTITUTION_ADMIN', 'PENDING_VERIFICATION', 'Nsu Admin', true)$$,
  'short code upper-cased, domains cleaned, Admin invited without a password');
SELECT is((SELECT details -> 'new' ->> 'short_code' FROM action_log
           WHERE institution_id = (SELECT institution_id FROM institution WHERE short_code = 'NSU')
             AND actor_id = pg_temp.usr('platform_op')),
  'NSU', 'the new institution is logged with the operator as actor');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a',
  'SELECT * FROM create_institution(''X Uni'', ''XU'', ARRAY[''xu.edu''], ''xu_admin'', ''Xu Admin'', ''admin@xu.edu'')')$$,
  '42501', NULL, 'only the Platform Operator creates institutions');
SELECT throws_ok($$SELECT pg_temp.exec_as('platform_op',
  'SELECT * FROM create_institution(''X Uni'', ''XU'', ARRAY['' ''], ''xu_admin'', ''Xu Admin'', ''admin@xu.edu'')')$$,
  '22023', 'Add at least one email domain', 'an institution needs at least one email domain');
SELECT throws_like($$SELECT pg_temp.exec_as('platform_op',
  'SELECT * FROM create_institution(''Again'', ''TUA'', ARRAY[''again.edu''], ''again_admin'', ''Again Admin'', ''admin@again.edu'')')$$,
  '%"uq_institution_short_code"%', 'short codes stay unique');

-- Departments (FR-TEN-04)
SELECT pg_temp.exec_as('admin_a', $$SELECT create_department('  Library  ', 'ADMINISTRATIVE')$$);
SELECT is((SELECT name::text FROM department WHERE institution_id = pg_temp.inst('TUA') AND name = 'Library'), 'Library',
  'an Admin creates a department in their institution, name trimmed');
SELECT is(pg_temp.last_change('department') -> 'new', '{"name": "Library", "type": "ADMINISTRATIVE", "is_active": true}'::jsonb,
  'creating a department is logged with its values (FR-TEN-11)');
SELECT throws_ok($$SELECT pg_temp.exec_as('manager_a', 'SELECT create_department(''Rogue'', ''ACADEMIC'')')$$,
  '42501', NULL, 'only an Admin manages departments');
SELECT throws_like($$SELECT pg_temp.exec_as('admin_a', 'SELECT create_department(''Library'', ''ACADEMIC'')')$$,
  '%"uq_department_name"%', 'department names are unique within the institution');

SELECT pg_temp.exec_as('admin_a', format('SELECT update_department(%s, %L, %L, false)',
                                         pg_temp.dept('TUA', 'Library'), 'Central Library', 'ADMINISTRATIVE'));
SELECT results_eq($$SELECT name::text, is_active FROM department WHERE department_id = pg_temp.dept('TUA', 'Central Library')$$,
  $$VALUES ('Central Library', false)$$, 'an Admin renames and deactivates a department');
SELECT results_eq($$SELECT pg_temp.last_change('department') -> 'old' ->> 'name', pg_temp.last_change('department') -> 'new' ->> 'is_active'$$,
  $$VALUES ('Library', 'false')$$, 'the change is logged with old and new values');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT update_department(%s, ''Taken'', ''ACADEMIC'', true)')$$,
                        pg_temp.dept('TUB', 'Facilities')),
  'P0002', 'Department not found', 'another institution''s department cannot be changed');

-- Categories (FR-TEN-05)
SELECT pg_temp.exec_as('admin_a', format('SELECT create_category(%L, %L, %s, false, true, %s)',
                                         'Sockets', ' Broken or sparking sockets ', pg_temp.cat('TUA', 'Electrical'),
                                         pg_temp.dept('TUA', 'Facilities')));
SELECT results_eq($$SELECT parent_id, description::text, requires_site_visit FROM category WHERE category_id = pg_temp.cat('TUA', 'Sockets')$$,
  format('VALUES (%s::bigint, %L, true)', pg_temp.cat('TUA', 'Electrical'), 'Broken or sparking sockets'),
  'an Admin creates a sub-category with a default department');
SELECT results_eq($$SELECT priority::text, review_hours, resolution_hours FROM sla_policy
                    WHERE category_id = pg_temp.cat('TUA', 'Sockets') ORDER BY priority$$,
  $$VALUES ('HIGH', 8, 24), ('LOW', 24, 112), ('MEDIUM', 16, 56), ('URGENT', 2, 24)$$,
  'a new category gets the default SLA targets (SRS 4.4)');
SELECT is(pg_temp.last_change('category') -> 'new' ->> 'name', 'Sockets', 'creating a category is logged');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT create_category(''Bulbs'', NULL, %s, false, false, NULL)')$$,
                        pg_temp.cat('TUA', 'Sockets')),
  '22023', 'Choose a top-level category as the parent', 'sub-categories have no sub-categories of their own');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT create_category(''Bulbs'', NULL, %s, false, false, NULL)')$$,
                        pg_temp.cat('TUB', 'Electrical')),
  '22023', 'Choose a top-level category as the parent', 'a parent from another institution is not found');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT create_category(''Bulbs'', NULL, NULL, false, false, %s)')$$,
                        pg_temp.dept('TUA', 'Central Library')),
  '22023', 'Choose an active department', 'the default department must be active');
SELECT throws_ok($$SELECT pg_temp.exec_as('reviewer_a', 'SELECT create_category(''Bulbs'', NULL, NULL, false, false, NULL)')$$,
  '42501', NULL, 'only an Admin manages categories');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT update_category(%s, ''Electrical'', NULL, %s, false, false, NULL, true)')$$,
                        pg_temp.cat('TUA', 'Electrical'), pg_temp.cat('TUA', 'Harassment')),
  '22023', 'This category has sub-categories, so it cannot become one', 'a category with sub-categories stays top-level');
SELECT pg_temp.exec_as('admin_a', format('SELECT update_category(%s, %L, NULL, NULL, true, false, NULL, false)',
                                         pg_temp.cat('TUA', 'Sockets'), 'Sockets and plugs'));
SELECT results_eq($$SELECT name::text, parent_id IS NULL, is_sensitive, is_active FROM category WHERE category_id = pg_temp.cat('TUA', 'Sockets and plugs')$$,
  $$VALUES ('Sockets and plugs', true, true, false)$$, 'an Admin edits, re-parents, marks sensitive and deactivates a category');
SELECT is(pg_temp.last_change('category') -> 'old' ->> 'is_sensitive', 'false', 'the edit is logged with the old values');

-- Staff invitations (FR-TEN-07, FR-AUTH-07)
SELECT pg_temp.exec_as('admin_a', format($$SELECT invite_staff('karim', 'Karim  Uddin', 'karim@tua.edu', 'WORKER', %s,
                                                              'Electrician', false, ARRAY[%s, %s]::bigint[])$$,
                                         pg_temp.dept('TUA', 'Facilities'), pg_temp.cat('TUA', 'Electrical'),
                                         pg_temp.cat('TUA', 'Sockets and plugs')));
SELECT results_eq($$SELECT role::text, status::text, password_hash IS NULL, full_name::text, designation::text
                    FROM app_user WHERE username = 'karim'$$,
  $$VALUES ('WORKER', 'PENDING_VERIFICATION', true, 'Karim Uddin', 'Electrician')$$,
  'an invited worker is pending, without a password, until they accept');
SELECT is((SELECT count(*)::int FROM worker_skill WHERE user_id = pg_temp.usr('karim')), 2, 'the worker gets their skills');
SELECT is(pg_temp.last_change('user') -> 'new' ->> 'role', 'WORKER', 'the invitation is logged');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', $q$SELECT invite_staff('self_made', 'Self Made', 'self@tua.edu', 'COMPLAINANT', NULL, NULL, false, NULL)$q$)$$,
  '22023', 'Choose a staff role', 'complainants are never invited; they register themselves');
SELECT throws_like($$SELECT pg_temp.exec_as('admin_a', $q$SELECT invite_staff('boss', 'Boss Person', 'boss@tua.edu', 'MANAGEMENT', NULL, NULL, false, NULL)$q$)$$,
  '%"ck_app_user_staff_department"%', 'Management needs a department');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', $q$SELECT invite_staff('rev2', 'Second Reviewer', 'rev2@tua.edu', 'AUTHORITY', NULL, NULL, false, ARRAY[%s]::bigint[])$q$)$$,
                        pg_temp.cat('TUA', 'Electrical')),
  '22023', 'Only workers have skills', 'only workers get skills (trg_worker_skill_role)');
SELECT throws_like($$SELECT pg_temp.exec_as('admin_a', $q$SELECT invite_staff('mgr2', 'Second Manager', 'mgr2@tua.edu', 'MANAGEMENT', $q$ || pg_temp.dept('TUA', 'Facilities') || $q$, NULL, true, NULL)$q$)$$,
  '%"ck_app_user_sensitive_reviewer"%', 'only Authority users can be sensitive reviewers');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', $q$SELECT invite_staff('wrk2', 'Second Worker', 'wrk2@tua.edu', 'WORKER', %s, NULL, false, NULL)$q$)$$,
                        pg_temp.dept('TUA', 'Central Library')),
  '22023', 'Choose an active department', 'staff join an active department only');
SELECT throws_ok($$SELECT pg_temp.exec_as('manager_a', $q$SELECT invite_staff('x_user', 'X User', 'x@tua.edu', 'AUTHORITY', NULL, NULL, false, NULL)$q$)$$,
  '42501', NULL, 'only an Admin invites staff');

-- trg_app_user_role_skills: a worker with skills cannot simply change role.
SELECT throws_ok($$UPDATE app_user SET role = 'AUTHORITY', department_id = NULL WHERE username = 'karim'$$,
  '22023', 'Remove the worker''s skills before changing their role', 'a worker keeps no skills after changing role');

-- update_staff (FR-TEN-08)
SELECT pg_temp.exec_as('admin_a', format('SELECT update_staff(%s, %L, NULL, %L, true, NULL)',
                                         pg_temp.usr('karim'), 'AUTHORITY', 'Reviewer'));
SELECT results_eq($$SELECT role::text, department_id IS NULL, is_sensitive_reviewer,
                           (SELECT count(*)::int FROM worker_skill s WHERE s.user_id = app_user.user_id)
                    FROM app_user WHERE username = 'karim'$$,
  $$VALUES ('AUTHORITY', true, true, 0)$$, 'an Admin changes a worker into a sensitive reviewer; skills are removed');
SELECT results_eq($$SELECT pg_temp.last_change('user') -> 'old' ->> 'role', jsonb_array_length(pg_temp.last_change('user') -> 'old' -> 'skill_category_ids')$$,
  $$VALUES ('WORKER', 2)$$, 'the change is logged with the old role and skills');
SELECT pg_temp.exec_as('admin_a', format('SELECT update_staff(%s, %L, %s, NULL, false, ARRAY[%s]::bigint[])',
                                         pg_temp.usr('karim'), 'WORKER', pg_temp.dept('TUA', 'Facilities'),
                                         pg_temp.cat('TUA', 'Electrical')));
SELECT is((SELECT count(*)::int FROM worker_skill WHERE user_id = pg_temp.usr('karim')), 1,
  'someone who becomes a worker gets the given skills');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT update_staff(%s, ''AUTHORITY'', NULL, NULL, false, NULL)')$$,
                        pg_temp.usr('student_a')),
  '55000', 'Complainant accounts cannot be given a staff role', 'a complainant cannot be promoted to staff (FR-AUTH-07)');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT update_staff(%s, ''AUTHORITY'', NULL, NULL, false, NULL)')$$,
                        pg_temp.usr('admin_a')),
  '55000', 'You cannot remove your own Admin role', 'an Admin cannot demote themselves');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT update_staff(%s, ''AUTHORITY'', NULL, NULL, false, NULL)')$$,
                        pg_temp.usr('worker_b')),
  'P0002', 'User not found', 'another institution''s users cannot be changed');

-- deactivate_user (FR-TEN-08)
SELECT pg_temp.exec_as('admin_a', format('SELECT deactivate_user(%s)', pg_temp.usr('karim')));
SELECT is((SELECT status::text FROM app_user WHERE username = 'karim'), 'DEACTIVATED',
  'an invited user who never set a password can be deactivated');
SELECT is(pg_temp.last_change('user') -> 'new' ->> 'status', 'DEACTIVATED', 'the deactivation is logged');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT deactivate_user(%s)')$$, pg_temp.usr('karim')),
  '55000', 'This account is already deactivated', 'deactivating twice is refused');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT deactivate_user(%s)')$$, pg_temp.usr('admin_a')),
  '55000', 'You cannot deactivate your own account', 'an Admin cannot deactivate themselves');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('reviewer_a', 'SELECT deactivate_user(%s)')$$, pg_temp.usr('student_a')),
  '42501', NULL, 'only an Admin deactivates users');
SELECT is((SELECT count(*)::int FROM complaint WHERE complainant_id = pg_temp.usr('student_a')), 1,
  'records stay with their user');
SELECT pg_temp.exec_as('admin_a', format('SELECT deactivate_user(%s)', pg_temp.usr('student_a')));
SELECT is((SELECT count(*)::int FROM complaint WHERE complainant_id = pg_temp.usr('student_a')), 1,
  'deactivating a user keeps their complaints');

SELECT * FROM finish();
ROLLBACK;
