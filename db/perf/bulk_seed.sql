-- Bulk data for performance work (S3-05, TH-03): `npm run seed:bulk`.
-- Development only. Adds to IUT, on top of db/seeds:
--   200 complainants, 20 workers, 50,000 complaints over the last 18 months,
--   about 50,000 comments, work orders for the assigned ones, and about
--   200,000 action_log entries, then rebuilds IUT's hash chain.
-- The triggers are switched off while loading (session_replication_role =
-- replica) to load in seconds instead of minutes, which is why the log's
-- hashes are recomputed at the end. Run it once on a fresh database
-- (`npm run reset-db` first); it refuses to run twice.
\set ON_ERROR_STOP 1
BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM app_user WHERE username = 'bulk_student_1') THEN
    RAISE EXCEPTION 'The bulk data is already loaded (npm run reset-db to start again)';
  END IF;
END;
$$;

SET LOCAL session_replication_role = replica;
SELECT setseed(0.4508);

CREATE TEMP TABLE b_inst AS
  SELECT institution_id AS inst, (SELECT domain FROM institution_domain d WHERE d.institution_id = i.institution_id LIMIT 1) AS domain
  FROM institution i WHERE short_code = 'IUT';

INSERT INTO app_user (institution_id, username, full_name, email, role, status, member_type)
SELECT inst, 'bulk_student_' || n, 'Bulk Student ' || translate(n::text, '0123456789', 'ABCDEFGHIJ'), 'bulk_student_' || n || '@' || domain,
       'COMPLAINANT', 'PENDING_VERIFICATION', 'STUDENT'
FROM b_inst, generate_series(1, 200) n;

INSERT INTO app_user (institution_id, department_id, username, full_name, email, role, status)
SELECT b.inst, d.department_id, 'bulk_worker_' || n, 'Bulk Worker ' || translate(n::text, '0123456789', 'ABCDEFGHIJ'), 'bulk_worker_' || n || '@' || b.domain,
       'WORKER', 'PENDING_VERIFICATION'
FROM b_inst b
CROSS JOIN generate_series(1, 20) n
JOIN LATERAL (SELECT department_id FROM department WHERE institution_id = b.inst
              ORDER BY department_id OFFSET (n % (SELECT count(*) FROM department WHERE institution_id = b.inst)) LIMIT 1) d ON true;

CREATE TEMP TABLE b_students AS
  SELECT row_number() OVER (ORDER BY user_id) AS k, user_id FROM app_user WHERE username LIKE 'bulk_student_%';
CREATE TEMP TABLE b_categories AS
  SELECT row_number() OVER (ORDER BY category_id) AS k, category_id, coalesce(default_department_id,
           (SELECT min(department_id) FROM department WHERE institution_id = c.institution_id)) AS department_id, is_sensitive
  FROM category c WHERE institution_id = (SELECT inst FROM b_inst) AND is_active;
CREATE TEMP TABLE b_staff AS
  SELECT (SELECT user_id FROM app_user WHERE username = 'authority') AS reviewer,
         (SELECT user_id FROM app_user WHERE username = 'facilities') AS manager;

-- 50,000 complaints. Status mix: most finished, a working set open.
CREATE TEMP TABLE b_complaint AS
SELECT n,
       now() - (random() * interval '540 days') AS created_at,
       (SELECT user_id FROM b_students WHERE k = 1 + (n % 200)) AS complainant_id,
       c.category_id, c.department_id, c.is_sensitive,
       (ARRAY['SUBMITTED','UNDER_REVIEW','APPROVED','ASSIGNED','IN_PROGRESS','AWAITING_VERIFICATION',
              'RESOLVED','CLOSED','CLOSED','CLOSED','CLOSED','DISCARDED','WITHDRAWN'])[1 + floor(random() * 13)::int]::complaint_status AS status,
       (ARRAY['LOW','MEDIUM','MEDIUM','HIGH','URGENT'])[1 + floor(random() * 5)::int]::complaint_priority AS priority,
       random() < 0.6 AS is_public,
       random() < 0.1 AS is_anonymous
