-- Tamper-evident action log, timeline and receipt check (S3-03; FR-AUD-01..08, UC-09).
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(30);
-- Run trg_notify (deferred to commit) at once, so TRUNCATE below finds no
-- pending trigger events.
SET CONSTRAINTS ALL IMMEDIATE;

UPDATE app_user SET status = 'ACTIVE', password_hash = 'test' WHERE institution_id IS NOT NULL;
UPDATE category SET default_department_id = pg_temp.dept('TUA', 'Facilities') WHERE category_id = pg_temp.cat('TUA', 'Electrical');

-- A real filing (so the receipt hash is the one submit_complaint makes),
-- then claimed and approved, with a private and an internal message.
SELECT pg_temp.exec_as('student_a', format('CALL submit_complaint(%s, %L, %L, %L, %L, true)',
  pg_temp.cat('TUA', 'Electrical'), 'Socket sparks in lab 3', 'The socket by the window sparks when used.', 'Lab 3', 'PUBLIC'));
CREATE TEMP TABLE f AS SELECT complaint_id AS id, public_ref AS ref, receipt_hash AS hash
  FROM complaint ORDER BY complaint_id DESC LIMIT 1;
SELECT pg_temp.exec_as('reviewer_a', format('CALL claim_complaint(%s)', (SELECT id FROM f)));
SELECT pg_temp.exec_as('reviewer_a', format('CALL review_complaint(%s, %L, NULL, %s, %L)',
  (SELECT id FROM f), 'APPROVED', pg_temp.dept('TUA', 'Facilities'), 'MEDIUM'));
SELECT pg_temp.exec_as('reviewer_a', format('SELECT add_comment(%s, %L, %L)', (SELECT id FROM f), 'INTERNAL', 'Check the wiring first'));
SELECT pg_temp.exec_as('student_a', format('SELECT add_amendment(%s, %L)', (SELECT id FROM f), 'It happens every day'));

CREATE FUNCTION pg_temp.tl(p_username text) RETURNS SETOF text LANGUAGE plpgsql AS $$
DECLARE
  v_id bigint := (SELECT id FROM f);
BEGIN
  PERFORM pg_temp.set_context(p_username);
  SET LOCAL ROLE clearissue_app;
  RETURN QUERY SELECT action_type::text FROM complaint_timeline(v_id);
  RESET ROLE;
END;
$$;


-- trg_log_hash (FR-AUD-03)
SELECT ok((SELECT bool_and(prev_hash ~ '^[0-9a-f]{64}$' AND entry_hash ~ '^[0-9a-f]{64}$') FROM action_log),
  'every entry has both hashes');
SELECT is((SELECT count(*)::int FROM (
             SELECT prev_hash, lag(entry_hash, 1, log_genesis_hash()) OVER (PARTITION BY institution_id ORDER BY log_id) AS before
             FROM action_log) x WHERE prev_hash <> before::bpchar), 0,
  'each entry''s prev_hash is the previous entry''s hash in its institution');
SELECT ok((SELECT bool_and(entry_hash = log_entry_hash(prev_hash, action_log)) FROM action_log),
  'entry_hash = SHA-256(prev_hash || canonical entry)');
SELECT is(verify_log_chain(pg_temp.inst('TUA')), NULL, 'the chain verifies');
SELECT is(verify_log_chain(pg_temp.inst('TUB')), NULL, 'each institution has its own chain');

-- trg_log_locked (FR-AUD-02): not even the owner
SELECT throws_ok($$UPDATE action_log SET details = '{}'$$, '42501', 'The action log cannot be changed or deleted',
  'the owner cannot change an entry');
SELECT throws_ok($$DELETE FROM action_log$$, '42501', NULL, 'nor delete one');
SELECT throws_ok($$TRUNCATE action_log CASCADE$$, '42501', NULL, 'nor empty the log');
SELECT throws_ok($$SELECT pg_temp.exec_as('admin_a', 'DELETE FROM action_log')$$, '42501', NULL,
  'the API role has no DELETE at all');

-- verify_log_chain finds tampering done around the triggers. Each tamper
-- is undone with ROLLBACK TO SAVEPOINT; the results are kept in psql
-- variables and tested afterwards (a rollback would also undo pgTAP's
-- record of a test).
SELECT log_id AS approved_id FROM action_log WHERE complaint_id = (SELECT id FROM f) AND action_type = 'APPROVED' \gset
SAVEPOINT tamper;
SET LOCAL session_replication_role = replica;
UPDATE action_log SET details = '{"note": "rewritten"}' WHERE log_id = :approved_id;
SET LOCAL session_replication_role = DEFAULT;
SELECT verify_log_chain(pg_temp.inst('TUA')) AS found_rewrite,
       pg_temp.value_as('admin_a', 'SELECT broken_log_id FROM check_log_chain()') AS admin_found \gset
ROLLBACK TO SAVEPOINT tamper;
SELECT is(:'found_rewrite'::text, :'approved_id'::text, 'a rewritten entry is found');
SELECT is(:'admin_found'::text, :'approved_id'::text, 'and reported to the Institution Admin''s check');

SAVEPOINT tamper;
SET LOCAL session_replication_role = replica;
DELETE FROM action_log WHERE log_id = (SELECT log_id FROM action_log WHERE complaint_id = (SELECT id FROM f)
                                       ORDER BY log_id DESC OFFSET 1 LIMIT 1);
