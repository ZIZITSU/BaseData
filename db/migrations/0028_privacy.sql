-- Privacy in the rows themselves (S3-05; FR-PRV-01, FR-PRV-02, FR-PUB-01,
-- FR-PUB-08, BR-07, BR-10).
--
-- Until now row-level security kept complaints inside the institution and
-- the routines and views checked the finer scope (can_access_complaint).
-- From here the rows themselves follow the scope, so even a query that
-- forgets the check cannot see a complaint out of scope:
--
--   a complaint row is visible to
--     its complainant;
--     the Complaint Authority (sensitive categories: sensitive-case
--       reviewers only);
--     Management of the department it is routed to;
--     a worker with a live or finished work order on it;
--     and, as part of the public feed, every member of the institution when
--       it is PUBLIC, APPROVED or later (never unverified), and not in a
--       sensitive category.
--
-- The rows that hang off a complaint follow can_access_complaint (the
-- working scope), not the feed: a member who sees a complaint in the feed
-- sees its public comments and its own photos, but not its private thread,
-- internal notes, revisions, review decision, work orders or log.


-- Helpers for the policy. SECURITY DEFINER so that reading app_user,
-- category and work_order from inside the complaint policy does not apply
-- those tables' own policies (work_order's policy reads complaint, which
-- would recurse).
CREATE FUNCTION app_department_id() RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT department_id FROM app_user WHERE user_id = app_user_id()
$$;

CREATE FUNCTION app_is_sensitive_reviewer() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce((SELECT is_sensitive_reviewer FROM app_user WHERE user_id = app_user_id()), false)
$$;


-- The institution's sensitive categories, and the
-- complaints the signed-in worker has an order on: the policy compares
-- with these sets, which the planner computes once per query.
CREATE FUNCTION sensitive_category_ids() RETURNS SETOF bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT category_id FROM category WHERE institution_id = app_institution_id() AND is_sensitive
$$;

CREATE FUNCTION my_work_order_complaint_ids() RETURNS SETOF bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT complaint_id FROM work_order WHERE worker_id = app_user_id() AND status <> 'CANCELLED'
$$;


-- is_public_status: the statuses the public feed shows (FR-PUB-01).
CREATE FUNCTION is_public_status(p_status complaint_status) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT p_status IN ('APPROVED', 'ASSIGNED', 'IN_PROGRESS', 'AWAITING_VERIFICATION', 'RESOLVED', 'CLOSED')
$$;

REVOKE EXECUTE ON FUNCTION app_department_id(), app_is_sensitive_reviewer(), sensitive_category_ids(),
  my_work_order_complaint_ids() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION app_department_id(), app_is_sensitive_reviewer(), sensitive_category_ids(),
  my_work_order_complaint_ids(), is_public_status(complaint_status) TO clearissue_app;


-- The working scope of the signed-in user (FR-COM-01, FR-REV-07, BR-10):
--   Complainant: their own complaints.
--   Complaint Authority: every complaint of the institution, except that
--     sensitive categories are only for sensitive-case reviewers.
--   Management: complaints routed to their department.
--   Worker: complaints with a work order of theirs (not a cancelled one).
--   Institution Admin, Platform Operator: none.
-- It is written twice, as the row policy needs it inline: in the policy
-- (scope OR public feed) and in v_complaint_in_scope (scope only), which the
-- staff views and can_access_complaint read. db/tests/0018 checks both.
-- Each per-user value is wrapped in (SELECT ...) so PostgreSQL computes it
-- once per query, not once per row (docs/performance.md).
DROP POLICY p_complaint_tenant ON complaint;
CREATE POLICY p_complaint_scope ON complaint FOR SELECT
  USING (institution_id = (SELECT app_institution_id())
         AND (CASE (SELECT app_role())
                WHEN 'COMPLAINANT' THEN complainant_id = (SELECT app_user_id())
                WHEN 'AUTHORITY'   THEN (SELECT app_is_sensitive_reviewer())
                                        OR category_id NOT IN (SELECT sensitive_category_ids())
                WHEN 'MANAGEMENT'  THEN department_id = (SELECT app_department_id())
                WHEN 'WORKER'      THEN complaint_id IN (SELECT my_work_order_complaint_ids())
                ELSE false
              END
              -- The public feed (FR-PUB-01/08).
              OR (visibility = 'PUBLIC' AND is_public_status(status)
                  AND category_id NOT IN (SELECT sensitive_category_ids()))));
