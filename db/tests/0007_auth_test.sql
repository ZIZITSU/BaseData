-- Sign-up, email codes, sign-in, lockout, sessions and emailed links
-- (S1-02; FR-AUTH-01..07/12, FR-PRV-07, NFR-SEC-04).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(66);

INSERT INTO institution_domain (institution_id, domain) VALUES (pg_temp.inst('TUA'), 'tua.edu');

-- A fixed fake hash; the API makes real Argon2id hashes.
CREATE FUNCTION pg_temp.register(p_username text, p_email text, p_privacy boolean DEFAULT true,
                                 p_institution text DEFAULT 'TUA') RETURNS bigint LANGUAGE sql AS $$
  SELECT register_complainant(pg_temp.inst(p_institution), p_username, '  Nadia   Rahman ', p_email,
                              '$argon2id$fake', p_privacy)
$$;

-- list_institutions
UPDATE institution SET status = 'SUSPENDED' WHERE short_code = 'TUB';
SELECT ok(EXISTS (SELECT 1 FROM list_institutions() WHERE short_code = 'TUA')
          AND NOT EXISTS (SELECT 1 FROM list_institutions() WHERE short_code = 'TUB'),
  'the sign-up list shows active institutions only');

-- register_complainant (FR-AUTH-01/02, FR-PRV-07)
SELECT lives_ok($$SELECT pg_temp.register('nadia', 'Nadia@TUA.edu')$$, 'a complainant registers with an institutional email');
SELECT results_eq(
  $$SELECT role::text, status::text, full_name::text, privacy_accepted_at IS NOT NULL FROM app_user WHERE username = 'nadia'$$,
  $$VALUES ('COMPLAINANT', 'PENDING_VERIFICATION', 'Nadia Rahman', true)$$,
  'the new account is a pending complainant with a normalised name and recorded consent');
SELECT throws_ok($$SELECT pg_temp.register('nadia2', 'nadia2@gmail.com')$$,
  '22023', 'Use your Test University A email address', 'an email outside the institution''s domains is refused');
SELECT throws_ok($$SELECT pg_temp.register('nadia3', 'not-an-email')$$,
  '22023', 'Please enter a valid email address', 'an invalid email is refused');
SELECT throws_ok($$SELECT pg_temp.register('nadia4', 'nadia4@tua.edu', false)$$,
  '22023', 'Please accept the privacy policy to continue', 'sign-up needs privacy-policy consent');
SELECT throws_ok($$SELECT pg_temp.register('nadia5', 'nadia5@tua.edu', true, 'TUB')$$,
  '22023', 'Please select your institution', 'a suspended institution accepts no sign-ups');
SELECT throws_like($$SELECT pg_temp.register('nadia6', 'NADIA@tua.edu')$$,
  '%"uq_app_user_email"%', 'an email can register only once');
SELECT throws_like($$SELECT pg_temp.register('Nadia', 'nadia7@tua.edu')$$,
  '%"uq_app_user_username"%', 'usernames are stored lower-case and must be unique');
UPDATE institution SET status = 'ACTIVE' WHERE short_code = 'TUB';

-- issue_email_otp / verify_email_otp (FR-AUTH-03)
CREATE TEMP TABLE code AS SELECT issue_email_otp('nadia@tua.edu') AS value;
SELECT matches((SELECT value FROM code), '^[0-9]{6}$', 'a 6-digit code is issued');
SELECT is((SELECT expires_at - created_at FROM email_otp WHERE user_id = pg_temp.usr('nadia')),
  interval '10 minutes', 'the code is valid for 10 minutes');
SELECT ok((SELECT code_hash <> (SELECT value FROM code) FROM email_otp WHERE user_id = pg_temp.usr('nadia')),
  'only a hash of the code is stored');
SELECT throws_ok($$SELECT issue_email_otp('nadia@tua.edu')$$, '54000',
  'Please wait a minute before asking for a new code', 'a new code needs a 60-second wait');
SELECT is(issue_email_otp('nobody@tua.edu'), NULL, 'an unknown email gets no code (and no error)');

SELECT is(verify_email_otp('nadia@tua.edu', '000000x'), NULL, 'a wrong code is refused');
SELECT is((SELECT attempts FROM email_otp WHERE user_id = pg_temp.usr('nadia') AND used_at IS NULL), 1::smallint,
  'a wrong code uses up an attempt');
