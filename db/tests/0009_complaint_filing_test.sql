-- Filing, editing and withdrawing complaints, and their attachments
-- (S1-04, S1-05; FR-SUB-02/04/08/09/10/13, BR-02, BR-06). Run as the API role.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(42);

-- File a complaint as p_username; returns its public_ref.
CREATE FUNCTION pg_temp.file(p_username text, p_category bigint, p_title text DEFAULT 'Projector broken in room 204',
                             p_visibility text DEFAULT 'PUBLIC', p_location text DEFAULT ' Room 204 ')
RETURNS text LANGUAGE sql AS $$
  SELECT pg_temp.exec_as(p_username, format('CALL submit_complaint(%s, %L, %L, %L, %L, false)',
    p_category, p_title, '  The projector in room 204 shows no picture at all since last week.  ',
    p_location, p_visibility));
  SELECT public_ref::text FROM complaint ORDER BY complaint_id DESC LIMIT 1;
$$;

CREATE FUNCTION pg_temp.attach(p_username text, p_complaint bigint, p_kind text DEFAULT 'IMAGE',
                               p_mime text DEFAULT 'image/jpeg', p_size integer DEFAULT 1000,
                               p_duration numeric DEFAULT NULL)
RETURNS void LANGUAGE sql AS $$
  SELECT pg_temp.exec_as(p_username, format(
    'SELECT add_attachment(%s, %L, %L, %L, %s, %s, %L, %L)',
    p_complaint, p_kind, 'photo.jpg', p_mime, p_size, coalesce(p_duration::text, 'NULL'),
    gen_random_uuid()::text, repeat('a', 64)))
$$;

-- submit_complaint (FR-SUB-08)
CREATE TEMP TABLE filed AS SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical')) AS ref;
SELECT is((SELECT ref FROM filed), 'TUA-' || to_char(now() AT TIME ZONE 'Asia/Dhaka', 'YYYY') || '-000002',
  'the complaint gets the institution''s next readable ID');
SELECT results_eq(
  $$SELECT status::text, visibility::text, title::text, description, location::text, complainant_id
    FROM complaint WHERE public_ref = (SELECT ref FROM filed)$$,
  $$VALUES ('SUBMITTED', 'PUBLIC', 'Projector broken in room 204',
            'The projector in room 204 shows no picture at all since last week.', 'Room 204', pg_temp.usr('student_a'))$$,
  'it is stored as SUBMITTED for the complainant, with trimmed text');
SELECT results_eq(
  $$SELECT r.revision_no::int, r.title::text = c.title::text FROM complaint_revision r JOIN complaint c USING (complaint_id)
    WHERE c.public_ref = (SELECT ref FROM filed)$$,
  $$VALUES (1, true)$$, 'the original content is kept as revision 1');
