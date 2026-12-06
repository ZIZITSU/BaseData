-- Emergency contacts (S4-03; FR-EMC-01..06, 08..10, BR-14; SRS 6.2.4).
--
-- Every department keeps named people who can be called at once, one of
-- them primary; the Institution Admin also keeps institution-wide numbers
-- (security, medical centre, 999), which have no department. Every member
-- reads the directory; the Institution Admin manages every entry and
-- Management the entries of their own department. Contacts are deactivated,
-- never deleted, and every change is logged (log_config_change, 0014).
--
-- Decision: a contact is a name typed by the admin or manager, not a link
-- to a staff account (FR-EMC-01 allows "or name, if not a user"); nothing in
-- this item needs the link.


-- valid_duty_hours: the string "24/7", or a non-empty array of weekly
-- windows {"day": 0-6 (0 = Sunday, as in the calendar), "start": "HH:MM",
-- "end": "HH:MM"} with start before end, in the institution's time zone. A
-- night shift is two windows, one each side of midnight ("end": "24:00").
CREATE FUNCTION valid_duty_hours(p_duty_hours jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p_duty_hours = '"24/7"' THEN true
    WHEN jsonb_typeof(p_duty_hours) = 'array' AND jsonb_array_length(p_duty_hours) > 0 THEN
      NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_duty_hours) w
        WHERE NOT coalesce(jsonb_typeof(w) = 'object'
                           AND jsonb_typeof(w -> 'day') = 'number' AND (w ->> 'day') ~ '^[0-6]$'
                           AND (w ->> 'start') ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
                           AND (w ->> 'end') ~ '^(([01][0-9]|2[0-3]):[0-5][0-9]|24:00)$'
                           AND (w ->> 'start') < (w ->> 'end'), false))
    ELSE false
  END
$$;

-- is_on_duty: do the duty hours cover this local time? (FR-EMC-05)
CREATE FUNCTION is_on_duty(p_duty_hours jsonb, p_local timestamp) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT p_duty_hours = '"24/7"'
      OR EXISTS (SELECT 1
                 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_duty_hours) = 'array'
                                                THEN p_duty_hours ELSE '[]' END) w
                 WHERE (w ->> 'day')::int = extract(DOW FROM p_local)
                   AND to_char(p_local, 'HH24:MI') >= w ->> 'start'
                   AND to_char(p_local, 'HH24:MI') <  w ->> 'end')
$$;


CREATE TABLE emergency_contact (
  emergency_contact_id bigint       GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id       bigint       NOT NULL REFERENCES institution,
  department_id        bigint,                 -- NULL: an institution-wide number (FR-EMC-06)
  display_name         varchar(100) NOT NULL,
  designation          varchar(100) NOT NULL,
  phone                varchar(16)  NOT NULL,  -- E.164
  alt_phone            varchar(16),
  duty_hours           jsonb        NOT NULL DEFAULT '"24/7"',
  is_primary           boolean      NOT NULL DEFAULT false,
  is_official_number   boolean      NOT NULL DEFAULT true,
  consent_at           date,                   -- when the staff member agreed to share the number
  verified_at          timestamptz  NOT NULL DEFAULT now(),
  is_active            boolean      NOT NULL DEFAULT true,
  created_at           timestamptz  NOT NULL DEFAULT now(),
  updated_at           timestamptz  NOT NULL DEFAULT now(),

  CONSTRAINT fk_emergency_contact_department FOREIGN KEY (institution_id, department_id)
    REFERENCES department (institution_id, department_id),
  CONSTRAINT ck_emergency_contact_name        CHECK (char_length(btrim(display_name)) >= 1),
  CONSTRAINT ck_emergency_contact_designation CHECK (char_length(btrim(designation)) >= 1),
  CONSTRAINT ck_emergency_contact_phone       CHECK (phone ~ '^\+[1-9][0-9]{7,14}$'),
  CONSTRAINT ck_emergency_contact_alt_phone   CHECK (alt_phone ~ '^\+[1-9][0-9]{7,14}$'),
  CONSTRAINT ck_emergency_contact_duty_hours  CHECK (valid_duty_hours(duty_hours)),
  -- FR-EMC-08: an official duty number, or one the person agreed to share.
  CONSTRAINT ck_emergency_contact_consent     CHECK (is_official_number OR consent_at IS NOT NULL),
  -- Primary is per department, and only for an active contact.
  CONSTRAINT ck_emergency_contact_primary     CHECK (NOT is_primary OR (department_id IS NOT NULL AND is_active))
);
-- BR-14: one primary contact per department (a rule, not a performance
-- index: it holds only the few primary rows).
CREATE UNIQUE INDEX uq_emergency_contact_one_primary ON emergency_contact (department_id) WHERE is_primary;

