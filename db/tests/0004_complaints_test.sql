-- complaint and complaint_revision: defaults, field rules with their exact
-- boundaries, state consistency and tenant-safe references.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;
\ir fixtures.psql

SELECT plan(44);

-- Inserts a TUA complaint by student_a; tests override one value at a time.
CREATE FUNCTION pg_temp.add_complaint(
  p_ref text,
  p_title text DEFAULT 'A valid complaint title',
  p_description text DEFAULT 'A description that is comfortably longer than thirty characters.',
  p_category bigint DEFAULT NULL,
  p_complainant bigint DEFAULT NULL,
  p_hash text DEFAULT repeat('a', 64),
  p_slots jsonb DEFAULT '[]'
) RETURNS void LANGUAGE sql AS $$
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, title,
                         description, receipt_hash, preferred_slots)
  VALUES (pg_temp.inst('TUA'), p_ref, coalesce(p_complainant, pg_temp.usr('student_a')),
          coalesce(p_category, pg_temp.cat('TUA', 'Electrical')), p_title, p_description,
          p_hash, p_slots)
$$;

-- Defaults of a new complaint.
SELECT results_eq(
  $$SELECT status::text, visibility::text, priority::text, escalation_level::int, upvote_count,
           reopen_count::int, is_no_capacity, is_awaiting_complainant, is_highlighted, preferred_slots
    FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  $$VALUES ('SUBMITTED', 'PRIVATE', 'MEDIUM', 0, 0, 0, false, false, false, '[]'::jsonb)$$,
  'a new complaint is SUBMITTED, PRIVATE, MEDIUM, unescalated, no flags');

-- Title 10-100 characters, ignoring surrounding spaces.
SELECT lives_ok($$SELECT pg_temp.add_complaint('TUA-2026-000010', repeat('t', 10))$$, 'a 10-character title is accepted');
SELECT lives_ok($$SELECT pg_temp.add_complaint('TUA-2026-000011', repeat('t', 100))$$, 'a 100-character title is accepted');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000012', repeat('t', 9))$$,
  '%"ck_complaint_title"%', 'a 9-character title is rejected');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000013', '   short   ')$$,
  '%"ck_complaint_title"%', 'surrounding spaces do not count towards the title length');
SELECT throws_ok($$SELECT pg_temp.add_complaint('TUA-2026-000014', repeat('t', 101))$$,
  '22001', NULL, 'a 101-character title is rejected');

-- Description 30-5,000 characters.
SELECT lives_ok($$SELECT pg_temp.add_complaint('TUA-2026-000020', p_description => repeat('d', 30))$$, 'a 30-character description is accepted');
SELECT lives_ok($$SELECT pg_temp.add_complaint('TUA-2026-000021', p_description => repeat('d', 5000))$$, 'a 5,000-character description is accepted');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000022', p_description => repeat('d', 29))$$,
  '%"ck_complaint_description"%', 'a 29-character description is rejected');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000023', p_description => repeat('d', 5001))$$,
  '%"ck_complaint_description"%', 'a 5,001-character description is rejected');

-- Public reference and receipt hash.
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-1')$$,
  '%"ck_complaint_public_ref"%', 'public ref needs CODE-YYYY-NNNNNN');
SELECT throws_like($$SELECT pg_temp.add_complaint('tua-2026-000030')$$,
  '%"ck_complaint_public_ref"%', 'public ref code is upper case');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000001')$$,
  '%"uq_complaint_public_ref"%', 'public refs are unique');
SELECT lives_ok($$SELECT pg_temp.add_complaint('ABCDEFGHIJ-2026-000001')$$,
  'a public ref with a 10-character code fits');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000031', p_hash => repeat('G', 64))$$,
  '%"ck_complaint_receipt_hash"%', 'receipt hash must be lower-case hex');

-- Preferred slots: an array of at most 3.
SELECT lives_ok($$SELECT pg_temp.add_complaint('TUA-2026-000040', p_slots => '[{}, {}, {}]')$$, '3 preferred slots are accepted');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000041', p_slots => '[{}, {}, {}, {}]')$$,
  '%"ck_complaint_preferred_slots"%', '4 preferred slots are rejected');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000042', p_slots => '{}')$$,
  '%"ck_complaint_preferred_slots"%', 'preferred slots must be an array');

