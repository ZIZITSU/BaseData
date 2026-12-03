-- 0014: institution administration (S1-01; FR-TEN-01/04/05/07/08/11,
-- FR-AUTH-07). Every change is written to the action log with the old and
-- new values (FR-TEN-11).
--
-- These routines run with the caller's rights (SECURITY INVOKER), so
-- row-level security keeps an Institution Admin inside their institution;
-- each starts with require_role(). create_institution is the exception: the
-- Platform Operator creates rows in an institution they do not belong to.

-- An invited user who never set a password can still be deactivated, so the
-- password is required only for ACTIVE accounts (replaces the 0005 rule).
ALTER TABLE app_user DROP CONSTRAINT ck_app_user_password_when_active;
ALTER TABLE app_user ADD CONSTRAINT ck_app_user_password_when_active
  CHECK (status <> 'ACTIVE' OR password_hash IS NOT NULL);


-- log_config_change: one CONFIG_CHANGED entry (FR-TEN-11). p_old is NULL
-- for something new.
CREATE FUNCTION log_config_change(p_entity text, p_entity_id bigint, p_old jsonb, p_new jsonb)
RETURNS void
LANGUAGE sql AS $$
  SELECT log_action('CONFIG_CHANGED', NULL,
                    jsonb_build_object('entity', p_entity, 'id', p_entity_id,
                                       'old', p_old, 'new', p_new))
$$;


-- ---------------------------------------------------------------------------
-- Institutions (Platform Operator)
-- ---------------------------------------------------------------------------

-- create_institution: a new tenant with its email domains and its first
-- Institution Admin, who is invited by email (FR-TEN-01). The operator then
-- calls issue_invitation for the returned admin.
CREATE FUNCTION create_institution(
  p_name             text,
  p_short_code       text,
  p_domains          text[],
  p_admin_username   text,
  p_admin_full_name  text,
  p_admin_email      text
) RETURNS TABLE (institution_id bigint, admin_user_id bigint)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
#variable_conflict use_column
DECLARE
  v_institution_id bigint;
  v_admin_id       bigint;
  v_domains        text[];
BEGIN
  PERFORM require_role('PLATFORM_OPERATOR');

  SELECT array_agg(DISTINCT lower(btrim(d))) INTO v_domains
  FROM unnest(p_domains) AS d
  WHERE btrim(d) <> '';
  IF v_domains IS NULL THEN
    RAISE EXCEPTION 'Add at least one email domain' USING ERRCODE = '22023', COLUMN = 'domains';
  END IF;

  INSERT INTO institution (name, short_code)
  VALUES (btrim(p_name), upper(btrim(p_short_code)))
  RETURNING institution.institution_id INTO v_institution_id;

  INSERT INTO institution_domain (institution_id, domain)
  SELECT v_institution_id, d FROM unnest(v_domains) AS d;

  INSERT INTO app_user (institution_id, username, full_name, email, role, status)
  VALUES (v_institution_id, lower(btrim(p_admin_username)),
          regexp_replace(btrim(p_admin_full_name), '\s+', ' ', 'g'),
          btrim(p_admin_email), 'INSTITUTION_ADMIN', 'PENDING_VERIFICATION')
  RETURNING user_id INTO v_admin_id;

  -- Logged in the new institution's log, with the operator as actor.
  INSERT INTO action_log (institution_id, actor_id, actor_role, action_type, details)
  VALUES (v_institution_id, app_user_id(), 'PLATFORM_OPERATOR', 'CONFIG_CHANGED',
          jsonb_build_object('entity', 'institution', 'id', v_institution_id, 'old', NULL,
                             'new', jsonb_build_object('name', btrim(p_name),
                                                       'short_code', upper(btrim(p_short_code)),
                                                       'domains', v_domains,
                                                       'admin_user_id', v_admin_id)));

  RETURN QUERY SELECT v_institution_id, v_admin_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION create_institution(text, text, text[], text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION create_institution(text, text, text[], text, text, text) TO clearissue_app;


-- ---------------------------------------------------------------------------
-- Departments (FR-TEN-04)
-- ---------------------------------------------------------------------------

CREATE FUNCTION create_department(p_name text, p_type department_type) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_id bigint;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');

  INSERT INTO department (institution_id, name, type)
  VALUES (app_institution_id(), btrim(p_name), p_type)
  RETURNING department_id INTO v_id;

  PERFORM log_config_change('department', v_id, NULL,
    jsonb_build_object('name', btrim(p_name), 'type', p_type, 'is_active', true));
  RETURN v_id;
END;
$$;

-- update_department: rename, change type, or deactivate/reactivate.
-- Deactivating keeps every record that refers to the department.
CREATE FUNCTION update_department(
  p_department_id bigint,
  p_name          text,
  p_type          department_type,
  p_is_active     boolean
) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v_old department%ROWTYPE;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');

  SELECT d.* INTO v_old FROM department d WHERE d.department_id = p_department_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Department not found' USING ERRCODE = 'P0002';
  END IF;

  UPDATE department d
  SET name = btrim(p_name), type = p_type, is_active = p_is_active
  WHERE d.department_id = p_department_id;

  PERFORM log_config_change('department', p_department_id,
    jsonb_build_object('name', v_old.name, 'type', v_old.type, 'is_active', v_old.is_active),
    jsonb_build_object('name', btrim(p_name), 'type', p_type, 'is_active', p_is_active));
END;
$$;


-- ---------------------------------------------------------------------------
-- Categories (FR-TEN-05)
-- ---------------------------------------------------------------------------

-- check_category_links: shared checks for creating and editing a category.
-- A sub-category's parent must be a top-level category of the institution
-- (two levels, as the complaint form shows "Facilities > Electrical"), and
-- the default department must be active.
CREATE FUNCTION check_category_links(p_category_id bigint, p_parent_id bigint, p_default_department_id bigint)
RETURNS void
LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF p_parent_id IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM category c
                   WHERE c.category_id = p_parent_id AND c.parent_id IS NULL
                     AND c.category_id IS DISTINCT FROM p_category_id) THEN
      RAISE EXCEPTION 'Choose a top-level category as the parent'
        USING ERRCODE = '22023', COLUMN = 'parent_id';
    END IF;
    IF EXISTS (SELECT 1 FROM category c WHERE c.parent_id = p_category_id) THEN
      RAISE EXCEPTION 'This category has sub-categories, so it cannot become one'
        USING ERRCODE = '22023', COLUMN = 'parent_id';
    END IF;
  END IF;

  IF p_default_department_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM department d
                     WHERE d.department_id = p_default_department_id AND d.is_active) THEN
    RAISE EXCEPTION 'Choose an active department' USING ERRCODE = '22023', COLUMN = 'default_department_id';
  END IF;