FROM generate_series(1, 50000) n
JOIN b_categories c ON c.k = 1 + (n % (SELECT count(*) FROM b_categories));

INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, department_id, title, description,
                       location, status, priority, visibility, is_anonymous, responsible_user_id, receipt_hash,
                       review_due_at, resolution_due_at, sla_started_at, resolved_at, closed_at, resolution_summary,
                       upvote_count, claimed_by_id, claimed_at, created_at, updated_at)
SELECT (SELECT inst FROM b_inst),
       'IUT-' || to_char(b.created_at, 'YYYY') || '-' || lpad((900000 - b.n)::text, 6, '0'),
       b.complainant_id, b.category_id,
       CASE WHEN b.status NOT IN ('SUBMITTED', 'UNDER_REVIEW', 'WITHDRAWN', 'DISCARDED') OR b.n % 3 = 0
            THEN b.department_id END,
       'Bulk complaint ' || b.n || ': ' || (ARRAY['broken fan','water leak','no wifi','loose socket','dirty washroom',
                                                  'projector fault','noisy room','door lock'])[1 + b.n % 8],
       'Generated for performance tests. Complaint number ' || b.n || ' about something that needs fixing on campus.',
       'Building ' || (1 + b.n % 9) || ', room ' || (100 + b.n % 300),
       b.status, b.priority,
       CASE WHEN b.is_public AND NOT b.is_sensitive THEN 'PUBLIC' ELSE 'PRIVATE' END::complaint_visibility,
       b.is_anonymous,
       CASE WHEN b.status NOT IN ('SUBMITTED', 'UNDER_REVIEW', 'WITHDRAWN', 'DISCARDED') THEN (SELECT manager FROM b_staff) END,
       encode(digest('bulk' || b.n, 'sha256'), 'hex'),
       b.created_at + interval '16 hours',
       CASE WHEN b.status NOT IN ('SUBMITTED', 'UNDER_REVIEW', 'WITHDRAWN', 'DISCARDED') THEN b.created_at + interval '5 days' END,
       b.created_at,
       CASE WHEN b.status IN ('RESOLVED', 'CLOSED') THEN b.created_at + interval '3 days' END,
       CASE WHEN b.status = 'CLOSED' THEN b.created_at + interval '10 days' END,
       CASE WHEN b.status IN ('RESOLVED', 'CLOSED') THEN 'Fixed by the department.' END,
       CASE WHEN b.is_public THEN floor(random() * random() * 40)::int ELSE 0 END,
       CASE WHEN b.status = 'UNDER_REVIEW' THEN (SELECT reviewer FROM b_staff) END,
       CASE WHEN b.status = 'UNDER_REVIEW' THEN now() END,
       b.created_at, b.created_at
FROM b_complaint b;

CREATE TEMP TABLE b_ids AS
  SELECT complaint_id, institution_id, complainant_id, department_id, status, created_at, priority
  FROM complaint WHERE title LIKE 'Bulk complaint %';

-- Work orders for complaints past assignment.
INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description, priority,
                        status, due_at, assigned_at, completed_at, updated_at)
SELECT c.institution_id, c.complaint_id,
       (SELECT user_id FROM app_user WHERE username = 'bulk_worker_' || (1 + c.complaint_id % 20)),
       (SELECT manager FROM b_staff), 'Fix the reported problem', c.priority,
       CASE WHEN c.status = 'ASSIGNED' THEN 'OPEN' WHEN c.status = 'IN_PROGRESS' THEN 'IN_PROGRESS' ELSE 'DONE' END::work_order_status,
       c.created_at + interval '5 days', c.created_at + interval '1 day',
       CASE WHEN c.status IN ('AWAITING_VERIFICATION', 'RESOLVED', 'CLOSED') THEN c.created_at + interval '3 days' END,
       c.created_at + interval '1 day'
FROM b_ids c
WHERE c.status IN ('ASSIGNED', 'IN_PROGRESS', 'AWAITING_VERIFICATION', 'RESOLVED', 'CLOSED');