-- Counters and escalation.
SELECT lives_ok($$UPDATE complaint SET escalation_level = 2 WHERE public_ref = 'TUA-2026-000001'$$, 'escalation level 2 is accepted');
SELECT throws_like($$UPDATE complaint SET escalation_level = 3 WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_escalation_level"%', 'escalation level stops at 2');
SELECT throws_like($$UPDATE complaint SET reopen_count = -1 WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_reopen_count"%', 'reopen count cannot be negative');
SELECT throws_like($$UPDATE complaint SET upvote_count = -1 WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_upvote_count"%', 'upvote count cannot be negative');

-- State consistency.
SELECT throws_like($$UPDATE complaint SET status = 'UNDER_REVIEW', claimed_by_id = pg_temp.usr('reviewer_a')
                     WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_claimed"%', 'a claim needs claimed_at as well as the reviewer');
SELECT lives_ok($$UPDATE complaint SET status = 'UNDER_REVIEW', claimed_by_id = pg_temp.usr('reviewer_a'), claimed_at = now()
                  WHERE public_ref = 'TUA-2026-000001'$$,
  'a claimed complaint can be UNDER_REVIEW');
SELECT throws_like($$UPDATE complaint SET status = 'APPROVED', responsible_user_id = pg_temp.usr('manager_a')
                     WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_routed"%', 'APPROVED needs a handling department');
SELECT throws_like($$UPDATE complaint SET status = 'APPROVED', department_id = pg_temp.dept('TUA', 'Facilities')
                     WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_responsible"%', 'APPROVED needs a responsible user (BR-08)');
SELECT lives_ok($$UPDATE complaint SET status = 'APPROVED', department_id = pg_temp.dept('TUA', 'Facilities'),
                                       responsible_user_id = pg_temp.usr('manager_a')
                  WHERE public_ref = 'TUA-2026-000001'$$,
  'APPROVED with a department is accepted');
SELECT throws_like($$UPDATE complaint SET status = 'RESOLVED' WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_resolved_at"%', 'RESOLVED needs resolved_at');
SELECT lives_ok($$UPDATE complaint SET status = 'RESOLVED', resolved_at = now() WHERE public_ref = 'TUA-2026-000001'$$,
  'RESOLVED with resolved_at is accepted');
SELECT throws_like($$UPDATE complaint SET status = 'CLOSED' WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_closed_at"%', 'CLOSED needs closed_at');
SELECT throws_like($$UPDATE complaint SET closed_at = now() WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_closed_at"%', 'only a CLOSED complaint has closed_at');
SELECT lives_ok($$UPDATE complaint SET status = 'CLOSED', closed_at = now()
                  WHERE public_ref = 'TUA-2026-000001'$$,
  'CLOSED with both timestamps is accepted');

-- Tenant-safe references.
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000050', p_category => pg_temp.cat('TUB', 'Electrical'))$$,
  '%"fk_complaint_category"%', 'a complaint cannot use another institution''s category');
SELECT throws_like($$SELECT pg_temp.add_complaint('TUA-2026-000051', p_complainant => pg_temp.usr('student_b'))$$,
  '%"fk_complaint_complainant"%', 'the complainant must belong to the complaint''s institution');
-- (The fixture complaint is CLOSED, so read-only, by now: use a new one.)
SELECT pg_temp.add_complaint('TUA-2026-000052');
SELECT throws_like($$UPDATE complaint SET department_id = pg_temp.dept('TUB', 'Facilities') WHERE public_ref = 'TUA-2026-000052'$$,
  '%"fk_complaint_department"%', 'the department must belong to the complaint''s institution');
SELECT throws_like($$UPDATE complaint SET claimed_by_id = pg_temp.usr('student_b') WHERE public_ref = 'TUA-2026-000052'$$,
  '%"fk_complaint_claimed_by"%', 'the claiming reviewer must belong to the complaint''s institution');
SELECT throws_like($$UPDATE complaint SET responsible_user_id = pg_temp.usr('worker_b') WHERE public_ref = 'TUA-2026-000052'$$,
  '%"fk_complaint_responsible_user"%', 'the responsible user must belong to the complaint''s institution');

-- complaint_revision
SELECT lives_ok($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                  SELECT institution_id, complaint_id, 1, title, description, category_id
                  FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  'revision 1 copies the original submission');
SELECT throws_like($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                     SELECT institution_id, complaint_id, 1, title, description, category_id
                     FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  '%"complaint_revision_pkey"%', 'a revision number is used once per complaint');
SELECT throws_like($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                     SELECT institution_id, complaint_id, 0, title, description, category_id
                     FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_revision_no"%', 'revisions start at 1');
SELECT throws_like($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                     SELECT institution_id, complaint_id, 2, 'short', description, category_id
                     FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_revision_title"%', 'revision titles follow the complaint title rule');
SELECT throws_like($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                     SELECT institution_id, complaint_id, 2, title, 'too short', category_id
                     FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  '%"ck_complaint_revision_description"%', 'revision descriptions follow the complaint description rule');
SELECT throws_like($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                     SELECT institution_id, complaint_id, 2, title, description, pg_temp.cat('TUB', 'Electrical')
                     FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  '%"fk_complaint_revision_category"%', 'a revision cannot use another institution''s category');
SELECT throws_like($$INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description, category_id)
                     SELECT pg_temp.inst('TUB'), complaint_id, 2, title, description, pg_temp.cat('TUB', 'Electrical')
                     FROM complaint WHERE public_ref = 'TUA-2026-000001'$$,
  '%"fk_complaint_revision_complaint"%', 'a revision cannot be filed under another institution');

SELECT * FROM finish();
ROLLBACK;