END;
$$;

-- create_category: a category or sub-category. It starts with the default
-- SLA targets of SRS 4.4, so every category has a deadline policy
-- (S3-02 lets the Admin change them).
CREATE FUNCTION create_category(
  p_name                  text,
  p_description           text,
  p_parent_id             bigint,
  p_is_sensitive          boolean,
  p_requires_site_visit   boolean,
  p_default_department_id bigint
) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_id bigint;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');
  PERFORM check_category_links(NULL, p_parent_id, p_default_department_id);

  INSERT INTO category (institution_id, parent_id, name, description, is_sensitive,
                        requires_site_visit, default_department_id)
  VALUES (app_institution_id(), p_parent_id, btrim(p_name), NULLIF(btrim(p_description), ''),
          p_is_sensitive, p_requires_site_visit, p_default_department_id)
  RETURNING category_id INTO v_id;

  INSERT INTO sla_policy (institution_id, category_id, priority, review_hours, resolution_hours)
  SELECT app_institution_id(), v_id, t.priority, t.review_hours, t.resolution_hours
  FROM (VALUES ('URGENT'::complaint_priority, 2, 24), ('HIGH', 8, 24),
               ('MEDIUM', 16, 56), ('LOW', 24, 112)) AS t (priority, review_hours, resolution_hours);

  PERFORM log_config_change('category', v_id, NULL,
    jsonb_build_object('name', btrim(p_name), 'description', NULLIF(btrim(p_description), ''),
                       'parent_id', p_parent_id, 'is_sensitive', p_is_sensitive,
                       'requires_site_visit', p_requires_site_visit,
                       'default_department_id', p_default_department_id, 'is_active', true));
  RETURN v_id;
END;
$$;

CREATE FUNCTION update_category(
  p_category_id           bigint,
  p_name                  text,
  p_description           text,
  p_parent_id             bigint,
  p_is_sensitive          boolean,
  p_requires_site_visit   boolean,
  p_default_department_id bigint,
  p_is_active             boolean
) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v_old category%ROWTYPE;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');

  SELECT c.* INTO v_old FROM category c WHERE c.category_id = p_category_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Category not found' USING ERRCODE = 'P0002';
  END IF;
  PERFORM check_category_links(p_category_id, p_parent_id, p_default_department_id);

  UPDATE category c
  SET name = btrim(p_name), description = NULLIF(btrim(p_description), ''),
      parent_id = p_parent_id, is_sensitive = p_is_sensitive,
      requires_site_visit = p_requires_site_visit,
      default_department_id = p_default_department_id, is_active = p_is_active
  WHERE c.category_id = p_category_id;

  PERFORM log_config_change('category', p_category_id,
    jsonb_build_object('name', v_old.name, 'description', v_old.description,
                       'parent_id', v_old.parent_id, 'is_sensitive', v_old.is_sensitive,
                       'requires_site_visit', v_old.requires_site_visit,
                       'default_department_id', v_old.default_department_id,
                       'is_active', v_old.is_active),
    jsonb_build_object('name', btrim(p_name), 'description', NULLIF(btrim(p_description), ''),
                       'parent_id', p_parent_id, 'is_sensitive', p_is_sensitive,
                       'requires_site_visit', p_requires_site_visit,
                       'default_department_id', p_default_department_id,
                       'is_active', p_is_active));
