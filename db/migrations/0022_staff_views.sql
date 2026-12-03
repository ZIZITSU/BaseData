-- 0022: the views behind the staff screens (S2-01, S2-04; FR-REV-01,
-- FR-RPT-04/05). security_invoker: each view runs with the rights of the
-- user who reads it, so row-level security and can_access_complaint decide
-- which rows they get.


-- v_complaint_overview: one row per complaint the signed-in user may work
-- on, with the names the screens show. Management and Workers never see who
-- filed an anonymous complaint (BR-07); the Complaint Authority does.
-- claim_expires_at: when an UNDER_REVIEW claim goes back to the queue
-- (4 working hours, FR-REV-02).
CREATE VIEW v_complaint_overview WITH (security_invoker = true) AS
SELECT c.complaint_id,
       c.public_ref,
       c.title,
       c.description,
       c.location,
       c.status,
       c.visibility,
       c.is_anonymous,
       c.priority,
       c.is_no_capacity,
       c.escalation_level,
       c.category_id,
       CASE WHEN parent.name IS NULL THEN cat.name::text ELSE parent.name || ' › ' || cat.name END AS category_name,
       cat.is_sensitive,
       c.department_id,
       d.name AS department_name,
       CASE WHEN c.is_anonymous AND app_role() IN ('MANAGEMENT', 'WORKER') THEN NULL
            ELSE complainant.full_name END AS complainant_name,
       c.claimed_by_id,
       claimer.full_name AS claimed_by_name,
       CASE WHEN c.status = 'UNDER_REVIEW' THEN add_working_hours(c.institution_id, c.claimed_at, 4) END
         AS claim_expires_at,
       c.responsible_user_id,
       responsible.full_name AS responsible_name,
       responsible.role AS responsible_role,
       w.work_order_id,
       w.worker_id AS assignee_id,
       assignee.full_name AS assignee_name,
       c.review_due_at,
       c.resolution_due_at,
       c.upvote_count,
       (SELECT count(*) FROM comment m WHERE m.complaint_id = c.complaint_id AND m.thread = 'PRIVATE')
         AS message_count,
       c.created_at,
       c.updated_at
FROM complaint c
JOIN category cat ON cat.category_id = c.category_id
LEFT JOIN category parent ON parent.category_id = cat.parent_id
LEFT JOIN department d ON d.department_id = c.department_id
LEFT JOIN work_order w ON w.complaint_id = c.complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS')
LEFT JOIN LATERAL user_label(c.complainant_id) complainant ON true
LEFT JOIN LATERAL user_label(c.claimed_by_id) claimer ON true
LEFT JOIN LATERAL user_label(c.responsible_user_id) responsible ON true
LEFT JOIN LATERAL user_label(w.worker_id) assignee ON true
WHERE can_access_complaint(c.complaint_id);


-- v_my_work_orders: the signed-in worker's open work (FR-RPT-05).
CREATE VIEW v_my_work_orders WITH (security_invoker = true) AS
SELECT w.work_order_id,
       w.status,
       w.task_description,
       w.priority,
       w.due_at,
       w.assigned_at,
       c.complaint_id,
       c.public_ref,
       c.title,
       c.location,
       c.preferred_slots,
       c.status AS complaint_status
FROM work_order w
JOIN complaint c ON c.complaint_id = w.complaint_id
WHERE w.worker_id = app_user_id() AND w.status IN ('OPEN', 'IN_PROGRESS');

GRANT SELECT ON v_complaint_overview, v_my_work_orders TO clearissue_app;
