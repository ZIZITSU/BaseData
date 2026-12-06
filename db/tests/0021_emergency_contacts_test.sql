-- Emergency contacts (S4-03; FR-EMC-01..06, 08..10, BR-14).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(24);
SET CONSTRAINTS ALL IMMEDIATE;

INSERT INTO department (institution_id, name, type) VALUES (pg_temp.inst('TUA'), 'Library', 'ADMINISTRATIVE');
INSERT INTO app_user (institution_id, department_id, username, full_name, email, role) VALUES
  (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Library'), 'manager_lib', 'Library Manager', 'manager_lib@tua.edu', 'MANAGEMENT');

-- add_emergency_contact as a user; NULL department = institution-wide.
CREATE FUNCTION pg_temp.add_contact(p_username text, p_department text, p_name text, p_primary boolean DEFAULT false,
                                    p_duty jsonb DEFAULT '"24/7"', p_phone text DEFAULT '+8801711000000',
                                    p_official boolean DEFAULT true, p_consent date DEFAULT NULL) RETURNS bigint
LANGUAGE sql AS $$
  SELECT pg_temp.value_as(p_username, format(
    'SELECT add_emergency_contact(%s, %L, %L, %L, NULL, %L, %L, %L, %L)',
    coalesce(pg_temp.dept('TUA', p_department)::text, 'NULL'), p_name, 'Duty officer', p_phone, p_duty,
    p_primary, p_official, p_consent))::bigint
$$;
CREATE FUNCTION pg_temp.contact(p_name text) RETURNS emergency_contact LANGUAGE sql AS
  $$ SELECT * FROM emergency_contact WHERE institution_id = pg_temp.inst('TUA') AND display_name = p_name $$;
-- Duty hours that cover no time today in the institution's time zone.
CREATE TEMP TABLE not_today AS
SELECT jsonb_build_array(jsonb_build_object(
         'day', (extract(DOW FROM now() AT TIME ZONE (calendar ->> 'time_zone'))::int + 1) % 7,
         'start', '08:00', 'end', '17:00')) AS duty
FROM institution WHERE short_code = 'TUA';


-- Duty hours (FR-EMC-05)
SELECT results_eq(
  $$SELECT valid_duty_hours(v::jsonb) FROM (VALUES ('"24/7"'), ('[{"day": 0, "start": "08:00", "end": "17:00"}]'),
                                                    ('[{"day": 6, "start": "22:00", "end": "24:00"}]'), ('[]'),
                                                    ('[{"day": 1, "start": "17:00", "end": "08:00"}]'),
                                                    ('[{"day": 7, "start": "08:00", "end": "17:00"}]'),
                                                    ('[{"day": 1, "start": "8am", "end": "17:00"}]'), ('"always"')) t(v)$$,
  $$VALUES (true), (true), (true), (false), (false), (false), (false), (false)$$,
  '"24/7" or weekly windows with start before end; nothing else');
SELECT results_eq(
  $$SELECT is_on_duty('[{"day": 0, "start": "08:00", "end": "17:00"}]', t::timestamp)
    FROM (VALUES ('2026-12-06 10:00'), ('2026-12-06 17:00'), ('2026-12-07 10:00')) v(t)$$,
  $$VALUES (true), (false), (false)$$,
  'on duty inside a window (Sunday 6 Dec), not at its end, not on another day');

SELECT results_eq($$SELECT name FROM pg_temp.value_as('admin_a', 'SELECT string_agg(name, '','') FROM departments_without_emergency_contact()') name$$,
  $$VALUES ('Facilities')$$, 'a department with active categories and no primary contact is listed for the admin (FR-EMC-02)');
SELECT throws_ok($$SELECT pg_temp.exec_as('manager_a', 'SELECT * FROM departments_without_emergency_contact()')$$,
  '42501', NULL, 'only the admin reads that list');

-- Who may add (FR-EMC-01, FR-EMC-06)
SELECT throws_ok($$SELECT pg_temp.add_contact('student_a', 'Facilities', 'Someone')$$,
  '42501', NULL, 'a member cannot add contacts');
SELECT throws_ok($$SELECT pg_temp.add_contact('manager_a', NULL, 'Campus security')$$,
  '42501', 'You can manage only your own department''s emergency contacts', 'Management cannot add institution-wide numbers');
SELECT throws_ok($$SELECT pg_temp.add_contact('manager_a', 'Library', 'Someone')$$,
  '42501', 'You can manage only your own department''s emergency contacts', 'nor another department''s');
SELECT throws_ok($$SELECT pg_temp.add_contact('manager_a', 'Facilities', 'Someone', p_phone => '01711000000')$$,
  '22023', 'Please enter a valid phone number, for example +8801XXXXXXXXX', 'the number is E.164');
SELECT throws_ok($$SELECT pg_temp.add_contact('manager_a', 'Facilities', 'Someone', p_official => false)$$,
  '22023', 'Give the date the staff member agreed to share this number', 'a personal number needs the date of agreement (FR-EMC-08)');

-- The primary contact (BR-14)
SELECT pg_temp.add_contact('manager_a', 'Facilities', 'Always There');
SELECT is((pg_temp.contact('Always There')).is_primary, true, 'the first contact of a department becomes its primary');
SELECT pg_temp.add_contact('manager_a', 'Facilities', 'Weekday Officer', true, (SELECT duty FROM not_today));
SELECT results_eq($$SELECT display_name::text, is_primary FROM emergency_contact WHERE department_id = pg_temp.dept('TUA', 'Facilities') ORDER BY 1$$,
  $$VALUES ('Always There', false), ('Weekday Officer', true)$$, 'marking another primary moves the mark');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'manager_a',
                        format('CALL update_emergency_contact(%s, %L, %L, %L, NULL, %L, false, true, NULL)',
                               (pg_temp.contact('Weekday Officer')).emergency_contact_id, 'Weekday Officer', 'Duty officer',
                               '+8801711000000', (SELECT duty FROM not_today))),
  '55000', 'Make another contact primary instead', 'the primary mark is moved, not taken away');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'manager_a',
                        format('CALL deactivate_emergency_contact(%s)', (pg_temp.contact('Weekday Officer')).emergency_contact_id)),
  '55000', 'Make another contact primary first', 'the primary is deactivated last');