END;
$$;


-- ---------------------------------------------------------------------------
-- Staff (FR-TEN-07/08, FR-AUTH-07)
-- ---------------------------------------------------------------------------

-- Only workers have skills. trg_worker_skill_role checks a new skill row;
-- trg_app_user_role_skills stops a worker who still has skills from
-- changing role. Together they keep worker_skill.user_id a WORKER.
CREATE FUNCTION worker_skill_role() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM app_user u WHERE u.user_id = NEW.user_id AND u.role = 'WORKER') THEN
    RAISE EXCEPTION 'Only workers have skills' USING ERRCODE = '22023', COLUMN = 'skill_category_ids';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_worker_skill_role BEFORE INSERT OR UPDATE ON worker_skill
  FOR EACH ROW EXECUTE FUNCTION worker_skill_role();

CREATE FUNCTION app_user_role_skills() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.role = 'WORKER' AND NEW.role <> 'WORKER'
     AND EXISTS (SELECT 1 FROM worker_skill s WHERE s.user_id = NEW.user_id) THEN
    RAISE EXCEPTION 'Remove the worker''s skills before changing their role'
      USING ERRCODE = '22023', COLUMN = 'role';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_app_user_role_skills BEFORE UPDATE OF role ON app_user
  FOR EACH ROW EXECUTE FUNCTION app_user_role_skills();

-- set_worker_skills: replaces a worker's skills with the given categories.
-- Returns the old list, for the log.
CREATE FUNCTION set_worker_skills(p_user_id bigint, p_category_ids bigint[]) RETURNS bigint[]
LANGUAGE plpgsql AS $$
DECLARE
  v_old bigint[];
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');

  SELECT coalesce(array_agg(s.category_id ORDER BY s.category_id), '{}') INTO v_old
  FROM worker_skill s WHERE s.user_id = p_user_id;

  DELETE FROM worker_skill s
  WHERE s.user_id = p_user_id AND NOT (s.category_id = ANY (coalesce(p_category_ids, '{}')));

  INSERT INTO worker_skill (institution_id, user_id, category_id)
  SELECT app_institution_id(), p_user_id, c
  FROM unnest(coalesce(p_category_ids, '{}')) AS c
  ON CONFLICT DO NOTHING;
  RETURN v_old;
END;
$$;

-- check_staff_fields: shared checks for inviting and editing staff.
CREATE FUNCTION check_staff_fields(p_role user_role, p_department_id bigint) RETURNS void
LANGUAGE plpgsql STABLE AS $$
BEGIN
  -- FR-AUTH-07: complainants register themselves; only staff are invited.
  IF p_role NOT IN ('AUTHORITY', 'MANAGEMENT', 'WORKER', 'INSTITUTION_ADMIN') THEN
    RAISE EXCEPTION 'Choose a staff role' USING ERRCODE = '22023', COLUMN = 'role';
  END IF;
  IF p_department_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM department d WHERE d.department_id = p_department_id AND d.is_active) THEN
    RAISE EXCEPTION 'Choose an active department' USING ERRCODE = '22023', COLUMN = 'department_id';
  END IF;
END;
$$;

