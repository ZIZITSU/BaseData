-- S1-05 demo (Mahir Labib): filing, receipt hash, sensitive -> private,
-- revisions, withdraw, and the rules the database enforces.
--
-- Run it on the dev database (start the stack first with npm run dev):
--   docker compose exec -T db psql < docs/demo/s1-05-demo.sql
--
-- Everything runs in one transaction that is rolled back at the end, so the
-- demo leaves no data behind and can be run again and again.
-- It acts exactly as the API does: as the clearissue_app role (row-level
-- security on) with the signed-in user's request context.

\set ON_ERROR_ROLLBACK on
\set ON_ERROR_STOP off
\pset footer off

BEGIN;

-- Act as the development student, the way start_request() does for the API.
SELECT set_config('app.user_id', user_id::text, true),
       set_config('app.institution_id', institution_id::text, true),
       set_config('app.role', role::text, true)
FROM app_user WHERE username = 'student' \gset
SET LOCAL ROLE clearissue_app;

\echo
\echo '=== 1. File a complaint (CALL submit_complaint) ==='
CALL submit_complaint(2, 'Projector broken in room 204',
  'The projector in room 204 shows no picture at all since last week.',
  'Room 204', 'PUBLIC', false, NULL, NULL) \gset
SELECT public_ref, status, visibility, receipt_hash
FROM complaint WHERE complaint_id = :p_complaint_id;

\echo '=== 2. Revision 1 keeps the original, and the filing is logged ==='
SELECT revision_no, title, edited_at FROM complaint_revision WHERE complaint_id = :p_complaint_id;
SELECT action_type, new_status, actor_role FROM action_log WHERE complaint_id = :p_complaint_id;

\echo '=== 3. Anyone can re-compute the receipt hash from revision 1 (proof it was not changed) ==='
SELECT c.receipt_hash = encode(digest(jsonb_build_object(
         'public_ref', c.public_ref, 'title', r.title, 'description', r.description,
         'category_id', r.category_id, 'location', r.location,
         'submitted_at', to_char(r.edited_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
       )::text, 'sha256'), 'hex') AS hash_matches
FROM complaint c JOIN complaint_revision r USING (complaint_id)
WHERE c.complaint_id = :p_complaint_id AND r.revision_no = 1;

\echo '=== 4. A sensitive category (Harassment) is forced PRIVATE by trg_new_complaint, even when PUBLIC is asked ==='
CALL submit_complaint(7, 'Harassment near the library',
  'A group of seniors keeps harassing first-year students near the library.',
  NULL, 'PUBLIC', false, NULL, NULL) \gset s_
SELECT public_ref, visibility FROM complaint WHERE complaint_id = :s_p_complaint_id;

\echo '=== 5. Edit while SUBMITTED: a new revision, the old one stays ==='
CALL edit_complaint(:p_complaint_id, 'Projector and screen broken in room 204',
  'Neither the projector nor the screen in room 204 works since last week.', 2, 'Room 204');
SELECT revision_no, title FROM complaint_revision WHERE complaint_id = :p_complaint_id ORDER BY revision_no;

\echo '=== 6. The database refuses bad input (expect an ERROR: title too short) ==='
CALL submit_complaint(2, 'Too short', 'The projector in room 204 shows no picture at all.', NULL, 'PUBLIC', false, NULL, NULL);

\echo '=== 7. After review starts, the complainant can no longer edit (expect an ERROR) ==='
-- The reviewer claims it. (Switching user needs the owner role for a moment:
-- as the student, row-level security hides the reviewer's account.)
RESET ROLE;
SELECT set_config('app.user_id', user_id::text, true), set_config('app.role', role::text, true)
FROM app_user WHERE username = 'authority' \gset
SET LOCAL ROLE clearissue_app;
CALL claim_complaint(:p_complaint_id);
RESET ROLE;
SELECT set_config('app.user_id', user_id::text, true), set_config('app.role', role::text, true)
FROM app_user WHERE username = 'student' \gset
SET LOCAL ROLE clearissue_app;
SELECT public_ref, status FROM complaint WHERE complaint_id = :p_complaint_id;
CALL edit_complaint(:p_complaint_id, 'Trying to change it after review started',
  'This edit must be refused because the review has already started.', 2, NULL);

\echo '=== 8. Withdraw before review: status WITHDRAWN, nothing deleted ==='
CALL withdraw_complaint(:s_p_complaint_id);
SELECT public_ref, status FROM complaint WHERE complaint_id = :s_p_complaint_id;

\echo '=== 9. Rate limit: at most 10 complaints in 24 hours (8 more succeed, then expect an ERROR) ==='
DO $$
DECLARE
  v_id  bigint;
  v_ref varchar;
BEGIN
  FOR i IN 1..8 LOOP
    v_id := NULL;
    v_ref := NULL;
    CALL submit_complaint(2, 'Broken chair number ' || i, 'A chair in the classroom is broken and unsafe to sit on.',
                          NULL, 'PRIVATE', false, v_id, v_ref);
  END LOOP;
END $$;
CALL submit_complaint(2, 'The eleventh complaint', 'This one is refused: ten complaints were filed in 24 hours.', NULL, 'PRIVATE', false, NULL, NULL);

\echo '=== 10. "My complaints": the student sees only their own (row-level security) ==='
SELECT count(*) AS complaints_visible_to_student FROM complaint;

ROLLBACK;
\echo 'Rolled back: the demo left no data behind.'
