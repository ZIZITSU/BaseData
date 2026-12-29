-- Helpers and triggers that the other tests reach only through their
-- callers, each tested by name here (TH-01: every function, procedure and
-- trigger has a pgTAP test; scripts/check-routine-tests.mjs checks it).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(45);
SET CONSTRAINTS ALL IMMEDIATE;

INSERT INTO category (institution_id, parent_id, name)
VALUES (pg_temp.inst('TUA'), pg_temp.cat('TUA', 'Electrical'), 'Fans');
INSERT INTO app_user (institution_id, username, full_name, email, role)
VALUES (pg_temp.inst('TUA'), 'student_c', 'Student Gamma', 'student_c@tua.edu', 'COMPLAINANT');
UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;

SET LOCAL session_replication_role = replica;
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority)
VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('worker_a'), pg_temp.usr('manager_a'), 'Fix the fan', 'MEDIUM');
INSERT INTO comment (institution_id, complaint_id, author_id, thread, body, created_at)
VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a'), 'PRIVATE', 'Any news?',
        now() - interval '10 minutes');
INSERT INTO emergency_contact (institution_id, department_id, display_name, designation, phone, is_primary)
VALUES (pg_temp.inst('TUA'), pg_temp.dept('TUA', 'Facilities'), 'Duty electrician', 'Facilities', '+8801711000000', true);
SET LOCAL session_replication_role = DEFAULT;


-- Request context (0012, 0028)
SELECT pg_temp.set_context('manager_a');
SELECT is(app_institution_id(), pg_temp.inst('TUA'), 'app_institution_id: the signed-in user''s institution');
SELECT is(app_department_id(), pg_temp.dept('TUA', 'Facilities'), 'app_department_id: their department');
SELECT pg_temp.set_context('reviewer_a');
SELECT is(app_is_sensitive_reviewer(), false, 'app_is_sensitive_reviewer: false by default');
UPDATE app_user SET is_sensitive_reviewer = true WHERE username = 'reviewer_a';
SELECT is(app_is_sensitive_reviewer(), true, 'app_is_sensitive_reviewer: true once flagged');
SELECT results_eq('SELECT sensitive_category_ids()', ARRAY[pg_temp.cat('TUA', 'Harassment')],
  'sensitive_category_ids: the institution''s sensitive categories');
SELECT pg_temp.set_context('worker_a');
SELECT results_eq('SELECT my_work_order_complaint_ids()', ARRAY[pg_temp.cmp('TUA-2026-000001')],
  'my_work_order_complaint_ids: complaints the worker has an order on');
SELECT pg_temp.set_context('manager_a');
SELECT is(can_manage_emergency_contact(pg_temp.dept('TUA', 'Facilities')), true,
  'can_manage_emergency_contact: Management, own department');
SELECT is(can_manage_emergency_contact(NULL), false, 'can_manage_emergency_contact: not the institution-wide numbers');

-- Field checks
SELECT pg_temp.set_context('admin_a');
SELECT throws_ok(format('SELECT check_category_links(NULL, %s, NULL)', pg_temp.cat('TUA', 'Fans')),
  '22023', 'Choose a top-level category as the parent', 'check_category_links: a parent is top-level');
SELECT throws_ok($$SELECT check_complaint_fields('Too short', repeat('x', 40), NULL, NULL)$$,
  '22023', 'Title must be 10–100 characters', 'check_complaint_fields: title length');
SELECT is(check_message_body('  Hello  '), 'Hello', 'check_message_body: trims');
SELECT throws_ok($$SELECT check_message_body('   ')$$, '22023', 'Write 1–2,000 characters', 'check_message_body: not empty');
SELECT throws_ok($$SELECT check_staff_fields('COMPLAINANT', NULL)$$, '22023', 'Choose a staff role',
  'check_staff_fields: staff roles only');
SELECT throws_ok($$SELECT check_status_note(NULL, true, 'Say why')$$, '22023', 'Say why',
  'check_status_note: required note with its message');
SELECT is(check_status_note('  Fine  ', false), 'Fine', 'check_status_note: trims an optional note');
SELECT throws_ok($$SELECT check_emergency_contact('A', 'B', '+8801711000000', NULL, '[]', true, NULL)$$,
  '22023', 'Please give the hours this contact is on duty', 'check_emergency_contact: duty hours');

