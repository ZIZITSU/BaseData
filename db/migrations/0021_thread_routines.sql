-- 0021: the private thread, internal notes and amendments (S2-02, S2-05;
-- FR-COM-01/02/04/05, FR-SUB-11, BR-02, BR-07).


-- user_label: name and role of a user, as far as the signed-in user may see
-- them. Staff names are shown to complainants (who is handling my
-- complaint), but row-level security hides other users from complainants,
-- hence SECURITY DEFINER. Another complainant's name is never returned to
-- a complainant. Callers apply the anonymity rule on top (FR-COM-05).
CREATE FUNCTION user_label(p_user_id bigint, OUT full_name text, OUT role user_role)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT u.full_name::text, u.role
  FROM app_user u
  WHERE u.user_id = p_user_id
    AND u.institution_id = app_institution_id()
    AND (u.role <> 'COMPLAINANT' OR u.user_id = app_user_id() OR app_role() <> 'COMPLAINANT')
$$;

REVOKE EXECUTE ON FUNCTION user_label(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION user_label(bigint) TO clearissue_app;


-- check_message_body: 1–2,000 characters (FR-COM-04, SRS 8.1.4).
CREATE FUNCTION check_message_body(p_body text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
BEGIN
  IF char_length(btrim(coalesce(p_body, ''))) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Write 1–2,000 characters' USING ERRCODE = '22023', COLUMN = 'body';
  END IF;
  RETURN btrim(p_body);
END;
$$;


-- add_comment: a message in the private thread, or an internal note that
-- only staff see (FR-COM-01/02). Anyone who may work on the complaint can
-- write (can_access_complaint): the complainant, the Complaint Authority,
-- the department's Management and the assigned worker. Not on withdrawn
-- or closed complaints. Returns the comment_id (files are added with
-- add_comment_attachment).
CREATE FUNCTION add_comment(p_complaint_id bigint, p_thread comment_thread, p_body text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_body      text;
  v_id        bigint;
BEGIN
  PERFORM require_role('COMPLAINANT', 'AUTHORITY', 'MANAGEMENT', 'WORKER');
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF p_thread IS NULL OR p_thread NOT IN ('PRIVATE', 'INTERNAL') THEN
    RAISE EXCEPTION 'Choose the private thread or an internal note' USING ERRCODE = '22023', COLUMN = 'thread';
  END IF;
  IF p_thread = 'INTERNAL' AND app_role() = 'COMPLAINANT' THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.status IN ('WITHDRAWN', 'CLOSED') THEN
    RAISE EXCEPTION 'This complaint is closed to new messages' USING ERRCODE = '55000';
  END IF;
  v_body := check_message_body(p_body);

  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), p_thread, v_body)
  RETURNING comment_id INTO v_id;

  PERFORM log_action('COMMENTED', p_complaint_id, jsonb_build_object('comment_id', v_id, 'thread', p_thread));
  RETURN v_id;
END;
$$;


-- add_amendment: after review has started the complainant can no longer
-- edit the complaint (BR-02) but can add to it (FR-SUB-11): text, plus up
-- to 5 more files in all (trg_attachment_limit). Amendments cannot be
-- changed afterwards.
CREATE FUNCTION add_amendment(p_complaint_id bigint, p_body text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_body      text;
  v_id        bigint;
BEGIN
  PERFORM require_role('COMPLAINANT');
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF v_complaint.status = 'SUBMITTED' THEN
    RAISE EXCEPTION 'Until review starts, edit the complaint instead' USING ERRCODE = '55000';
  END IF;
  IF v_complaint.status IN ('WITHDRAWN', 'CLOSED') THEN
    RAISE EXCEPTION 'This complaint can no longer be amended' USING ERRCODE = '55000';
  END IF;
  v_body := check_message_body(p_body);

  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), 'AMENDMENT', v_body)
  RETURNING comment_id INTO v_id;

  PERFORM log_action('AMENDED', p_complaint_id, jsonb_build_object('comment_id', v_id));
  RETURN v_id;
END;
$$;


-- lock_own_recent_comment: the caller's own message, locked for change,
-- written less than 5 minutes ago (FR-COM-04).
CREATE FUNCTION lock_own_recent_comment(p_comment_id bigint, p_action text) RETURNS comment
LANGUAGE plpgsql AS $$
DECLARE
  v_comment comment%ROWTYPE;