-- About one comment per complaint (private thread and public comments).
INSERT INTO comment (institution_id, complaint_id, author_id, thread, body, created_at)
SELECT c.institution_id, c.complaint_id,
       CASE WHEN g % 2 = 0 THEN c.complainant_id ELSE (SELECT manager FROM b_staff) END,
       CASE WHEN g % 3 = 0 THEN 'PUBLIC' ELSE 'PRIVATE' END::comment_thread,
       'Comment ' || g || ' on this complaint.', c.created_at + g * interval '6 hours'
FROM b_ids c
CROSS JOIN LATERAL generate_series(1, floor(random() * 3)::int) g;

-- The log: submission, then one entry per step to the current status.
INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type, prev_status, new_status,
                        details, created_at, prev_hash, entry_hash)
SELECT c.institution_id, c.complaint_id,
       CASE s.action WHEN 'SUBMITTED' THEN c.complainant_id WHEN 'CLAIMED' THEN (SELECT reviewer FROM b_staff)
                     WHEN 'APPROVED' THEN (SELECT reviewer FROM b_staff) ELSE (SELECT manager FROM b_staff) END,
       CASE s.action WHEN 'SUBMITTED' THEN 'COMPLAINANT' WHEN 'CLAIMED' THEN 'AUTHORITY'
                     WHEN 'APPROVED' THEN 'AUTHORITY' ELSE 'MANAGEMENT' END::user_role,
       s.action::action_type, s.prev::complaint_status, s.next::complaint_status, '{}',
       c.created_at + s.step * interval '1 day', repeat('0', 64), repeat('0', 64)
FROM b_ids c
CROSS JOIN LATERAL (VALUES
    (0, 'SUBMITTED', NULL, 'SUBMITTED', 0),
    (1, 'CLAIMED', 'SUBMITTED', 'UNDER_REVIEW', 1),
    (2, 'APPROVED', 'UNDER_REVIEW', 'APPROVED', 2),
    (3, 'ASSIGNED', 'APPROVED', 'ASSIGNED', 3),
    (4, 'STATUS_CHANGED', 'ASSIGNED', 'IN_PROGRESS', 4),
    (5, 'STATUS_CHANGED', 'IN_PROGRESS', 'AWAITING_VERIFICATION', 5),
    (6, 'RESOLVED', 'AWAITING_VERIFICATION', 'RESOLVED', 6),
    (7, 'CLOSED', 'RESOLVED', 'CLOSED', 7)
  ) AS s(step, action, prev, next, rank)
WHERE s.rank <= array_position(ARRAY['SUBMITTED','UNDER_REVIEW','APPROVED','ASSIGNED','IN_PROGRESS',
                                     'AWAITING_VERIFICATION','RESOLVED','CLOSED']::complaint_status[], c.status) - 1
   OR (s.rank = 0);

-- Open bulk complaints are long overdue; mark them as escalated already so
-- the scheduler does not send thousands of escalation emails at once.
UPDATE complaint SET escalation_level = 2, sla_warned_at = created_at, escalated_at = created_at
WHERE title LIKE 'Bulk complaint %' AND status NOT IN ('RESOLVED', 'CLOSED', 'DISCARDED', 'WITHDRAWN');

-- Rebuild IUT's hash chain over everything, in log_id order (as 0026 did).
DO $$
DECLARE
  v_entry action_log;
  v_prev  text := log_genesis_hash();
BEGIN
  FOR v_entry IN SELECT * FROM action_log WHERE institution_id = (SELECT inst FROM b_inst) ORDER BY log_id LOOP
    UPDATE action_log SET prev_hash = v_prev, entry_hash = log_entry_hash(v_prev, v_entry) WHERE log_id = v_entry.log_id;
    v_prev := log_entry_hash(v_prev, v_entry);
  END LOOP;
END;
$$;

SET LOCAL session_replication_role = DEFAULT;
COMMIT;

ANALYZE;
SELECT (SELECT count(*) FROM complaint) AS complaints, (SELECT count(*) FROM comment) AS comments,
       (SELECT count(*) FROM work_order) AS work_orders, (SELECT count(*) FROM action_log) AS log_entries,
       verify_log_chain((SELECT institution_id FROM institution WHERE short_code = 'IUT')) AS first_broken_entry;
