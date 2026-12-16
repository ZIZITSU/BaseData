-- The queries the screens and audits run most, with EXPLAIN ANALYZE
-- (S3-05, TH-03): `npm run explain`, after `npm run seed:bulk`. Run it
-- before and after an index migration and keep both outputs in
-- docs/performance.md. Runs as the owner, so plans show the indexes, not
-- row-level security.
\set ON_ERROR_STOP 1
\pset pager off

SELECT institution_id AS inst FROM institution WHERE short_code = 'IUT' \gset
SELECT complaint_id AS cid FROM complaint WHERE title LIKE 'Bulk complaint 25000:%' \gset
SELECT user_id AS student FROM app_user WHERE username = 'bulk_student_17' \gset
SELECT user_id AS worker FROM app_user WHERE username = 'bulk_worker_3' \gset
SELECT user_id AS manager FROM app_user WHERE username = 'facilities' \gset

\echo '== Q1 FR-AUD-07: the full history of one complaint'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM action_log WHERE complaint_id = :cid ORDER BY log_id;

\echo '== Q2 FR-AUD-07: every action of one user over 12 months'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM action_log WHERE actor_id = :student AND created_at > now() - interval '12 months' ORDER BY created_at DESC;

\echo '== Q3 FR-RPT-01: a complainant''s own complaints, newest first'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT complaint_id, public_ref, title, status, created_at FROM complaint
WHERE complainant_id = :student ORDER BY created_at DESC;

\echo '== Q4 FR-RPT-03: the review queue, oldest first'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT complaint_id, public_ref, title, created_at FROM complaint
WHERE institution_id = :inst AND status IN ('SUBMITTED', 'UNDER_REVIEW') ORDER BY created_at LIMIT 50;

\echo '== Q5 FR-PUB-07: the public feed, newest first'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT complaint_id, public_ref, title, upvote_count, created_at FROM complaint
WHERE institution_id = :inst AND visibility = 'PUBLIC' AND is_public_status(status)
ORDER BY created_at DESC LIMIT 20;

\echo '== Q6 FR-PUB-07: the public feed, most upvoted'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT complaint_id, public_ref, title, upvote_count, created_at FROM complaint
WHERE institution_id = :inst AND visibility = 'PUBLIC' AND is_public_status(status)
ORDER BY upvote_count DESC, created_at DESC LIMIT 20;

\echo '== Q7 FR-RPT-05: a worker''s open work orders by due time'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT work_order_id, complaint_id, due_at FROM work_order
WHERE worker_id = :worker AND status IN ('OPEN', 'IN_PROGRESS') ORDER BY due_at;

\echo '== Q8 FR-COM-01: one complaint''s thread'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT comment_id, thread, body, created_at FROM comment WHERE complaint_id = :cid ORDER BY created_at;

\echo '== Q9 FR-NOT-01: the bell (newest 30 of one user)'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT notification_id, message, read_at FROM notification WHERE user_id = :manager
ORDER BY notification_id DESC LIMIT 30;

\echo '== Q10 SRS 4.4: open complaints the escalation job scans'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT complaint_id FROM complaint
WHERE status IN ('SUBMITTED', 'UNDER_REVIEW', 'APPROVED', 'ASSIGNED', 'IN_PROGRESS', 'AWAITING_VERIFICATION');

\echo '== Q11 NFR-SEC-06: comments of one author in the last 10 minutes (trg_comment_rate_limit, every new comment)'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT count(*) FROM comment WHERE author_id = :student AND created_at > now() - interval '10 minutes';

\echo '== Q12 FR-RPT-08: report R1 summary (ROLLUP) for the Institution Admin, whole institution'
SELECT user_id AS admin FROM app_user WHERE username = 'admin' \gset
SELECT set_config('app.user_id', :'admin', false), set_config('app.institution_id', :'inst', false),
       set_config('app.role', 'INSTITUTION_ADMIN', false) \g /dev/null
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT * FROM report_status_summary(NULL, NULL);

\echo '== Q13 FR-PUB-07: the public feed, hot (upvotes weighed down by age; no index)'
EXPLAIN (ANALYZE, COSTS OFF, SUMMARY ON)
SELECT complaint_id, public_ref, title, upvote_count, created_at FROM complaint
WHERE institution_id = :inst AND visibility = 'PUBLIC' AND is_public_status(status)
ORDER BY (upvote_count + 1) / power(extract(epoch FROM now() - created_at)::float8 / 3600 + 2, 1.5) DESC,
         created_at DESC LIMIT 20;