BEGIN
  SELECT m.* INTO v_comment FROM comment m WHERE m.comment_id = p_comment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Message not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_comment.author_id <> app_user_id() THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
  IF v_comment.created_at < now() - interval '5 minutes' THEN
    RAISE EXCEPTION 'A message can only be % within 5 minutes', p_action USING ERRCODE = '55000';
  END IF;
  RETURN v_comment;
END;
$$;


-- edit_comment: the author corrects a message within 5 minutes of writing
-- it; the earlier text is kept in the log (FR-COM-04). Amendments are
-- append-only and cannot be edited.
CREATE PROCEDURE edit_comment(p_comment_id bigint, p_body text)
LANGUAGE plpgsql AS $$
DECLARE
  v_comment comment%ROWTYPE;
  v_body    text;
BEGIN
  v_comment := lock_own_recent_comment(p_comment_id, 'edited');
  IF v_comment.thread NOT IN ('PRIVATE', 'INTERNAL') THEN
    RAISE EXCEPTION 'Amendments cannot be changed' USING ERRCODE = '55000';
  END IF;
  v_body := check_message_body(p_body);
  IF v_body = v_comment.body THEN
    RETURN;
  END IF;

  UPDATE comment m SET body = v_body, edited_at = now() WHERE m.comment_id = p_comment_id;

  PERFORM log_action('COMMENTED', v_comment.complaint_id,
                     jsonb_build_object('comment_id', p_comment_id, 'edited', true,
                                        'previous_body', v_comment.body));
END;
$$;


-- add_comment_attachment: a file on the caller's own message, amendment or
-- worker note, added in the 5 minutes after writing it (in practice, in the
-- same request). The API has checked the file as for complaints; limits are
-- in trg_attachment_limit.
CREATE FUNCTION add_comment_attachment(
  p_comment_id       bigint,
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
  v_comment comment%ROWTYPE;
  v_id      bigint;
BEGIN
  v_comment := lock_own_recent_comment(p_comment_id, 'given files');

  INSERT INTO attachment (institution_id, complaint_id, comment_id, uploader_id, kind, file_name, mime_type,
                          size_bytes, duration_seconds, storage_key, sha256)
  VALUES (v_comment.institution_id, v_comment.complaint_id, p_comment_id, app_user_id(), p_kind,
          btrim(p_file_name), p_mime_type, p_size_bytes, p_duration_seconds, p_storage_key, p_sha256)
  RETURNING attachment_id INTO v_id;
  RETURN v_id;
END;
$$;


-- complaint_thread: the messages, internal notes and amendments of a
-- complaint, oldest first, for anyone who may work on it. Row-level
-- security hides internal notes from the complainant (FR-COM-02). On an
-- anonymous complaint, Management and Workers see the complainant as
-- "Complainant" (FR-COM-05, BR-07).
CREATE FUNCTION complaint_thread(p_complaint_id bigint)
RETURNS TABLE (
  comment_id  bigint,
  thread      comment_thread,
  body        text,
  created_at  timestamptz,
  edited_at   timestamptz,
  author_name text,
  author_role user_role,
  is_mine     boolean,
  can_edit    boolean
)
LANGUAGE plpgsql STABLE AS $$
BEGIN
  IF NOT can_access_complaint(p_complaint_id) THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;

  RETURN QUERY
  SELECT m.comment_id, m.thread, m.body, m.created_at, m.edited_at,
         CASE WHEN m.author_id = c.complainant_id AND c.is_anonymous AND app_role() IN ('MANAGEMENT', 'WORKER')
              THEN 'Complainant'
              ELSE a.full_name
         END,
         a.role,
         m.author_id = app_user_id(),
         m.author_id = app_user_id() AND m.thread IN ('PRIVATE', 'INTERNAL')
           AND m.created_at > now() - interval '5 minutes'
  FROM comment m
  JOIN complaint c ON c.complaint_id = m.complaint_id
  LEFT JOIN LATERAL user_label(m.author_id) a ON true
  WHERE m.complaint_id = p_complaint_id AND m.thread <> 'PUBLIC' AND NOT m.is_hidden
  ORDER BY m.created_at, m.comment_id;
END;
$$;