-- Lookups
SELECT results_eq(format('SELECT complaint_reviewers(%s)', pg_temp.cmp('TUA-2026-000001')),
  ARRAY[pg_temp.usr('reviewer_a')], 'complaint_reviewers: every reviewer while nobody has claimed it');
SELECT is(department_manager(pg_temp.dept('TUA', 'Facilities')), pg_temp.usr('manager_a'),
  'department_manager: the department''s least-busy manager');
SELECT is((SELECT emergency_contact_json(e) ? 'institution_id' FROM emergency_contact e
           WHERE e.institution_id = pg_temp.inst('TUA')), false, 'emergency_contact_json: without the bookkeeping columns');
SELECT pg_temp.set_context('student_a');
SELECT results_eq(
  format($$SELECT in_public_feed(v::complaint_visibility, s::complaint_status, c)
           FROM (VALUES ('PUBLIC', 'APPROVED', %1$s), ('PUBLIC', 'SUBMITTED', %1$s), ('PRIVATE', 'APPROVED', %1$s),
                        ('PUBLIC', 'APPROVED', %2$s)) t(v, s, c)$$,
         pg_temp.cat('TUA', 'Electrical'), pg_temp.cat('TUA', 'Harassment')),
  $$VALUES (true), (false), (false), (false)$$, 'in_public_feed: public, verified, not sensitive');
SELECT results_eq($$SELECT is_open_status(s) FROM unnest('{APPROVED,RESOLVED,WITHDRAWN}'::complaint_status[]) s$$,
  $$VALUES (true), (false), (false)$$, 'is_open_status');
SELECT results_eq($$SELECT is_public_status(s) FROM unnest('{SUBMITTED,APPROVED,CLOSED}'::complaint_status[]) s$$,
  $$VALUES (false), (true), (true)$$, 'is_public_status');
SELECT matches(next_public_ref(pg_temp.inst('TUA'))::text, '^TUA-[0-9]{4}-[0-9]{6}$', 'next_public_ref: the reference format');
SELECT results_eq($$SELECT report_count(n, s) FROM (VALUES (3, true), (3, false), (0, true), (7, true)) t(n, s)$$,
  $$VALUES ('<5'), ('3'), ('0'), ('7')$$, 'report_count: small sensitive counts are "<5"');
SELECT is(pg_temp.value_as('admin_a', 'SELECT sum(complaints) FROM report_by_status(NULL, NULL)'), '1',
  'report_base scopes the aggregate report to the admin''s institution');

-- Locks that check who may act
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_c',
                        format('SELECT lock_accessible_complaint(%s)', pg_temp.cmp('TUA-2026-000001'))),
  'P0002', NULL, 'lock_accessible_complaint: not someone else''s complaint');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'reviewer_a',
                        format('SELECT lock_claimed_complaint(%s)', pg_temp.cmp('TUA-2026-000001'))),
  '55000', 'Claim this complaint before reviewing it', 'lock_claimed_complaint: claimed first');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_c',
                        format('SELECT lock_feed_complaint(%s)', pg_temp.cmp('TUA-2026-000001'))),
  'P0002', NULL, 'lock_feed_complaint: only complaints in the feed');
SELECT is(pg_temp.value_as('student_a', format('SELECT (lock_own_complaint(%s, %L)).public_ref', pg_temp.cmp('TUA-2026-000001'), 'edited')),
  'TUA-2026-000001', 'lock_own_complaint: the complainant''s own, before review');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'student_a',
                        format('SELECT lock_own_recent_comment(%s, %L)',
                               (SELECT comment_id FROM comment WHERE body = 'Any news?'), 'edited')),
  '55000', 'A message can only be edited within 5 minutes', 'lock_own_recent_comment: within 5 minutes');
UPDATE work_order SET status = 'DONE', completed_at = now() WHERE worker_id = pg_temp.usr('worker_a');
SELECT throws_ok(format('SELECT pg_temp.exec_as(%L, %L)', 'worker_a',
                        format('SELECT lock_own_work_order(%s)', (SELECT work_order_id FROM work_order WHERE worker_id = pg_temp.usr('worker_a')))),
  '55000', 'This work order is closed', 'lock_own_work_order: not a closed order');