SELECT is(
  (SELECT receipt_hash::text FROM complaint WHERE public_ref = (SELECT ref FROM filed)),
  (SELECT encode(digest(jsonb_build_object(
            'public_ref', c.public_ref, 'title', r.title, 'description', r.description,
            'category_id', r.category_id, 'location', r.location,
            'submitted_at', to_char(r.edited_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'))::text, 'sha256'), 'hex')
   FROM complaint c JOIN complaint_revision r USING (complaint_id)
   WHERE c.public_ref = (SELECT ref FROM filed) AND r.revision_no = 1),
  'the receipt hash can be recomputed from revision 1');
SELECT results_eq(
  $$SELECT action_type::text, new_status::text, actor_id FROM action_log
    WHERE complaint_id = pg_temp.cmp((SELECT ref FROM filed))$$,
  $$VALUES ('SUBMITTED', 'SUBMITTED', pg_temp.usr('student_a'))$$, 'filing is logged');
SELECT is(pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical')),
  'TUA-' || to_char(now() AT TIME ZONE 'Asia/Dhaka', 'YYYY') || '-000003', 'IDs keep counting up');
SELECT is(pg_temp.file('student_b', pg_temp.cat('TUB', 'Electrical')),
  'TUB-' || to_char(now() AT TIME ZONE 'Asia/Dhaka', 'YYYY') || '-000001', 'each institution counts separately');

-- BR-06: sensitive categories are always private.
INSERT INTO filed SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Harassment'), 'Repeated verbal abuse in lab', 'PUBLIC');
SELECT is((SELECT visibility::text FROM complaint WHERE public_ref = (SELECT max(ref) FROM filed)),
  'PRIVATE', 'a complaint in a sensitive category is forced private');
DELETE FROM filed WHERE ref = (SELECT max(ref) FROM filed);
UPDATE complaint SET visibility = 'PUBLIC' WHERE category_id = pg_temp.cat('TUA', 'Harassment');
SELECT is((SELECT visibility::text FROM complaint WHERE category_id = pg_temp.cat('TUA', 'Harassment')), 'PRIVATE',
  'and cannot be made public later');

-- Field rules (SRS 8.1.4) and who may file.
SELECT throws_ok($$SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical'), 'Too short')$$,
  '22023', 'Title must be 10–100 characters', 'a title under 10 characters is refused');
SELECT throws_ok($$SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical'), repeat('x', 101))$$,
  '22023', 'Title must be 10–100 characters', 'a title over 100 characters is refused');
SELECT throws_ok($$SELECT pg_temp.file('student_a', pg_temp.cat('TUB', 'Electrical'))$$,
  '22023', 'Please select a category', 'another institution''s category is refused');
SELECT throws_ok($$SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical'), p_location => repeat('x', 151))$$,
  '22023', 'Location is too long', 'a location over 150 characters is refused');
UPDATE category SET is_active = false WHERE category_id = pg_temp.cat('TUA', 'Harassment');
SELECT throws_ok($$SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Harassment'))$$,
  '22023', 'Please select a category', 'an inactive category is refused');
UPDATE category SET is_active = true WHERE category_id = pg_temp.cat('TUA', 'Harassment');
SELECT throws_ok($$SELECT pg_temp.file('reviewer_a', pg_temp.cat('TUA', 'Electrical'))$$,
  '42501', NULL, 'only complainants file complaints');

-- FR-SUB-13: at most 10 filings in 24 hours. student_a has 4 so far (one from the fixture).
SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical')) FROM generate_series(1, 6);
SELECT is((SELECT count(*)::int FROM complaint WHERE complainant_id = pg_temp.usr('student_a')
           AND created_at > now() - interval '24 hours'), 10, 'ten complaints in a day are accepted');
SELECT throws_ok($$SELECT pg_temp.file('student_a', pg_temp.cat('TUA', 'Electrical'))$$,
  '54000', 'You can file at most 10 complaints in 24 hours. Please try again later', 'the eleventh is refused');

-- edit_complaint (FR-SUB-09, BR-02)
SELECT pg_temp.exec_as('student_a', format('CALL edit_complaint(%s, %L, %L, %s, NULL)',
  pg_temp.cmp((SELECT ref FROM filed)), 'Projector and screen broken in 204',
  'Neither the projector nor the motorised screen in room 204 works.', pg_temp.cat('TUA', 'Harassment')));
SELECT results_eq(
  $$SELECT title::text, location IS NULL, visibility::text FROM complaint WHERE public_ref = (SELECT ref FROM filed)$$,
  $$VALUES ('Projector and screen broken in 204', true, 'PRIVATE')$$,
  'an edit changes the complaint; moving it to a sensitive category makes it private');
SELECT results_eq(
  $$SELECT revision_no::int, title::text FROM complaint_revision
    WHERE complaint_id = pg_temp.cmp((SELECT ref FROM filed)) ORDER BY revision_no$$,
  $$VALUES (1, 'Projector broken in room 204'), (2, 'Projector and screen broken in 204')$$,
  'the edit is stored as revision 2 and revision 1 is kept');
SELECT is((SELECT details ->> 'revision_no' FROM action_log
           WHERE complaint_id = pg_temp.cmp((SELECT ref FROM filed)) AND action_type = 'EDITED'), '2', 'the edit is logged');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_a', 'CALL edit_complaint(%s, ''Short'', ''Neither the projector nor the screen in room 204 works.'', %s, NULL)')$$,
                        pg_temp.cmp((SELECT ref FROM filed)), pg_temp.cat('TUA', 'Electrical')),
  '22023', 'Title must be 10–100 characters', 'edits follow the same field rules');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_b', 'CALL edit_complaint(%s, ''A long enough title'', ''A long enough description of the problem in the room.'', %s, NULL)')$$,
                        pg_temp.cmp((SELECT ref FROM filed)), pg_temp.cat('TUB', 'Electrical')),
  'P0002', 'Complaint not found', 'another institution''s complaint is not found');
INSERT INTO app_user (institution_id, username, full_name, email)
VALUES (pg_temp.inst('TUA'), 'student_c', 'Student Gamma', 'student_c@tua.edu');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_c', 'CALL withdraw_complaint(%s)')$$, pg_temp.cmp((SELECT ref FROM filed))),
  'P0002', 'Complaint not found', 'another complainant''s complaint is not found');
