-- SRS 8.1.4 (FR-AUTH-02): an email's domain must be one of the institution's
-- domains. Until now only sign-up (register_complainant) checked it, so the
-- first Admin of a new institution (create_institution) and invited staff
-- (invite_staff) could get any address. A trigger enforces it for every
-- account with an institution, whatever routine creates or changes it. The
-- Platform Operator has no institution and is exempt.

CREATE FUNCTION app_user_email_domain() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_domains text;
BEGIN
  -- No institution (Platform Operator), or not an email at all: the latter
  -- is reported by ck_app_user_email, which runs after this trigger.
  IF NEW.institution_id IS NULL OR position('@' IN NEW.email) = 0 THEN
    RETURN NEW;
  END IF;

  IF EXISTS (SELECT 1 FROM institution_domain d
             WHERE d.institution_id = NEW.institution_id
               AND d.domain = split_part(NEW.email, '@', 2)::citext) THEN
    RETURN NEW;
  END IF;

  SELECT string_agg('@' || d.domain, ' or ' ORDER BY d.domain) INTO v_domains
  FROM institution_domain d WHERE d.institution_id = NEW.institution_id;

  IF v_domains IS NULL THEN
    RAISE EXCEPTION 'This institution has no email domains yet, so it cannot have accounts'
      USING ERRCODE = '22023', COLUMN = 'email';
  END IF;
  RAISE EXCEPTION 'The email address must end in %', v_domains
    USING ERRCODE = '22023', COLUMN = 'email';
END;
$$;

CREATE TRIGGER trg_app_user_email_domain BEFORE INSERT OR UPDATE OF email, institution_id ON app_user
  FOR EACH ROW EXECUTE FUNCTION app_user_email_domain();
