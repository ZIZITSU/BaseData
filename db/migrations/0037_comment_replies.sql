-- Threaded public comments (S4-01 follow-up; FR-PUB-05): a public comment
-- may answer another public comment of the same complaint.
--
--   comment.parent_comment_id   the comment this one replies to, or NULL
--   add_public_comment          now takes the comment it replies to
--   public_comments             now returns parent_comment_id


ALTER TABLE comment ADD COLUMN parent_comment_id bigint;
-- Tenant-composite, like every other reference (uq_comment_institution, 0031).
ALTER TABLE comment ADD CONSTRAINT fk_comment_parent FOREIGN KEY (institution_id, parent_comment_id)
  REFERENCES comment (institution_id, comment_id);
-- Only public comments are threaded; a comment cannot answer itself.
ALTER TABLE comment ADD CONSTRAINT ck_comment_parent CHECK (
  parent_comment_id IS NULL OR (thread = 'PUBLIC' AND parent_comment_id <> comment_id)
);


-- add_public_comment: a comment on a feed complaint, or a reply to one of
-- its visible public comments (FR-PUB-05). The complainant hears of it
-- (trg_notify). Replaces the two-argument version of 0031.
DROP FUNCTION add_public_comment(bigint, text);
CREATE FUNCTION add_public_comment(p_complaint_id bigint, p_body text, p_parent_comment_id bigint DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_body      text := btrim(coalesce(p_body, ''));
  v_id        bigint;
BEGIN
  PERFORM require_role('COMPLAINANT', 'AUTHORITY', 'MANAGEMENT', 'WORKER', 'INSTITUTION_ADMIN');
  v_complaint := lock_feed_complaint(p_complaint_id);
  IF char_length(v_body) NOT BETWEEN 1 AND 1000 THEN
    RAISE EXCEPTION 'Write your comment in 1–1,000 characters' USING ERRCODE = '22023', COLUMN = 'body';
  END IF;
  -- A reply answers a visible public comment of the same complaint.
  IF p_parent_comment_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM comment m
    WHERE m.comment_id = p_parent_comment_id AND m.complaint_id = p_complaint_id
      AND m.thread = 'PUBLIC' AND NOT m.is_hidden
  ) THEN
    RAISE EXCEPTION 'The comment you are replying to is not available' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body, parent_comment_id)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), 'PUBLIC', v_body, p_parent_comment_id)
  RETURNING comment_id INTO v_id;
  PERFORM log_action('COMMENTED', p_complaint_id,
                     jsonb_strip_nulls(jsonb_build_object('comment_id', v_id, 'thread', 'PUBLIC',
                                                          'parent_comment_id', p_parent_comment_id)));
  RETURN v_id;
END;
$$;
GRANT EXECUTE ON FUNCTION add_public_comment(bigint, text, bigint) TO clearissue_app;


-- public_comments: as in 0031, with the comment each one replies to. A reply
-- to a hidden comment stays visible; the screen shows it at the top level.
DROP FUNCTION public_comments(bigint);
CREATE FUNCTION public_comments(p_complaint_id bigint)
RETURNS TABLE (comment_id bigint, parent_comment_id bigint, body text, created_at timestamptz, author_name text,
               is_complainant boolean, is_mine boolean, is_hidden boolean, hidden_reason varchar)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  SELECT * INTO v_complaint FROM complaint c
  WHERE c.complaint_id = p_complaint_id AND c.institution_id = app_institution_id()
    AND in_public_feed(c.visibility, c.status, c.category_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  RETURN QUERY
  SELECT m.comment_id, m.parent_comment_id, m.body, m.created_at,
         CASE WHEN m.author_id = v_complaint.complainant_id AND v_complaint.is_anonymous THEN 'Anonymous'
              ELSE u.full_name::text END,
         m.author_id = v_complaint.complainant_id,
         m.author_id = app_user_id(),
         m.is_hidden,
         CASE WHEN app_role() = 'AUTHORITY' THEN m.hidden_reason END
  FROM comment m JOIN app_user u ON u.user_id = m.author_id
  WHERE m.complaint_id = p_complaint_id AND m.thread = 'PUBLIC'
    AND (NOT m.is_hidden OR app_role() = 'AUTHORITY')
  ORDER BY m.created_at, m.comment_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public_comments(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public_comments(bigint) TO clearissue_app;