SELECT is(verify_email_otp('NADIA@tua.edu', (SELECT value FROM code)), pg_temp.usr('nadia'),
  'the right code verifies the email');
SELECT results_eq($$SELECT status::text, email_verified_at IS NOT NULL FROM app_user WHERE username = 'nadia'$$,
  $$VALUES ('ACTIVE', true)$$, 'a verified account is active');
SELECT is(verify_email_otp('nadia@tua.edu', (SELECT value FROM code)), NULL, 'a code works only once');

-- Five wrong attempts end a code; an expired code fails.
SELECT pg_temp.register('rafi', 'rafi@tua.edu');
TRUNCATE code;
INSERT INTO code SELECT issue_email_otp('rafi@tua.edu');
SELECT verify_email_otp('rafi@tua.edu', 'wrong') FROM generate_series(1, 5);
SELECT is(verify_email_otp('rafi@tua.edu', (SELECT value FROM code)), NULL,
  'after 5 wrong attempts even the right code is refused');
UPDATE email_otp SET created_at = now() - interval '2 minutes', expires_at = now() - interval '1 second'
WHERE user_id = pg_temp.usr('rafi');
TRUNCATE code;
INSERT INTO code SELECT issue_email_otp('rafi@tua.edu');
SELECT is((SELECT count(*)::int FROM email_otp WHERE user_id = pg_temp.usr('rafi') AND used_at IS NULL), 1,
  'a new code ends the earlier ones');
UPDATE email_otp SET expires_at = now() - interval '1 second', created_at = now() - interval '11 minutes'
WHERE user_id = pg_temp.usr('rafi') AND used_at IS NULL;
SELECT is(verify_email_otp('rafi@tua.edu', (SELECT value FROM code)), NULL, 'an expired code is refused');
-- At most 5 codes per hour.
UPDATE email_otp SET created_at = now() - interval '30 minutes', expires_at = now() - interval '20 minutes'
WHERE user_id = pg_temp.usr('rafi');
INSERT INTO email_otp (user_id, code_hash, created_at, expires_at)
SELECT pg_temp.usr('rafi'), repeat('0', 64), now() - interval '30 minutes', now() - interval '20 minutes'
FROM generate_series(1, 3);
SELECT throws_ok($$SELECT issue_email_otp('rafi@tua.edu')$$, '54000',
  'Too many codes requested. Please try again in an hour', 'at most 5 codes an hour');

-- find_sign_in_account (FR-AUTH-04)
SELECT is((SELECT user_id FROM find_sign_in_account(' NADIA@tua.edu ')), pg_temp.usr('nadia'),
  'an account is found by email, ignoring case and spaces');
SELECT is((SELECT user_id FROM find_sign_in_account('Nadia')), pg_temp.usr('nadia'),
  'an account is found by username');
INSERT INTO app_user (institution_id, username, full_name, email)
VALUES (pg_temp.inst('TUA'), 'twin', 'Twin Alpha', 'twin@tua.edu'),
       (pg_temp.inst('TUB'), 'twin', 'Twin Beta', 'twin@tub.edu');
SELECT is_empty($$SELECT * FROM find_sign_in_account('twin')$$,
  'a username used in two institutions finds nothing (use the email instead)');
SELECT is_empty($$SELECT * FROM find_sign_in_account('ghost@tua.edu')$$, 'an unknown email finds nothing');

-- record_failed_sign_in (FR-AUTH-05)
SELECT is(record_failed_sign_in(pg_temp.usr('nadia')), 'FAILED', 'a wrong password counts as a failure');
SELECT is((SELECT failed_sign_in_count FROM app_user WHERE username = 'nadia' AND institution_id = pg_temp.inst('TUA')),
  1::smallint, 'failures are counted');
SELECT record_failed_sign_in(pg_temp.usr('nadia')) FROM generate_series(1, 3);
SELECT is(record_failed_sign_in(pg_temp.usr('nadia')), 'LOCKED_NOW', 'the 5th failure in a row locks the account');
SELECT ok((SELECT locked_until BETWEEN now() + interval '14 minutes' AND now() + interval '15 minutes'
           FROM app_user WHERE user_id = pg_temp.usr('nadia')), 'the lock lasts 15 minutes');
