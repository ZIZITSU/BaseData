-- app_user field and role rules, and worker_skill.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(33);

-- A helper that inserts a TUA user with the given values; the tests below
-- change one value at a time.
CREATE FUNCTION pg_temp.add_user(
  p_username text, p_full_name text DEFAULT 'Valid Name', p_email text DEFAULT NULL,
  p_role user_role DEFAULT 'COMPLAINANT', p_institution text DEFAULT 'TUA',
  p_department bigint DEFAULT NULL, p_member member_type DEFAULT NULL,
  p_sensitive boolean DEFAULT false, p_status user_status DEFAULT 'PENDING_VERIFICATION',
  p_password text DEFAULT NULL
) RETURNS void LANGUAGE sql AS $$
  INSERT INTO app_user (institution_id, username, full_name, email, role, department_id,
                        member_type, is_sensitive_reviewer, status, password_hash)
  VALUES (pg_temp.inst(p_institution), p_username, p_full_name,
          coalesce(p_email, p_username || '@' || lower(p_institution) || '.edu'), p_role, p_department,
          p_member, p_sensitive, p_status, p_password)
$$;

-- username (3-30 of a-z 0-9 _ .)
SELECT lives_ok($$SELECT pg_temp.add_user('abc')$$, 'a 3-character username is accepted');
SELECT lives_ok($$SELECT pg_temp.add_user(repeat('a', 30))$$, 'a 30-character username is accepted');
SELECT throws_like($$SELECT pg_temp.add_user('ab')$$, '%"ck_app_user_username"%', 'username needs 3 characters');
SELECT throws_ok($$SELECT pg_temp.add_user(repeat('b', 31))$$, '22001', NULL, 'username longer than 30 is rejected');
SELECT throws_like($$SELECT pg_temp.add_user('Upper')$$, '%"ck_app_user_username"%', 'username is lower case only');
SELECT throws_like($$SELECT pg_temp.add_user('student_a', p_email => 'other@tua.edu')$$,
  '%"uq_app_user_username"%', 'username is unique within an institution');
SELECT lives_ok($$SELECT pg_temp.add_user('student_a', p_email => 'student_a2@tub.edu', p_institution => 'TUB')$$,
  'the same username is allowed in another institution');

-- full name
SELECT lives_ok($$SELECT pg_temp.add_user('name1', 'O''Brien-Smith')$$, 'apostrophes and hyphens are accepted');
SELECT lives_ok($$SELECT pg_temp.add_user('name2', 'Md. Rahim Uddin')$$, '"Md." with a period is accepted');
SELECT lives_ok($$SELECT pg_temp.add_user('name3', 'মাহির লাবিব')$$, 'Bangla script is accepted');
SELECT throws_like($$SELECT pg_temp.add_user('name4', 'R2D2')$$, '%"ck_app_user_full_name"%', 'digits are rejected');
SELECT throws_like($$SELECT pg_temp.add_user('name5', ' Padded')$$, '%"ck_app_user_full_name"%', 'leading spaces are rejected');
SELECT throws_like($$SELECT pg_temp.add_user('name6', 'A')$$, '%"ck_app_user_full_name"%', 'one character is too short');
SELECT throws_like($$SELECT pg_temp.add_user('name7', '.Dot')$$, '%"ck_app_user_full_name"%', 'must start with a letter');

-- email
SELECT throws_like($$SELECT pg_temp.add_user('mail1', p_email => 'not-an-email')$$,
  '%"ck_app_user_email"%', 'email format is checked');
SELECT throws_like($$SELECT pg_temp.add_user('mail2', p_email => 'STUDENT_A@TUA.EDU')$$,
  '%"uq_app_user_email"%', 'emails are unique, case-insensitively');

-- email domain (SRS 8.1.4, FR-AUTH-02; trg_app_user_email_domain), for every
-- account with an institution, not only at sign-up
SELECT throws_ok($$SELECT pg_temp.add_user('dom1', p_email => 'dom1@tub.edu')$$,
  '22023', 'The email address must end in @tua.edu', 'an email on another institution''s domain is refused');