-- Review starts: the content is fixed (BR-02).
UPDATE complaint SET status = 'UNDER_REVIEW', claimed_by_id = pg_temp.usr('reviewer_a'), claimed_at = now()
WHERE public_ref = 'TUA-2026-000001';
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_a', 'CALL edit_complaint(%s, ''A long enough title'', ''A long enough description of the problem in the room.'', %s, NULL)')$$,
                        pg_temp.cmp('TUA-2026-000001'), pg_temp.cat('TUA', 'Electrical')),
  '55000', 'This complaint can no longer be edited because its review has started', 'no edits once review starts');

-- withdraw_complaint (FR-SUB-10)
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_a', 'CALL withdraw_complaint(%s)')$$, pg_temp.cmp('TUA-2026-000001')),
  '55000', 'This complaint can no longer be withdrawn because its review has started', 'no withdrawal once review starts');
SELECT pg_temp.exec_as('student_a', format('CALL withdraw_complaint(%s)', pg_temp.cmp((SELECT ref FROM filed))));
SELECT is((SELECT status::text FROM complaint WHERE public_ref = (SELECT ref FROM filed)), 'WITHDRAWN',
  'a submitted complaint can be withdrawn; it is kept, not deleted');
SELECT results_eq(
  $$SELECT prev_status::text, new_status::text FROM action_log
    WHERE complaint_id = pg_temp.cmp((SELECT ref FROM filed)) AND action_type = 'WITHDRAWN'$$,
  $$VALUES ('SUBMITTED', 'WITHDRAWN')$$, 'the withdrawal is logged');
SELECT throws_ok(format($$SELECT pg_temp.exec_as('student_a', 'CALL withdraw_complaint(%s)')$$, pg_temp.cmp((SELECT ref FROM filed))),
  '55000', NULL, 'a withdrawn complaint cannot be withdrawn again');

-- Attachments (FR-SUB-02, SRS 8.1.4). A fresh complaint, filed by student_b.
TRUNCATE filed;
INSERT INTO filed VALUES ('TUB-' || to_char(now() AT TIME ZONE 'Asia/Dhaka', 'YYYY') || '-000001');
SELECT lives_ok($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)))$$, 'an image can be attached');
SELECT results_eq(
  $$SELECT uploader_id, scan_status::text FROM attachment WHERE complaint_id = pg_temp.cmp((SELECT ref FROM filed))$$,
  $$VALUES (pg_temp.usr('student_b'), 'NOT_SCANNED')$$, 'the attachment records its uploader and is not yet scanned');
SELECT lives_ok($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'VOICE', 'audio/webm', 5000, 179.5)$$,
  'a voice message under 3 minutes can be attached');
SELECT throws_ok($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'VOICE', 'audio/webm', 5000, 10)$$,
  '22023', 'Only one voice message per complaint', 'only one voice message per complaint');
SELECT throws_like($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'VIDEO', 'video/mp4', 5000, 121)$$,
  '%"ck_attachment_duration"%', 'a video over 2 minutes is refused');
SELECT throws_like($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'VIDEO', 'video/mp4', 5000, NULL)$$,
  '%"ck_attachment_duration"%', 'a video needs its length');
SELECT throws_like($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'IMAGE', 'image/jpeg', 1000, 3)$$,
  '%"ck_attachment_duration"%', 'an image has no length');
SELECT throws_like($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'IMAGE', 'image/gif')$$,
  '%"ck_attachment_mime_type"%', 'a file type outside the allowed list is refused');
SELECT throws_like($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'PDF', 'image/jpeg')$$,
  '%"ck_attachment_mime_type"%', 'the type must match the kind');
SELECT throws_like($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'IMAGE', 'image/jpeg', 10 * 1024 * 1024 + 1)$$,
  '%"ck_attachment_size"%', 'an image over 10 MB is refused');
SELECT lives_ok($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)), 'VIDEO', 'video/mp4', 50 * 1024 * 1024, 120)$$,
  'a 2-minute, 50 MB video is accepted');
SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed))) FROM generate_series(1, 2);
SELECT throws_ok($$SELECT pg_temp.attach('student_b', pg_temp.cmp((SELECT ref FROM filed)))$$,
  '22023', 'You can attach at most 5 files', 'a sixth file is refused');
SELECT throws_ok($$SELECT pg_temp.attach('worker_b', pg_temp.cmp((SELECT ref FROM filed)))$$,
  '42501', NULL, 'only the complainant attaches files when filing');
SELECT throws_ok($$SELECT pg_temp.attach('student_a', pg_temp.cmp('TUA-2026-000001'))$$,
  '55000', NULL, 'no new files once review has started');

SELECT * FROM finish();
ROLLBACK;