SELECT is(record_failed_sign_in(pg_temp.usr('nadia')), 'LOCKED', 'failures during the lock change nothing');
SELECT is((SELECT count(*)::int FROM action_log
           WHERE actor_id = pg_temp.usr('nadia') AND action_type = 'SIGN_IN' AND details ->> 'success' = 'false'), 5,
  'each failure before the lock is logged (NFR-SEC-09)');

-- create_session (NFR-SEC-04)
SELECT throws_ok($$SELECT create_session(pg_temp.usr('nadia'), repeat('1', 64), false)$$,
  '28000', 'This account is locked after 5 failed sign-ins. Try again in 15 minutes', 'a locked account cannot sign in');
UPDATE app_user SET locked_until = now() - interval '1 second' WHERE user_id = pg_temp.usr('nadia');
SELECT ok((SELECT e BETWEEN now() + interval '23 hours 59 minutes' AND now() + interval '24 hours'
           FROM (SELECT create_session(pg_temp.usr('nadia'), repeat('1', 64), false) AS e) AS s),
  'a complainant session lasts 24 hours');
SELECT is((SELECT failed_sign_in_count FROM app_user WHERE user_id = pg_temp.usr('nadia')), 0::smallint,
  'signing in clears the failure count');
SELECT ok(create_session(pg_temp.usr('nadia'), repeat('2', 64), true) > now() + interval '6 days',
  '"remember me" keeps a complainant signed in for 7 days');
SELECT throws_like($$SELECT create_session(pg_temp.usr('rafi'), repeat('3', 64), false)$$,
  'Please verify your email address first', 'an unverified account cannot sign in');
UPDATE app_user SET status = 'ACTIVE', password_hash = '$argon2id$fake' WHERE username IN ('reviewer_a', 'student_b');
SELECT ok(create_session(pg_temp.usr('reviewer_a'), repeat('4', 64), true) <= now() + interval '12 hours',
  'staff sessions last at most 12 hours, even with "remember me"');
UPDATE institution SET status = 'SUSPENDED' WHERE short_code = 'TUB';
SELECT throws_like($$SELECT create_session(pg_temp.usr('student_b'), repeat('5', 64), false)$$,
  '%suspended%', 'users of a suspended institution cannot sign in (FR-TEN-02)');
UPDATE institution SET status = 'ACTIVE' WHERE short_code = 'TUB';

-- start_request
SELECT is((SELECT user_id FROM start_request(repeat('1', 64))), pg_temp.usr('nadia'), 'a valid session identifies the user');
SELECT is(app_role(), 'COMPLAINANT'::user_role, 'start_request sets the request context');
SELECT is_empty($$SELECT * FROM start_request(repeat('9', 64))$$, 'an unknown token identifies no one');
UPDATE user_session SET last_seen_at = now() - interval '31 minutes' WHERE token_hash = repeat('4', 64);
SELECT is_empty($$SELECT * FROM start_request(repeat('4', 64))$$, 'a staff session ends after 30 minutes idle');
UPDATE user_session SET last_seen_at = now() - interval '5 hours' WHERE token_hash = repeat('2', 64);
SELECT isnt_empty($$SELECT * FROM start_request(repeat('2', 64))$$, 'a complainant session has no idle limit');
UPDATE user_session SET created_at = now() - interval '2 days', expires_at = now() - interval '1 second'
WHERE token_hash = repeat('2', 64);
SELECT is_empty($$SELECT * FROM start_request(repeat('2', 64))$$, 'an expired session identifies no one');

-- end_session / end_all_sessions (FR-AUTH-12)
SELECT create_session(pg_temp.usr('nadia'), repeat('6', 64), false);
SELECT end_session(repeat('1', 64));
SELECT is_empty($$SELECT * FROM start_request(repeat('1', 64))$$, 'a signed-out session no longer works');
SELECT isnt_empty($$SELECT * FROM start_request(repeat('6', 64))$$, 'signing out of one browser keeps the others');
SELECT is(end_all_sessions(), 1, 'sign out of all devices ends every open session');
SELECT is_empty($$SELECT * FROM start_request(repeat('6', 64))$$, 'no session survives "sign out of all devices"');
SELECT throws_ok($$SELECT pg_temp.exec_as(NULL, 'SELECT end_all_sessions()')$$, '28000', NULL,
  'sign out of all devices needs a signed-in user');
