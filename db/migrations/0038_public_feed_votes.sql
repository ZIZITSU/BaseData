ALTER TABLE upvote ADD COLUMN direction smallint NOT NULL DEFAULT 1
  CONSTRAINT ck_upvote_direction CHECK (direction IN (-1, 0, 1));

-- Existing upvotes stay readable. Hidden votes are visible only to their voter
-- here. The aggregate for privileged viewers is exposed through the feed.
DROP POLICY p_upvote_tenant ON upvote;
CREATE POLICY p_upvote_read ON upvote FOR SELECT
  USING (institution_id = app_institution_id() AND (direction = 1 OR user_id = app_user_id()));
CREATE POLICY p_upvote_insert ON upvote FOR INSERT
  WITH CHECK (institution_id = app_institution_id() AND user_id = app_user_id() AND direction = 1);
REVOKE UPDATE ON upvote FROM clearissue_app;

-- Apply vote deltas to the cached public count. Concurrent changes on
-- different votes for the same complaint increment the same row safely.
CREATE OR REPLACE FUNCTION upvote_count() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE complaint c
  SET upvote_count = c.upvote_count + delta.amount
  FROM (
    SELECT complaint_id, count(*)::integer AS amount
    FROM new_upvotes WHERE direction = 1 GROUP BY complaint_id
  ) delta
  WHERE c.complaint_id = delta.complaint_id;
  RETURN NULL;
END;
$$;

CREATE FUNCTION update_upvote_count() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE complaint c
  SET upvote_count = c.upvote_count + delta.amount
  FROM (
    SELECT n.complaint_id,
           sum((n.direction = 1)::integer - (o.direction = 1)::integer)::integer AS amount
    FROM new_votes n JOIN old_votes o USING (complaint_id, user_id)
    GROUP BY n.complaint_id
  ) delta
  WHERE c.complaint_id = delta.complaint_id AND delta.amount <> 0;
  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION update_upvote_count() FROM PUBLIC;
CREATE TRIGGER trg_update_upvote_count AFTER UPDATE ON upvote
  REFERENCING OLD TABLE AS old_votes NEW TABLE AS new_votes
  FOR EACH STATEMENT EXECUTE FUNCTION update_upvote_count();

CREATE PROCEDURE set_complaint_vote(p_complaint_id bigint, p_direction integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  PERFORM require_role('COMPLAINANT', 'AUTHORITY', 'MANAGEMENT', 'WORKER', 'INSTITUTION_ADMIN');
  IF p_direction IS NULL OR p_direction NOT IN (-1, 0, 1) THEN
    RAISE EXCEPTION 'Invalid vote direction' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_complaint FROM complaint c
  WHERE c.complaint_id = p_complaint_id AND c.institution_id = app_institution_id()
    AND in_public_feed(c.visibility, c.status, c.category_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot vote on your own complaint' USING ERRCODE = '55000';
  END IF;

  INSERT INTO upvote (institution_id, complaint_id, user_id, direction)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), p_direction)
  ON CONFLICT (complaint_id, user_id) DO UPDATE SET direction = EXCLUDED.direction
  WHERE upvote.direction <> EXCLUDED.direction;
  IF FOUND AND p_direction = 1 THEN
    PERFORM log_action('UPVOTED', p_complaint_id);
  END IF;
END;
$$;
REVOKE EXECUTE ON PROCEDURE set_complaint_vote(bigint, integer) FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE set_complaint_vote(bigint, integer) TO clearissue_app;

CREATE FUNCTION public_downvote_count(p_complaint_id bigint) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT (SELECT count(*) FROM upvote v WHERE v.complaint_id = c.complaint_id AND v.direction = -1)
  FROM complaint c
  WHERE c.complaint_id = p_complaint_id AND c.institution_id = app_institution_id()
    AND in_public_feed(c.visibility, c.status, c.category_id)
    AND (c.complainant_id = app_user_id() OR app_role() = 'INSTITUTION_ADMIN')
$$;
REVOKE EXECUTE ON FUNCTION public_downvote_count(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public_downvote_count(bigint) TO clearissue_app;

CREATE OR REPLACE VIEW v_public_feed WITH (security_invoker = true) AS
SELECT c.complaint_id,
       c.public_ref,
       c.title,
       c.description,
       c.location,
       c.status,
       CASE WHEN c.status = 'APPROVED' THEN 'PENDING'
            WHEN c.status IN ('RESOLVED', 'CLOSED') THEN 'RESOLVED'
            ELSE 'IN_PROGRESS' END AS display_status,
       c.category_id,
       CASE WHEN parent.name IS NULL THEN cat.name::text ELSE parent.name || ' › ' || cat.name END AS category_name,
       d.name AS department_name,
       c.is_anonymous,
       public_author_name(c.complaint_id) AS author_name,
       c.complainant_id = app_user_id() AS is_mine,
       c.upvote_count,
       EXISTS (SELECT 1 FROM upvote v WHERE v.complaint_id = c.complaint_id AND v.user_id = app_user_id() AND v.direction = 1) AS has_upvoted,
       c.upvote_count >= i.upvote_threshold AS is_trending,
       (SELECT count(*) FROM comment m WHERE m.complaint_id = c.complaint_id AND m.thread = 'PUBLIC' AND NOT m.is_hidden)
         AS comment_count,
       (SELECT min(a.attachment_id) FROM attachment a
        WHERE a.complaint_id = c.complaint_id AND a.comment_id IS NULL AND a.kind = 'IMAGE') AS image_id,
       c.created_at,
       EXISTS (SELECT 1 FROM upvote v WHERE v.complaint_id = c.complaint_id
               AND v.user_id = app_user_id() AND v.direction = -1) AS has_downvoted,
       public_downvote_count(c.complaint_id) AS downvote_count
FROM complaint c
JOIN institution i ON i.institution_id = c.institution_id
JOIN category cat ON cat.category_id = c.category_id
LEFT JOIN category parent ON parent.category_id = cat.parent_id
LEFT JOIN department d ON d.department_id = c.department_id
WHERE c.institution_id = app_institution_id()
  AND c.visibility = 'PUBLIC' AND is_public_status(c.status)
  AND c.category_id NOT IN (SELECT sensitive_category_ids());