CREATE TRIGGER trg_emergency_contact_updated_at BEFORE UPDATE ON emergency_contact
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();


-- can_manage_emergency_contact: the Institution Admin manages every entry,
-- Management the entries of their own department (FR-EMC-01, FR-EMC-06).
CREATE FUNCTION can_manage_emergency_contact(p_department_id bigint) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT coalesce(app_role() = 'INSTITUTION_ADMIN'
                  OR (app_role() = 'MANAGEMENT' AND p_department_id = (SELECT app_department_id())), false)
$$;

-- Every member of the institution reads the directory (NFR: only signed-in
-- members); writes follow can_manage_emergency_contact, also for a query
-- that bypasses the routines below.
ALTER TABLE emergency_contact ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON emergency_contact TO clearissue_app;
CREATE POLICY p_emergency_contact_read ON emergency_contact FOR SELECT
  USING (institution_id = app_institution_id());
CREATE POLICY p_emergency_contact_insert ON emergency_contact FOR INSERT
  WITH CHECK (institution_id = app_institution_id() AND can_manage_emergency_contact(department_id));
CREATE POLICY p_emergency_contact_update ON emergency_contact FOR UPDATE
  USING (institution_id = app_institution_id() AND can_manage_emergency_contact(department_id))
  WITH CHECK (institution_id = app_institution_id() AND can_manage_emergency_contact(department_id));


-- check_emergency_contact: the field checks of add and update, with the
-- messages the form shows (the constraints above stay the guarantee).
CREATE FUNCTION check_emergency_contact(p_display_name text, p_designation text, p_phone text, p_alt_phone text,
                                        p_duty_hours jsonb, p_is_official_number boolean, p_consent_at date)
RETURNS void
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF char_length(btrim(coalesce(p_display_name, ''))) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Give a name of up to 100 characters' USING ERRCODE = '22023', COLUMN = 'display_name';
  END IF;
  IF char_length(btrim(coalesce(p_designation, ''))) NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Give a designation of up to 100 characters' USING ERRCODE = '22023', COLUMN = 'designation';
  END IF;
  IF p_phone IS NULL OR p_phone !~ '^\+[1-9][0-9]{7,14}$' THEN
    RAISE EXCEPTION 'Please enter a valid phone number, for example +8801XXXXXXXXX'
      USING ERRCODE = '22023', COLUMN = 'phone';
  END IF;
  IF p_alt_phone !~ '^\+[1-9][0-9]{7,14}$' THEN
    RAISE EXCEPTION 'Please enter a valid phone number, for example +8801XXXXXXXXX'
      USING ERRCODE = '22023', COLUMN = 'alt_phone';
  END IF;
  IF NOT coalesce(valid_duty_hours(p_duty_hours), false) THEN
    RAISE EXCEPTION 'Please give the hours this contact is on duty' USING ERRCODE = '22023', COLUMN = 'duty_hours';
  END IF;
  IF NOT p_is_official_number AND p_consent_at IS NULL THEN
    RAISE EXCEPTION 'Give the date the staff member agreed to share this number'
      USING ERRCODE = '22023', COLUMN = 'consent_at';
  END IF;
END;
$$;

CREATE FUNCTION emergency_contact_json(p_contact emergency_contact) RETURNS jsonb
LANGUAGE sql IMMUTABLE AS $$
  SELECT to_jsonb(p_contact) - 'created_at' - 'updated_at' - 'institution_id'
$$;


-- add_emergency_contact (FR-EMC-01, FR-EMC-06). The first active contact
-- of a department becomes its primary; marking another primary moves the
-- mark (BR-14).
CREATE FUNCTION add_emergency_contact(p_department_id bigint, p_display_name text, p_designation text, p_phone text,
                                      p_alt_phone text, p_duty_hours jsonb, p_is_primary boolean,
                                      p_is_official_number boolean, p_consent_at date)
RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_contact emergency_contact%ROWTYPE;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN', 'MANAGEMENT');
  IF NOT can_manage_emergency_contact(p_department_id) THEN
    RAISE EXCEPTION 'You can manage only your own department''s emergency contacts' USING ERRCODE = '42501';
  END IF;
  PERFORM check_emergency_contact(p_display_name, p_designation, p_phone, p_alt_phone, p_duty_hours,
                                  p_is_official_number, p_consent_at);

  IF p_department_id IS NOT NULL THEN
    IF p_is_primary THEN
      UPDATE emergency_contact SET is_primary = false WHERE department_id = p_department_id AND is_primary;
    END IF;
  END IF;

  INSERT INTO emergency_contact (institution_id, department_id, display_name, designation, phone, alt_phone,
                                 duty_hours, is_primary, is_official_number, consent_at)
  VALUES (app_institution_id(), p_department_id, btrim(p_display_name), btrim(p_designation), p_phone, p_alt_phone,
          p_duty_hours,
          p_department_id IS NOT NULL
            AND (p_is_primary OR NOT EXISTS (SELECT 1 FROM emergency_contact
                                             WHERE department_id = p_department_id AND is_primary)),
          p_is_official_number, CASE WHEN p_is_official_number THEN NULL ELSE p_consent_at END)
  RETURNING * INTO v_contact;

  PERFORM log_config_change('emergency_contact', v_contact.emergency_contact_id, NULL, emergency_contact_json(v_contact));
  RETURN v_contact.emergency_contact_id;
END;
$$;

-- update_emergency_contact: the department stays; the primary mark can be
-- moved here but not taken away (choose another primary instead).
CREATE PROCEDURE update_emergency_contact(p_contact_id bigint, p_display_name text, p_designation text, p_phone text,
                                          p_alt_phone text, p_duty_hours jsonb, p_is_primary boolean,
                                          p_is_official_number boolean, p_consent_at date)
LANGUAGE plpgsql AS $$
DECLARE
  v_old emergency_contact%ROWTYPE;
  v_new emergency_contact%ROWTYPE;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN', 'MANAGEMENT');
  SELECT * INTO v_old FROM emergency_contact WHERE emergency_contact_id = p_contact_id AND is_active FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Emergency contact not found' USING ERRCODE = 'P0002';
  END IF;
  IF NOT can_manage_emergency_contact(v_old.department_id) THEN
    RAISE EXCEPTION 'You can manage only your own department''s emergency contacts' USING ERRCODE = '42501';
  END IF;
  PERFORM check_emergency_contact(p_display_name, p_designation, p_phone, p_alt_phone, p_duty_hours,
                                  p_is_official_number, p_consent_at);
  IF v_old.is_primary AND NOT p_is_primary THEN
    RAISE EXCEPTION 'Make another contact primary instead' USING ERRCODE = '55000', COLUMN = 'is_primary';
  END IF;
  IF p_is_primary AND NOT v_old.is_primary AND v_old.department_id IS NOT NULL THEN
    UPDATE emergency_contact SET is_primary = false WHERE department_id = v_old.department_id AND is_primary;
  END IF;

  UPDATE emergency_contact
  SET display_name = btrim(p_display_name), designation = btrim(p_designation), phone = p_phone,
      alt_phone = p_alt_phone, duty_hours = p_duty_hours,
      is_primary = p_is_primary AND department_id IS NOT NULL,
      is_official_number = p_is_official_number,
      consent_at = CASE WHEN p_is_official_number THEN NULL ELSE p_consent_at END,
      verified_at = now()
  WHERE emergency_contact_id = p_contact_id
  RETURNING * INTO v_new;

  PERFORM log_config_change('emergency_contact', p_contact_id, emergency_contact_json(v_old), emergency_contact_json(v_new));
END;
$$;

-- deactivate_emergency_contact: the primary goes last, so that a department
-- with contacts always has a primary (BR-14). A department left with none
-- is listed for the admin (departments_without_emergency_contact).
CREATE PROCEDURE deactivate_emergency_contact(p_contact_id bigint)
LANGUAGE plpgsql AS $$
DECLARE
  v_old emergency_contact%ROWTYPE;
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN', 'MANAGEMENT');
  SELECT * INTO v_old FROM emergency_contact WHERE emergency_contact_id = p_contact_id AND is_active FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Emergency contact not found' USING ERRCODE = 'P0002';
  END IF;
  IF NOT can_manage_emergency_contact(v_old.department_id) THEN
    RAISE EXCEPTION 'You can manage only your own department''s emergency contacts' USING ERRCODE = '42501';
  END IF;
  IF v_old.is_primary AND EXISTS (SELECT 1 FROM emergency_contact
                                  WHERE department_id = v_old.department_id AND is_active
                                    AND emergency_contact_id <> p_contact_id) THEN
    RAISE EXCEPTION 'Make another contact primary first' USING ERRCODE = '55000';
  END IF;

  UPDATE emergency_contact SET is_active = false, is_primary = false WHERE emergency_contact_id = p_contact_id;
  PERFORM log_config_change('emergency_contact', p_contact_id, jsonb_build_object('is_active', true),
                            jsonb_build_object('is_active', false));
