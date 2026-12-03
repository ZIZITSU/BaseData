-- 0015: filing, editing and withdrawing a complaint, and its attachments
-- (S1-04, S1-05; FR-SUB-02/04/08/09/10/13, BR-02, BR-06, UC-03, UC-04).
-- All run with the complainant's rights, so row-level security limits them
-- to the complainant's own complaints.


-- trg_new_complaint: a complaint in a sensitive category is always private
-- (FR-SUB-04, BR-06), however it was filed or later re-categorised.
CREATE FUNCTION new_complaint() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM category c WHERE c.category_id = NEW.category_id AND c.is_sensitive) THEN
    NEW.visibility := 'PRIVATE';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_new_complaint BEFORE INSERT OR UPDATE OF category_id, visibility ON complaint
  FOR EACH ROW EXECUTE FUNCTION new_complaint();


-- next_public_ref: the next readable ID for an institution, such as
-- IUT-2026-000123 (FR-SUB-08). The number restarts each year (in the
-- institution's time zone). An advisory lock makes concurrent filings in
-- one institution take turns, so two complaints never get the same number.
-- SECURITY DEFINER because a complainant cannot see others' complaints,
-- and the next number depends on all of them.
CREATE FUNCTION next_public_ref(p_institution_id bigint) RETURNS varchar
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_prefix text;
  v_next   integer;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('next_public_ref'), p_institution_id::integer);

  SELECT i.short_code || '-' || to_char(now() AT TIME ZONE (i.calendar ->> 'time_zone'), 'YYYY') || '-'
  INTO v_prefix
  FROM institution i
  WHERE i.institution_id = p_institution_id;

  SELECT coalesce(max(right(c.public_ref, 6)::integer), 0) + 1 INTO v_next
  FROM complaint c
  WHERE c.institution_id = p_institution_id AND c.public_ref LIKE v_prefix || '%';

  RETURN v_prefix || lpad(v_next::text, 6, '0');
END;
$$;

REVOKE EXECUTE ON FUNCTION next_public_ref(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION next_public_ref(bigint) TO clearissue_app;


-- check_complaint_fields: the field rules of SRS 8.1.4 with their form
-- messages, shared by submit and edit. (The CHECK constraints on complaint
-- stay as the last line of defence; these give the user a clear message,
-- including for text longer than the column.)
CREATE FUNCTION check_complaint_fields(
  p_title       text,
  p_description text,
  p_category_id bigint,
  p_location    text
) RETURNS void
LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF char_length(btrim(p_title)) NOT BETWEEN 10 AND 100 OR p_title IS NULL THEN
    RAISE EXCEPTION 'Title must be 10–100 characters' USING ERRCODE = '22023', COLUMN = 'title';
  END IF;
  IF char_length(btrim(p_description)) NOT BETWEEN 30 AND 5000 OR p_description IS NULL THEN
    RAISE EXCEPTION 'Please describe the issue in 30–5,000 characters'
      USING ERRCODE = '22023', COLUMN = 'description';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM category c WHERE c.category_id = p_category_id AND c.is_active) THEN
    RAISE EXCEPTION 'Please select a category' USING ERRCODE = '22023', COLUMN = 'category_id';
  END IF;
  IF char_length(btrim(p_location)) > 150 THEN
    RAISE EXCEPTION 'Location is too long' USING ERRCODE = '22023', COLUMN = 'location';
  END IF;
END;
$$;