-- invite_staff: creates a staff account with one role, a department and,
-- for workers, skills (FR-TEN-07). The account is PENDING_VERIFICATION
-- without a password until the person follows the emailed invitation (the
-- API calls issue_invitation next). Role rules (department for Management
-- and Workers, sensitive reviewers are Authority) are CHECK constraints.
CREATE FUNCTION invite_staff(
  p_username              text,
  p_full_name             text,
  p_email                 text,
  p_role                  user_role,
  p_department_id         bigint,
  p_designation           text,
  p_is_sensitive_reviewer boolean,
  p_skill_category_ids    bigint[]
) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_id bigint;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');
  PERFORM check_staff_fields(p_role, p_department_id);

  INSERT INTO app_user (institution_id, username, full_name, email, role, department_id,
                        designation, is_sensitive_reviewer, status)
  VALUES (app_institution_id(), lower(btrim(p_username)),
          regexp_replace(btrim(p_full_name), '\s+', ' ', 'g'), btrim(p_email), p_role,
          p_department_id, NULLIF(btrim(p_designation), ''), p_is_sensitive_reviewer,
          'PENDING_VERIFICATION')
  RETURNING user_id INTO v_id;

  PERFORM set_worker_skills(v_id, p_skill_category_ids);

  PERFORM log_config_change('user', v_id, NULL,
    jsonb_build_object('username', lower(btrim(p_username)), 'role', p_role,
                       'department_id', p_department_id,
                       'designation', NULLIF(btrim(p_designation), ''),
                       'is_sensitive_reviewer', p_is_sensitive_reviewer,
                       'skill_category_ids', coalesce(p_skill_category_ids, '{}'),
                       'status', 'PENDING_VERIFICATION'));
  RETURN v_id;
END;
$$;

-- update_staff: change a staff member's role, department, designation,
-- sensitive-reviewer flag or skills (FR-TEN-08). Complainant accounts
-- cannot be turned into staff (FR-AUTH-07), and an Admin cannot remove
-- their own Admin role.
CREATE FUNCTION update_staff(
  p_user_id               bigint,
  p_role                  user_role,
  p_department_id         bigint,
  p_designation           text,
  p_is_sensitive_reviewer boolean,
  p_skill_category_ids    bigint[]
) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v_old        app_user%ROWTYPE;
  v_old_skills bigint[];
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');

  SELECT u.* INTO v_old FROM app_user u
  WHERE u.user_id = p_user_id AND u.institution_id = app_institution_id()
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'User not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_old.role = 'COMPLAINANT' THEN
    RAISE EXCEPTION 'Complainant accounts cannot be given a staff role' USING ERRCODE = '55000';
  END IF;
  IF p_user_id = app_user_id() AND p_role <> 'INSTITUTION_ADMIN' THEN
    RAISE EXCEPTION 'You cannot remove your own Admin role' USING ERRCODE = '55000';
  END IF;
  PERFORM check_staff_fields(p_role, p_department_id);

  -- Skills go before a worker changes role, and come after someone becomes one.
  IF p_role = 'WORKER' THEN
    UPDATE app_user u
    SET role = p_role, department_id = p_department_id,
        designation = NULLIF(btrim(p_designation), ''), is_sensitive_reviewer = p_is_sensitive_reviewer
    WHERE u.user_id = p_user_id;
    v_old_skills := set_worker_skills(p_user_id, p_skill_category_ids);
  ELSE
    v_old_skills := set_worker_skills(p_user_id, '{}');
    UPDATE app_user u
    SET role = p_role, department_id = p_department_id,
        designation = NULLIF(btrim(p_designation), ''), is_sensitive_reviewer = p_is_sensitive_reviewer
    WHERE u.user_id = p_user_id;
  END IF;

  PERFORM log_config_change('user', p_user_id,
    jsonb_build_object('role', v_old.role, 'department_id', v_old.department_id,
                       'designation', v_old.designation,
                       'is_sensitive_reviewer', v_old.is_sensitive_reviewer,
                       'skill_category_ids', v_old_skills),
    jsonb_build_object('role', p_role, 'department_id', p_department_id,
                       'designation', NULLIF(btrim(p_designation), ''),
                       'is_sensitive_reviewer', p_is_sensitive_reviewer,
                       'skill_category_ids',
                       CASE WHEN p_role = 'WORKER' THEN coalesce(p_skill_category_ids, '{}') ELSE '{}' END));
END;
$$;

-- deactivate_user: the user can no longer sign in; their open sessions stop
-- working at the next request (start_request checks the status). All their
-- records and log entries stay (FR-TEN-08).
CREATE FUNCTION deactivate_user(p_user_id bigint) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
  v_old app_user%ROWTYPE;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');

  SELECT u.* INTO v_old FROM app_user u
  WHERE u.user_id = p_user_id AND u.institution_id = app_institution_id()
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'User not found' USING ERRCODE = 'P0002';
  END IF;
  IF p_user_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot deactivate your own account' USING ERRCODE = '55000';
  END IF;
  IF v_old.status = 'DEACTIVATED' THEN
    RAISE EXCEPTION 'This account is already deactivated' USING ERRCODE = '55000';
  END IF;

  UPDATE app_user u SET status = 'DEACTIVATED' WHERE u.user_id = p_user_id;

  PERFORM log_config_change('user', p_user_id,
    jsonb_build_object('status', v_old.status), jsonb_build_object('status', 'DEACTIVATED'));
END;
$$;