END;
$$;

-- confirm_emergency_contacts (FR-EMC-09): the department's contacts are
-- still right. NULL: the institution-wide numbers (admin only).
CREATE PROCEDURE confirm_emergency_contacts(p_department_id bigint)
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN', 'MANAGEMENT');
  IF NOT can_manage_emergency_contact(p_department_id) THEN
    RAISE EXCEPTION 'You can manage only your own department''s emergency contacts' USING ERRCODE = '42501';
  END IF;
  UPDATE emergency_contact SET verified_at = now()
  WHERE department_id IS NOT DISTINCT FROM p_department_id AND is_active;
  PERFORM log_config_change('emergency_contacts_confirmed', p_department_id, NULL, NULL);
END;
$$;

-- log_emergency_call (FR-EMC-10): who tapped Call on which contact, when.
-- ClearIssue does not place, record or monitor the call.
CREATE PROCEDURE log_emergency_call(p_contact_id bigint)
LANGUAGE plpgsql AS $$
BEGIN
  IF app_user_id() IS NULL THEN
    RAISE EXCEPTION 'Sign in first' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM emergency_contact WHERE emergency_contact_id = p_contact_id AND is_active) THEN
    RAISE EXCEPTION 'Emergency contact not found' USING ERRCODE = 'P0002';
  END IF;
  PERFORM log_action('EMERGENCY_CALL', NULL, jsonb_build_object('contact_id', p_contact_id));
END;
$$;


-- emergency_directory (FR-EMC-03/05/06/09): active contacts, the
-- institution-wide numbers first, then each department with whoever is on
-- duty now first and, when nobody is, the primary first. stale: not
-- confirmed for 90 days.
CREATE FUNCTION emergency_directory()
RETURNS TABLE (emergency_contact_id bigint, department_id bigint, department_name text, display_name text,
               designation text, phone text, alt_phone text, duty_hours jsonb, is_primary boolean,
               is_official_number boolean, consent_at date, on_duty boolean, is_stale boolean,
               verified_at timestamptz, can_manage boolean)
LANGUAGE sql STABLE AS $$
  SELECT e.emergency_contact_id, e.department_id, d.name::text, e.display_name::text, e.designation::text,
         e.phone::text, e.alt_phone::text, e.duty_hours, e.is_primary, e.is_official_number, e.consent_at,
         is_on_duty(e.duty_hours, now() AT TIME ZONE (i.calendar ->> 'time_zone')),
         e.verified_at < now() - interval '90 days', e.verified_at,
         can_manage_emergency_contact(e.department_id)
  FROM emergency_contact e
  JOIN institution i ON i.institution_id = e.institution_id
  LEFT JOIN department d ON d.department_id = e.department_id
  WHERE e.is_active
  ORDER BY e.department_id IS NOT NULL, d.name,
           is_on_duty(e.duty_hours, now() AT TIME ZONE (i.calendar ->> 'time_zone')) DESC,
           e.is_primary DESC, e.display_name
$$;

-- departments_without_emergency_contact (FR-EMC-02, BR-14): active
-- departments that handle an active category and have no primary contact.
CREATE FUNCTION departments_without_emergency_contact()
RETURNS TABLE (department_id bigint, name text)
LANGUAGE plpgsql STABLE AS $$
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');
  RETURN QUERY
  SELECT d.department_id, d.name::text
  FROM department d
  WHERE d.is_active
    AND EXISTS (SELECT 1 FROM category c WHERE c.default_department_id = d.department_id AND c.is_active)
    AND NOT EXISTS (SELECT 1 FROM emergency_contact e WHERE e.department_id = d.department_id AND e.is_primary)
  ORDER BY d.name;
END;
$$;

GRANT EXECUTE ON FUNCTION valid_duty_hours(jsonb), is_on_duty(jsonb, timestamp), can_manage_emergency_contact(bigint),
  check_emergency_contact(text, text, text, text, jsonb, boolean, date), emergency_contact_json(emergency_contact),
  add_emergency_contact(bigint, text, text, text, text, jsonb, boolean, boolean, date),
  emergency_directory(), departments_without_emergency_contact() TO clearissue_app;
GRANT EXECUTE ON PROCEDURE update_emergency_contact(bigint, text, text, text, text, jsonb, boolean, boolean, date),
  deactivate_emergency_contact(bigint), confirm_emergency_contacts(bigint), log_emergency_call(bigint) TO clearissue_app;