SELECT pg_temp.exec_as('manager_lib', format('UPDATE emergency_contact SET phone = %L WHERE emergency_contact_id = %s',
                                             '+8801999999999', (pg_temp.contact('Always There')).emergency_contact_id));
SELECT is((pg_temp.contact('Always There')).phone::text, '+8801711000000', 'another department''s manager cannot change it, even directly');
SELECT is(pg_temp.value_as('admin_a', 'SELECT count(*) FROM departments_without_emergency_contact()'), '0',
  'the department is no longer listed');

-- The directory (FR-EMC-03/05/06)
SELECT pg_temp.add_contact('admin_a', NULL, 'Campus security');
SELECT results_eq(
  $$SELECT r FROM pg_temp.value_as('student_a', 'SELECT string_agg(display_name || '':'' || on_duty || '':'' || can_manage, '','') FROM emergency_directory()') r$$,
  $$VALUES ('Campus security:true:false,Always There:true:false,Weekday Officer:false:false')$$,
  'institution-wide numbers first, then whoever is on duty now before the primary');
SELECT is(pg_temp.value_as('manager_a', 'SELECT string_agg(can_manage::text, '','') FROM emergency_directory()'), 'false,true,true',
  'Management may manage their own department''s entries');
SELECT is(pg_temp.value_as('student_b', 'SELECT count(*) FROM emergency_directory()'), '0', 'another institution sees none');

-- Not recently verified (FR-EMC-09)
UPDATE emergency_contact SET verified_at = now() - interval '91 days' WHERE department_id = pg_temp.dept('TUA', 'Facilities');
SELECT is(pg_temp.value_as('student_a', 'SELECT bool_and(is_stale)::text FROM emergency_directory() WHERE department_id IS NOT NULL'), 'true',
  'contacts not confirmed for 90 days are marked');
SELECT pg_temp.exec_as('manager_a', format('CALL confirm_emergency_contacts(%s)', pg_temp.dept('TUA', 'Facilities')));
SELECT is(pg_temp.value_as('student_a', 'SELECT bool_or(is_stale)::text FROM emergency_directory()'), 'false',
  'Management confirms them');

-- Deactivating and calling (FR-EMC-10)
SELECT pg_temp.exec_as('manager_a', format('CALL deactivate_emergency_contact(%s)', (pg_temp.contact('Always There')).emergency_contact_id));
SELECT is((pg_temp.contact('Always There')).is_active, false, 'a contact who is not the primary is deactivated, not deleted');
SELECT pg_temp.exec_as('student_a', format('CALL log_emergency_call(%s)', (pg_temp.contact('Campus security')).emergency_contact_id));
SELECT is((SELECT details ->> 'contact_id' FROM action_log WHERE action_type = 'EMERGENCY_CALL' AND actor_id = pg_temp.usr('student_a')),
          (pg_temp.contact('Campus security')).emergency_contact_id::text, 'a tap on Call is logged with the contact');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a',
                        format('CALL log_emergency_call(%s)', (pg_temp.contact('Always There')).emergency_contact_id)),
  'P0002', NULL, 'not for an inactive contact');
SELECT is((SELECT count(*)::int FROM action_log WHERE institution_id = pg_temp.inst('TUA') AND action_type = 'CONFIG_CHANGED' AND details ->> 'entity' = 'emergency_contact'), 4,
  'every add, change and deactivation is logged');

SELECT * FROM finish();
ROLLBACK;