-- Writers
SELECT pg_temp.set_context('admin_a');
SELECT log_config_change('test_entity', 1, NULL, '{"a": 1}');
SELECT is((SELECT count(*)::int FROM action_log WHERE action_type = 'CONFIG_CHANGED' AND details ->> 'entity' = 'test_entity'), 1,
  'log_config_change: one CONFIG_CHANGED entry');
SELECT is(set_worker_skills(pg_temp.usr('worker_a'), ARRAY[pg_temp.cat('TUA', 'Electrical')]), '{}'::bigint[],
  'set_worker_skills: returns the old skills');
SELECT notify(pg_temp.usr('student_a'), NULL, NULL, 'Hello there', '/profile', true);
SELECT is((SELECT count(*)::int FROM notification WHERE user_id = pg_temp.usr('student_a') AND message = 'Hello there'), 1,
  'notify: one notification for the user');
SELECT is((record_chain_check(pg_temp.inst('TUA'))).broken_log_id, NULL, 'record_chain_check: an intact chain');

-- Triggers
SELECT pg_temp.set_context('admin_a');
UPDATE institution SET updated_at = '2000-01-01' WHERE short_code = 'TUA';
SELECT is((SELECT updated_at FROM institution WHERE short_code = 'TUA'), now(), 'trg_institution_updated_at');
UPDATE department SET updated_at = '2000-01-01' WHERE department_id = pg_temp.dept('TUA', 'Facilities');
SELECT is((SELECT updated_at FROM department WHERE department_id = pg_temp.dept('TUA', 'Facilities')), now(), 'trg_department_updated_at');
UPDATE category SET updated_at = '2000-01-01' WHERE category_id = pg_temp.cat('TUA', 'Fans');
SELECT is((SELECT updated_at FROM category WHERE category_id = pg_temp.cat('TUA', 'Fans')), now(), 'trg_category_updated_at');
UPDATE app_user SET updated_at = '2000-01-01' WHERE username = 'student_c';
SELECT is((SELECT updated_at FROM app_user WHERE username = 'student_c'), now(), 'trg_app_user_updated_at');
UPDATE complaint SET updated_at = '2000-01-01' WHERE public_ref = 'TUA-2026-000001';
SELECT is((SELECT updated_at FROM complaint WHERE public_ref = 'TUA-2026-000001'), now(), 'trg_complaint_updated_at');
UPDATE work_order SET updated_at = '2000-01-01' WHERE worker_id = pg_temp.usr('worker_a');
SELECT is((SELECT updated_at FROM work_order WHERE worker_id = pg_temp.usr('worker_a')), now(), 'trg_work_order_updated_at');
UPDATE emergency_contact SET updated_at = '2000-01-01' WHERE institution_id = pg_temp.inst('TUA');
SELECT is((SELECT updated_at FROM emergency_contact WHERE institution_id = pg_temp.inst('TUA')), now(),
  'trg_emergency_contact_updated_at');

INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, title, description, visibility, receipt_hash)
VALUES (pg_temp.inst('TUA'), 'TUA-2026-000002', pg_temp.usr('student_a'), pg_temp.cat('TUA', 'Harassment'),
        'Harassed near the library', 'Someone keeps following me near the library entrance.', 'PUBLIC', repeat('0', 64));
SELECT is((SELECT visibility::text FROM complaint WHERE public_ref = 'TUA-2026-000002'), 'PRIVATE',
  'trg_new_complaint: a sensitive complaint is always private');

INSERT INTO attachment (institution_id, complaint_id, uploader_id, kind, file_name, mime_type, size_bytes, storage_key, sha256)
SELECT pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a'), 'IMAGE', 'p' || g || '.jpg',
       'image/jpeg', 1000, 'k/' || g, repeat('0', 64)
FROM generate_series(1, 5) g;
SELECT throws_ok(format($$INSERT INTO attachment (institution_id, complaint_id, uploader_id, kind, file_name, mime_type,
                                                  size_bytes, storage_key, sha256)
                         VALUES (%s, %s, %s, 'IMAGE', 'p6.jpg', 'image/jpeg', 1000, 'k/6', repeat('0', 64))$$,
                        pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a')),
  '22023', 'You can attach at most 5 files', 'trg_attachment_limit: at most 5 files per complaint');

SELECT throws_ok('TRUNCATE action_log CASCADE', '42501', NULL, 'trg_log_locked_truncate: the log cannot be emptied');

SELECT * FROM finish();
ROLLBACK;