SELECT throws_ok($$SELECT pg_temp.add_user('dom2', p_email => 'dom2@gmail.com', p_role => 'AUTHORITY')$$,
  '22023', 'The email address must end in @tua.edu', 'staff emails are checked too');
SELECT lives_ok($$SELECT pg_temp.add_user('dom3', p_email => 'Dom3@TUA.EDU')$$,
  'the domain is matched case-insensitively');
SELECT throws_ok($$UPDATE app_user SET email = 'student_a@tub.edu' WHERE username = 'student_a'$$,
  '22023', 'The email address must end in @tua.edu', 'an email cannot be changed to another domain');
INSERT INTO institution_domain VALUES (pg_temp.inst('TUA'), 'tua.ac.bd');
SELECT throws_ok($$SELECT pg_temp.add_user('dom4', p_email => 'dom4@x.edu')$$,
  '22023', 'The email address must end in @tua.ac.bd or @tua.edu', 'the message lists every allowed domain');
INSERT INTO institution (name, short_code) VALUES ('No Domains University', 'NDU');
SELECT throws_ok($$SELECT pg_temp.add_user('dom5', p_institution => 'NDU')$$,
  '22023', 'This institution has no email domains yet, so it cannot have accounts',
  'an institution without domains cannot have accounts');

-- roles
SELECT throws_like($$SELECT pg_temp.add_user('sys1', p_role => 'SYSTEM')$$,
  '%"ck_app_user_not_system"%', 'no user may have the SYSTEM role');
SELECT lives_ok($$INSERT INTO app_user (institution_id, username, full_name, email, role)
                  VALUES (NULL, 'operator', 'Platform Operator', 'op@clearissue.test', 'PLATFORM_OPERATOR')$$,
  'a platform operator has no institution');
SELECT throws_like($$SELECT pg_temp.add_user('op2', p_role => 'PLATFORM_OPERATOR')$$,
  '%"ck_app_user_operator_no_tenant"%', 'a platform operator cannot belong to an institution');
SELECT throws_like($$INSERT INTO app_user (institution_id, username, full_name, email) VALUES (NULL, 'orphan', 'Orphan User', 'orphan@test.edu')$$,
  '%"ck_app_user_operator_no_tenant"%', 'everyone else must belong to an institution');
SELECT throws_like($$SELECT pg_temp.add_user('mgr1', p_role => 'MANAGEMENT')$$,
  '%"ck_app_user_staff_department"%', 'Management needs a department');
SELECT throws_like($$SELECT pg_temp.add_user('wrk1', p_role => 'WORKER', p_department => pg_temp.dept('TUB', 'Facilities'))$$,
  '%"fk_app_user_department"%', 'a worker''s department must be in the same institution');
SELECT throws_like($$SELECT pg_temp.add_user('mem1', p_role => 'AUTHORITY', p_member => 'STAFF')$$,
  '%"ck_app_user_member_type"%', 'member type is for complainants only');
SELECT throws_like($$SELECT pg_temp.add_user('sen1', p_role => 'COMPLAINANT', p_sensitive => true)$$,
  '%"ck_app_user_sensitive_reviewer"%', 'only Authority users can be sensitive reviewers');
SELECT throws_like($$SELECT pg_temp.add_user('act1', p_status => 'ACTIVE')$$,
  '%"ck_app_user_password_when_active"%', 'an active user needs a password hash');

-- worker_skill
SELECT throws_like($$INSERT INTO worker_skill VALUES (pg_temp.inst('TUA'), pg_temp.usr('worker_a'), pg_temp.cat('TUB', 'Electrical'))$$,
  '%"fk_worker_skill_category"%', 'a skill cannot use another institution''s category');
SELECT throws_like($$INSERT INTO worker_skill VALUES (pg_temp.inst('TUA'), pg_temp.usr('worker_b'), pg_temp.cat('TUA', 'Electrical'))$$,
  '%"fk_worker_skill_user"%', 'a skill cannot be given to another institution''s worker');

SELECT * FROM finish();
ROLLBACK;