SET LOCAL session_replication_role = DEFAULT;
SELECT verify_log_chain(pg_temp.inst('TUA')) IS NOT NULL AS found_delete \gset
ROLLBACK TO SAVEPOINT tamper;
SELECT ok(:'found_delete'::boolean, 'a deleted entry breaks the chain');

-- check_log_chain, check_log_chains_daily (FR-AUD-04/05)
SELECT results_eq($$SELECT pg_temp.value_as('admin_a', 'SELECT row(broken_log_id IS NULL, head_hash)::text FROM check_log_chain()')$$,
  format('VALUES (%L)', row(true, (SELECT entry_hash FROM action_log WHERE institution_id = pg_temp.inst('TUA') ORDER BY log_id DESC LIMIT 1))::text),
  'the admin''s check records an intact chain and its head hash');
SELECT throws_ok($$SELECT pg_temp.value_as('manager_a', 'SELECT check_log_chain()')$$, '42501', NULL, 'only the admin checks on demand');
SELECT is(pg_temp.value_as('admin_a', 'SELECT count(*) FROM log_chain_check'), '1', 'the admin reads the checks of their institution');
SELECT is(pg_temp.value_as('manager_a', 'SELECT count(*) FROM log_chain_check'), '0', 'nobody else does');
CALL check_log_chains_daily();
SELECT is((SELECT count(*)::int FROM log_chain_check WHERE institution_id = pg_temp.inst('TUB')), 1,
  'the daily check covers an institution not checked today');
SELECT is((SELECT count(*)::int FROM log_chain_check WHERE institution_id = pg_temp.inst('TUA')), 1,
  'and skips one already checked');
CALL check_log_chains_daily();
SELECT is((SELECT count(*)::int FROM log_chain_check), (SELECT count(*)::int FROM institution), 'once a day only');
SELECT lives_ok($$SELECT pg_temp.exec_as('student_a', 'CALL run_timers()')$$, 'run_timers includes the daily check');

-- complaint_timeline (FR-AUD-08)
SELECT results_eq($$SELECT * FROM pg_temp.tl('student_a')$$,
  $$VALUES ('SUBMITTED'), ('APPROVED'), ('AMENDED')$$,
  'the complainant sees their complaint''s steps, but not the claim or the internal note');
SELECT is(pg_temp.value_as('student_a', format('SELECT count(*) FROM complaint_timeline(%s) WHERE details <> %L', (SELECT id FROM f), '{}')),
  '0', 'and no details (they can hold internal notes)');
SELECT results_eq($$SELECT * FROM pg_temp.tl('reviewer_a')$$,
  $$VALUES ('SUBMITTED'), ('CLAIMED'), ('APPROVED'), ('COMMENTED'), ('AMENDED')$$,
  'the Authority sees every entry');
SELECT is(pg_temp.value_as('reviewer_a', format('SELECT actor_name FROM complaint_timeline(%s) WHERE action_type = %L', (SELECT id FROM f), 'SUBMITTED')),
  'Student Alpha', 'with the anonymous complainant''s name (BR-07)');
SELECT is(pg_temp.value_as('manager_a', format('SELECT coalesce(actor_name, %L) FROM complaint_timeline(%s) WHERE action_type = %L', 'hidden', (SELECT id FROM f), 'SUBMITTED')),
  'hidden', 'Management does not');
SELECT throws_ok(format('SELECT pg_temp.value_as(%L, %L)', 'worker_a', format('SELECT count(*) FROM complaint_timeline(%s)', (SELECT id FROM f))),
  'P0002', 'Complaint not found', 'out of scope looks like missing');

-- verify_receipt (FR-AUD-06, UC-09), signed out
SELECT results_eq(format('SELECT pg_temp.value_as(NULL, %L)', format('SELECT is_unchanged FROM verify_receipt(%L, %L)', lower((SELECT ref FROM f)), upper((SELECT hash FROM f))::text)),
  $$VALUES ('true')$$, 'a receipt verifies with no sign-in (case and spaces ignored)');
SELECT throws_ok(format('SELECT pg_temp.value_as(NULL, %L)', format('SELECT is_unchanged FROM verify_receipt(%L, %L)', (SELECT ref FROM f), repeat('a', 64))),
  'P0002', 'No complaint matches this receipt', 'a wrong hash looks like an unknown ID');
SELECT throws_ok(format('SELECT pg_temp.value_as(NULL, %L)', format('SELECT is_unchanged FROM verify_receipt(%L, %L)', 'TUA-2026-999999', (SELECT hash FROM f))),
  'P0002', NULL, 'an unknown ID is not found');
SAVEPOINT tamper;
SET LOCAL session_replication_role = replica;
UPDATE complaint_revision SET description = 'The socket by the door sparks when used.' WHERE complaint_id = (SELECT id FROM f) AND revision_no = 1;
SET LOCAL session_replication_role = DEFAULT;
SELECT is_unchanged AS receipt_ok FROM verify_receipt((SELECT ref FROM f), (SELECT hash FROM f)) \gset
ROLLBACK TO SAVEPOINT tamper;
SELECT is(:'receipt_ok'::boolean, false, 'a changed original is reported');

SELECT * FROM finish();
ROLLBACK;
