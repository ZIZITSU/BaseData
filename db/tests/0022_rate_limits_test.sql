-- Rate limits (TH-03; NFR-SEC-06).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(7);
SET CONSTRAINTS ALL IMMEDIATE;

SET LOCAL ROLE clearissue_app;
SELECT check_rate_limit('sign_in', '10.0.0.1') FROM generate_series(1, 10);
RESET ROLE;
SELECT is((SELECT hits FROM rate_limit WHERE bucket = 'sign_in' AND client_key = '10.0.0.1'), 10,
  'each request is counted per bucket and address');
SELECT throws_ok($$SELECT check_rate_limit('sign_in', '10.0.0.1')$$,
  '54000', 'Too many attempts. Please wait a few minutes and try again', 'the 11th sign-in in a minute is refused');
SELECT lives_ok($$SELECT check_rate_limit('sign_in', '10.0.0.2')$$, 'another address is counted on its own');
SELECT lives_ok($$SELECT check_rate_limit('sign_up', '10.0.0.1')$$, 'and so is another bucket');
UPDATE rate_limit SET window_start = now() - interval '61 seconds' WHERE client_key = '10.0.0.1' AND bucket = 'sign_in';
SELECT lives_ok($$SELECT check_rate_limit('sign_in', '10.0.0.1')$$, 'a new window starts after the old one ends');
SELECT throws_ok($$SELECT check_rate_limit('no_such_bucket', '10.0.0.1')$$,
  'P0001', 'Unknown rate limit bucket no_such_bucket', 'an unknown bucket is a bug, not a limit');

-- Comments: 20 in 10 minutes per author.
INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
SELECT pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a'), 'PRIVATE', 'Any news on this?'
FROM generate_series(1, 20);
SELECT throws_ok($$INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
                   VALUES (pg_temp.inst('TUA'), pg_temp.cmp('TUA-2026-000001'), pg_temp.usr('student_a'), 'PRIVATE', 'Hello?')$$,
  '54000', NULL, 'trg_comment_rate_limit: the 21st comment in 10 minutes is refused');

SELECT * FROM finish();
ROLLBACK;