-- submit_complaint: files a complaint (FR-SUB-08, UC-03).
--   Stores it as SUBMITTED with a readable ID, keeps the original content as
--   revision 1, computes the receipt hash and writes the SUBMITTED log entry,
--   all in one transaction: it succeeds completely or leaves nothing.
--   The review deadline (review_due_at) is set by compute_due_at in S3-02.
-- Receipt hash: SHA-256 (hex) of the jsonb text of
--   {public_ref, title, description, category_id, location, submitted_at}
--   with submitted_at in UTC as YYYY-MM-DDTHH:MI:SS.USZ. jsonb prints keys in
--   a fixed order, so the hash can be recomputed from revision 1 (UC-09).
-- Raises 42501 unless the caller is a complainant, 54000 after 10 filings
-- in 24 hours (FR-SUB-13), 22023 for an invalid field.
CREATE PROCEDURE submit_complaint(
  p_category_id    bigint,
  p_title          text,
  p_description    text,
  p_location       text,
  p_visibility     complaint_visibility,
  p_is_anonymous   boolean,
  INOUT p_complaint_id bigint  DEFAULT NULL,
  INOUT p_public_ref   varchar DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
  v_now         timestamptz := now();
  v_title       text := btrim(p_title);
  v_description text := btrim(p_description);
  v_location    text := NULLIF(btrim(p_location), '');
  v_hash        text;
BEGIN
  PERFORM require_role('COMPLAINANT');

  IF (SELECT count(*) FROM complaint c
      WHERE c.complainant_id = app_user_id() AND c.created_at > v_now - interval '24 hours') >= 10 THEN
    RAISE EXCEPTION 'You can file at most 10 complaints in 24 hours. Please try again later'
      USING ERRCODE = '54000';
  END IF;
  PERFORM check_complaint_fields(v_title, v_description, p_category_id, v_location);

  p_public_ref := next_public_ref(app_institution_id());
  v_hash := encode(digest(jsonb_build_object(
      'public_ref',   p_public_ref,
      'title',        v_title,
      'description',  v_description,
      'category_id',  p_category_id,
      'location',     v_location,
      'submitted_at', to_char(v_now AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    )::text, 'sha256'), 'hex');

  -- trg_new_complaint forces PRIVATE for a sensitive category.
  INSERT INTO complaint (institution_id, public_ref, complainant_id, category_id, title, description,
                         location, visibility, is_anonymous, receipt_hash, created_at, updated_at)
  VALUES (app_institution_id(), p_public_ref, app_user_id(), p_category_id, v_title, v_description,
          v_location, coalesce(p_visibility, 'PRIVATE'), coalesce(p_is_anonymous, false), v_hash,
          v_now, v_now)
  RETURNING complaint_id INTO p_complaint_id;

  INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description,
                                  category_id, location, edited_at)
  VALUES (app_institution_id(), p_complaint_id, 1, v_title, v_description, p_category_id,
          v_location, v_now);

  PERFORM log_action('SUBMITTED', p_complaint_id, jsonb_build_object('public_ref', p_public_ref),
                     NULL, 'SUBMITTED');
END;
$$;


-- lock_own_complaint: the caller's own complaint, locked for change, which
-- must still be SUBMITTED (BR-02: after review starts, the original content
-- is fixed). Shared by edit, withdraw and adding attachments.
-- Raises P0002 if not found (row-level security also hides other people's
-- complaints), 42501 if it is not the caller's, 55000 if review has started.
CREATE FUNCTION lock_own_complaint(p_complaint_id bigint, p_action text) RETURNS complaint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  PERFORM require_role('COMPLAINANT');

  SELECT c.* INTO v_complaint FROM complaint c WHERE c.complaint_id = p_complaint_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_complaint.complainant_id <> app_user_id() THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.status <> 'SUBMITTED' THEN
    RAISE EXCEPTION 'This complaint can no longer be % because its review has started', p_action
      USING ERRCODE = '55000';
  END IF;
  RETURN v_complaint;
END;
$$;


-- edit_complaint: the complainant changes title, description, category or
-- location while the complaint is SUBMITTED (FR-SUB-09, BR-02). The new
-- content is stored as the next revision; earlier revisions stay.
CREATE PROCEDURE edit_complaint(
  p_complaint_id bigint,
  p_title        text,
  p_description  text,
  p_category_id  bigint,
  p_location     text
)
LANGUAGE plpgsql AS $$
DECLARE
  v_title       text := btrim(p_title);
  v_description text := btrim(p_description);
  v_location    text := NULLIF(btrim(p_location), '');
  v_revision    smallint;
BEGIN
  PERFORM lock_own_complaint(p_complaint_id, 'edited');
  PERFORM check_complaint_fields(v_title, v_description, p_category_id, v_location);

  UPDATE complaint c
  SET title = v_title, description = v_description, category_id = p_category_id, location = v_location
  WHERE c.complaint_id = p_complaint_id;

  SELECT max(r.revision_no) + 1 INTO v_revision
  FROM complaint_revision r WHERE r.complaint_id = p_complaint_id;

  INSERT INTO complaint_revision (institution_id, complaint_id, revision_no, title, description,
                                  category_id, location)
  VALUES (app_institution_id(), p_complaint_id, v_revision, v_title, v_description,
          p_category_id, v_location);

  PERFORM log_action('EDITED', p_complaint_id, jsonb_build_object('revision_no', v_revision));
END;
$$;


-- withdraw_complaint: the complainant withdraws a complaint before review
-- (FR-SUB-10). It is never deleted; it just becomes WITHDRAWN.
CREATE PROCEDURE withdraw_complaint(p_complaint_id bigint)
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM lock_own_complaint(p_complaint_id, 'withdrawn');

  UPDATE complaint c SET status = 'WITHDRAWN' WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('WITHDRAWN', p_complaint_id, '{}', 'SUBMITTED', 'WITHDRAWN');
END;
$$;


-- add_attachment: records a stored file on the caller's own SUBMITTED
-- complaint (FR-SUB-02/14). The API has already checked the file's real
-- type, removed location metadata and measured its length; the CHECK
-- constraints on attachment hold the type, size and length limits, and
-- trg_attachment_limit the per-complaint counts.
CREATE FUNCTION add_attachment(
  p_complaint_id     bigint,
  p_kind             attachment_kind,
  p_file_name        text,
  p_mime_type        text,
  p_size_bytes       integer,
  p_duration_seconds numeric,
  p_storage_key      text,
  p_sha256           text
) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_id bigint;
BEGIN
  PERFORM lock_own_complaint(p_complaint_id, 'changed');

  INSERT INTO attachment (institution_id, complaint_id, uploader_id, kind, file_name, mime_type,
                          size_bytes, duration_seconds, storage_key, sha256)
  VALUES (app_institution_id(), p_complaint_id, app_user_id(), p_kind, btrim(p_file_name),
          p_mime_type, p_size_bytes, p_duration_seconds, p_storage_key, p_sha256)
  RETURNING attachment_id INTO v_id;
  RETURN v_id;
END;
$$;


-- trg_attachment_limit: at most 5 files per complaint, of which at most one
-- voice message (FR-SUB-02, SRS 8.1.4). Locks the complaint row first so
-- two uploads at the same moment cannot both pass the count.
CREATE FUNCTION attachment_limit() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM 1 FROM complaint c WHERE c.complaint_id = NEW.complaint_id FOR UPDATE;

  IF (SELECT count(*) FROM attachment a WHERE a.complaint_id = NEW.complaint_id) >= 5 THEN
    RAISE EXCEPTION 'You can attach at most 5 files' USING ERRCODE = '22023', COLUMN = 'files';
  END IF;
  IF NEW.kind = 'VOICE'
     AND EXISTS (SELECT 1 FROM attachment a WHERE a.complaint_id = NEW.complaint_id AND a.kind = 'VOICE') THEN
    RAISE EXCEPTION 'Only one voice message per complaint' USING ERRCODE = '22023', COLUMN = 'voice';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_attachment_limit BEFORE INSERT ON attachment
  FOR EACH ROW EXECUTE FUNCTION attachment_limit();