UPDATE app_user SET status = 'DEACTIVATED' WHERE username = 'reviewer_a';
SELECT create_session(pg_temp.usr('student_b'), repeat('7', 64), false);
UPDATE app_user SET status = 'DEACTIVATED' WHERE username = 'student_b';
SELECT is_empty($$SELECT * FROM start_request(repeat('7', 64))$$, 'a deactivated user''s session stops working');

-- Password reset links (FR-AUTH-06)
SELECT is((SELECT lower(email::text) FROM request_password_reset('nadia@tua.edu', repeat('a', 64))), 'nadia@tua.edu',
  'a reset link is issued for a known email');
SELECT is_empty($$SELECT * FROM request_password_reset('ghost@tua.edu', repeat('b', 64))$$,
  'an unknown email gets no link (and no error)');
SELECT is((SELECT expires_at - created_at FROM account_token WHERE token_hash = repeat('a', 64)), interval '30 minutes',
  'a reset link is valid for 30 minutes');
SELECT create_session(pg_temp.usr('nadia'), repeat('8', 64), false);
SELECT is((SELECT purpose::text FROM redeem_account_token(repeat('a', 64), '$argon2id$new')), 'PASSWORD_RESET',
  'the link sets a new password');
SELECT results_eq($$SELECT password_hash::text FROM app_user WHERE user_id = pg_temp.usr('nadia')$$,
  $$VALUES ('$argon2id$new')$$, 'the new password hash is stored');
SELECT is_empty($$SELECT * FROM start_request(repeat('8', 64))$$, 'a password reset ends the user''s other sessions');
SELECT throws_ok($$SELECT * FROM redeem_account_token(repeat('a', 64), '$argon2id$again')$$,
  '22023', 'This link is invalid or has expired', 'a link works only once');

-- Invitations (FR-TEN-07)
INSERT INTO app_user (institution_id, username, full_name, email, role)
VALUES (pg_temp.inst('TUA'), 'new_reviewer', 'New Reviewer', 'new_reviewer@tua.edu', 'AUTHORITY');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_a', 'SELECT issue_invitation(%s, repeat(''c'', 64))')$$,
                        pg_temp.usr('new_reviewer')),
  '42501', NULL, 'only an Admin can send invitations');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('platform_op', 'SELECT issue_invitation(%s, repeat(''c'', 64))')$$,
                        pg_temp.usr('new_reviewer')),
  '42501', NULL, 'the Platform Operator invites only institution Admins');
SELECT pg_temp.exec_as('admin_a', format('SELECT issue_invitation(%s, repeat(''c'', 64))', pg_temp.usr('new_reviewer')));
SELECT is((SELECT expires_at - created_at FROM account_token WHERE token_hash = repeat('c', 64)), interval '7 days',
  'an invitation is valid for 7 days');
SELECT results_eq($$SELECT purpose::text, email::text FROM describe_account_token(repeat('c', 64))$$,
  $$VALUES ('INVITATION', 'new_reviewer@tua.edu')$$, 'a valid link says who it is for');
SELECT pg_temp.exec_as('admin_a', format('SELECT issue_invitation(%s, repeat(''d'', 64))', pg_temp.usr('new_reviewer')));
SELECT is_empty($$SELECT * FROM describe_account_token(repeat('c', 64))$$, 'a new invitation ends the older one');
SELECT * FROM redeem_account_token(repeat('d', 64), '$argon2id$staff');
SELECT results_eq($$SELECT status::text, email_verified_at IS NOT NULL FROM app_user WHERE username = 'new_reviewer'$$,
  $$VALUES ('ACTIVE', true)$$, 'accepting an invitation activates the account');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('admin_a', 'SELECT issue_invitation(%s, repeat(''e'', 64))')$$,
                        pg_temp.usr('new_reviewer')),
  '55000', NULL, 'no invitation for someone who has already accepted');

SELECT * FROM finish();
ROLLBACK;