-- Seeing a complaint in the feed is not working on it: changes need the
-- working scope (can_access_complaint is a function, so this policy does
-- not read complaint's own policies recursively).
CREATE POLICY p_complaint_insert ON complaint FOR INSERT
  WITH CHECK (institution_id = app_institution_id());
CREATE POLICY p_complaint_update ON complaint FOR UPDATE
  USING (institution_id = app_institution_id() AND can_access_complaint(complaint_id))
  WITH CHECK (institution_id = app_institution_id());

CREATE VIEW v_complaint_in_scope WITH (security_invoker = true) AS
SELECT c.*
FROM complaint c
WHERE CASE (SELECT app_role())
        WHEN 'COMPLAINANT' THEN c.complainant_id = (SELECT app_user_id())
        WHEN 'AUTHORITY'   THEN (SELECT app_is_sensitive_reviewer())
                                OR c.category_id NOT IN (SELECT sensitive_category_ids())
        WHEN 'MANAGEMENT'  THEN c.department_id = (SELECT app_department_id())
        WHEN 'WORKER'      THEN c.complaint_id IN (SELECT my_work_order_complaint_ids())
        ELSE false
      END;
GRANT SELECT ON v_complaint_in_scope TO clearissue_app;

-- can_access_complaint keeps its meaning and callers; it now reads the view.
CREATE OR REPLACE FUNCTION can_access_complaint(p_complaint_id bigint) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM v_complaint_in_scope WHERE complaint_id = p_complaint_id)
$$;

-- The staff list keeps to the working scope (the feed has its own query).
CREATE OR REPLACE VIEW v_complaint_overview WITH (security_invoker = true) AS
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
       c.updated_at,
       sla_used_pct(c.complaint_id) AS sla_used_pct
FROM v_complaint_in_scope c
JOIN category cat ON cat.category_id = c.category_id
LEFT JOIN category parent ON parent.category_id = cat.parent_id
LEFT JOIN department d ON d.department_id = c.department_id
LEFT JOIN work_order w ON w.complaint_id = c.complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS')
LEFT JOIN LATERAL user_label(c.complainant_id) complainant ON true
LEFT JOIN LATERAL user_label(c.claimed_by_id) claimer ON true
LEFT JOIN LATERAL user_label(c.responsible_user_id) responsible ON true
LEFT JOIN LATERAL user_label(w.worker_id) assignee ON true;


-- Rows that hang off a complaint: the working scope only.
DROP POLICY p_complaint_revision_tenant ON complaint_revision;
CREATE POLICY p_complaint_revision_scope ON complaint_revision
  USING (institution_id = app_institution_id() AND can_access_complaint(complaint_id))
  WITH CHECK (institution_id = app_institution_id());

DROP POLICY p_review_decision_tenant ON review_decision;
CREATE POLICY p_review_decision_scope ON review_decision
  USING (institution_id = app_institution_id() AND can_access_complaint(complaint_id))
  WITH CHECK (institution_id = app_institution_id());

DROP POLICY p_work_order_tenant ON work_order;
CREATE POLICY p_work_order_scope ON work_order
  USING (institution_id = app_institution_id() AND can_access_complaint(complaint_id))
  WITH CHECK (institution_id = app_institution_id());

-- Comments: public comments of a visible complaint for every member; the
-- private thread and amendments for whoever works on the complaint;
-- internal notes for staff only.
DROP POLICY p_comment_tenant ON comment;
CREATE POLICY p_comment_scope ON comment
  USING (institution_id = app_institution_id()
         AND CASE thread
               WHEN 'PUBLIC' THEN EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = comment.complaint_id)
               WHEN 'INTERNAL' THEN app_role() <> 'COMPLAINANT' AND can_access_complaint(complaint_id)
               ELSE can_access_complaint(complaint_id)  -- PRIVATE, AMENDMENT
             END)
  WITH CHECK (institution_id = app_institution_id());

-- Attachments: the complaint's own files with the complaint (the feed shows
-- its first photo, FR-PUB-02); a message's files with the message.
DROP POLICY p_attachment_tenant ON attachment;
CREATE POLICY p_attachment_scope ON attachment
  USING (institution_id = app_institution_id()
         AND CASE WHEN comment_id IS NULL
                  THEN EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = attachment.complaint_id)
                  ELSE EXISTS (SELECT 1 FROM comment m WHERE m.comment_id = attachment.comment_id) END)
  WITH CHECK (institution_id = app_institution_id());

-- The log: entries about a complaint in the working scope; entries about
-- no complaint (sign-in, configuration) to their actor and the
-- Institution Admin.
DROP POLICY p_action_log_read ON action_log;
CREATE POLICY p_action_log_read ON action_log FOR SELECT
  USING (institution_id = app_institution_id()
         AND CASE WHEN complaint_id IS NOT NULL THEN can_access_complaint(complaint_id)
                  ELSE actor_id = app_user_id() OR app_role() = 'INSTITUTION_ADMIN' END);
