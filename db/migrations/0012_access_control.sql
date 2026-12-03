-- 0012: who may see and change what (S1-03, NFR-SEC-05/08, FR-AUTH-10).
--
-- Two database roles with different privileges:
--   clearissue      owns the schema; runs migrations, seeds and tests.
--   clearissue_app  the API's login. No DELETE anywhere, no access to the
--                   auth tables, append-only on action_log, and every tenant
--                   table filtered by row-level security (RLS).
-- db/migrate.sh gives clearissue_app its LOGIN password from APP_DB_PASSWORD.
--
-- Per request, the API calls start_request() (0013), which checks the
-- session cookie and stores the signed-in user in transaction-local settings.
-- The helpers below read them; RLS policies and routines use the helpers.

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'clearissue_app') THEN
    CREATE ROLE clearissue_app NOLOGIN;
  END IF;
END
$$;

GRANT USAGE ON SCHEMA public TO clearissue_app;


-- ---------------------------------------------------------------------------
-- Request context
-- ---------------------------------------------------------------------------

-- The signed-in user, their institution and role, or NULL outside a request.
CREATE FUNCTION app_user_id() RETURNS bigint
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('app.user_id', true), '')::bigint
$$;

CREATE FUNCTION app_institution_id() RETURNS bigint
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('app.institution_id', true), '')::bigint
$$;

CREATE FUNCTION app_role() RETURNS user_role
LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('app.role', true), '')::user_role
$$;

-- require_role: raises 42501 unless the signed-in user has one of the roles.
-- Every routine that changes data starts with it (FR-AUTH-10); the API maps
-- 42501 to HTTP 403 and logs ACCESS_DENIED.
CREATE FUNCTION require_role(VARIADIC p_roles user_role[]) RETURNS void
LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF app_role() IS NULL OR NOT app_role() = ANY (p_roles) THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
END;
$$;

-- log_action: one action_log row for the signed-in user (FR-AUD-01,
-- FR-TEN-11). S3-03 adds hash chaining on top of these rows.
CREATE FUNCTION log_action(
  p_action       action_type,
  p_complaint_id bigint           DEFAULT NULL,
  p_details      jsonb            DEFAULT '{}',
  p_prev_status  complaint_status DEFAULT NULL,
  p_new_status   complaint_status DEFAULT NULL
) RETURNS void
LANGUAGE sql AS $$
  INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type,
                          prev_status, new_status, details)
  VALUES (app_institution_id(), p_complaint_id, app_user_id(), app_role(), p_action,
          p_prev_status, p_new_status, p_details)
$$;


-- ---------------------------------------------------------------------------
-- Table privileges for the API role (no DELETE: SRS 7.4, no physical deletes)
-- ---------------------------------------------------------------------------

GRANT SELECT ON schema_migrations, institution, institution_domain TO clearissue_app;
GRANT SELECT, INSERT, UPDATE ON department, category, sla_policy, app_user, complaint,
  complaint_revision, comment, upvote, review_decision, work_order, attachment TO clearissue_app;
-- Skill tags are a plain list edited by the Institution Admin; the change is
-- logged with old and new values, so removing a link row loses nothing.
GRANT SELECT, INSERT, DELETE ON worker_skill TO clearissue_app;
-- The log is append-only for the API.
GRANT SELECT, INSERT ON action_log TO clearissue_app;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA public TO clearissue_app;
-- user_session, email_otp and account_token: no privileges at all.


-- ---------------------------------------------------------------------------
-- Row-level security (NFR-SEC-08): a user sees only their own institution.
-- The table owner bypasses RLS, so migrations, seeds and tests are unaffected.
-- ---------------------------------------------------------------------------

-- Institutions and their domains are readable; the Platform Operator, who
-- has no institution, sees them all. Writes go through create_institution.
ALTER TABLE institution ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_institution_read ON institution FOR SELECT
  USING (institution_id = app_institution_id() OR app_role() = 'PLATFORM_OPERATOR');

ALTER TABLE institution_domain ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_institution_domain_read ON institution_domain FOR SELECT
  USING (institution_id = app_institution_id() OR app_role() = 'PLATFORM_OPERATOR');

-- Plain tenant tables: rows of the user's institution only.
ALTER TABLE department ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_department_tenant ON department
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE category ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_category_tenant ON category
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE sla_policy ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_sla_policy_tenant ON sla_policy
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE worker_skill ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_worker_skill_tenant ON worker_skill
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE comment ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_comment_tenant ON comment
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE upvote ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_upvote_tenant ON upvote
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE review_decision ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_review_decision_tenant ON review_decision
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

ALTER TABLE work_order ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_work_order_tenant ON work_order
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

-- Users: everyone sees their own row; staff see the users of their
-- institution; complainants see no one else (their email and name are
-- personal data, NFR-PRIV-01).
ALTER TABLE app_user ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_app_user_read ON app_user FOR SELECT
  USING (user_id = app_user_id()
         OR (institution_id = app_institution_id() AND app_role() <> 'COMPLAINANT'));
CREATE POLICY p_app_user_insert ON app_user FOR INSERT
  WITH CHECK (institution_id = app_institution_id());
CREATE POLICY p_app_user_update ON app_user FOR UPDATE
  USING (institution_id = app_institution_id()) WITH CHECK (institution_id = app_institution_id());

-- Complaints: complainants see only their own. Staff see their institution's
-- complaints; S3-05 narrows this to FR-PRV-01 (private complaints in scope).
ALTER TABLE complaint ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_complaint_tenant ON complaint
  USING (institution_id = app_institution_id()
         AND (app_role() <> 'COMPLAINANT' OR complainant_id = app_user_id()))
  WITH CHECK (institution_id = app_institution_id());

-- Revisions, attachments and log entries follow their complaint: the
-- subquery on complaint is itself filtered by the policy above.
ALTER TABLE complaint_revision ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_complaint_revision_tenant ON complaint_revision
  USING (institution_id = app_institution_id()
         AND EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = complaint_revision.complaint_id))
  WITH CHECK (institution_id = app_institution_id());

ALTER TABLE attachment ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_attachment_tenant ON attachment
  USING (institution_id = app_institution_id()
         AND EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = attachment.complaint_id))
  WITH CHECK (institution_id = app_institution_id());

-- Complainants read log entries only about their own complaints (the
-- timeline, S3-03); staff read their institution's log.
ALTER TABLE action_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_action_log_read ON action_log FOR SELECT
  USING (institution_id = app_institution_id()
         AND (app_role() <> 'COMPLAINANT'
              OR EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = action_log.complaint_id)));
CREATE POLICY p_action_log_insert ON action_log FOR INSERT
  WITH CHECK (institution_id = app_institution_id() AND actor_id = app_user_id());
