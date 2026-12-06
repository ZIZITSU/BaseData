-- The public transparency feed (S4-01; FR-PUB-01..08, BR-07).
--
--   v_public_feed           the institution's public, verified, non-sensitive
--                           complaints as feed cards
--   upvote_complaint        "me too", once, never on your own (FR-PUB-04)
--   trg_upvote_count        keeps complaint.upvote_count in step
--   add_public_comment      1–1,000 characters (FR-PUB-05)
--   report_abuse            a member reports a complaint or a comment
--   resolve_abuse_report    the Complaint Authority hides the comment, makes
--                           the complaint private, or dismisses the report,
--                           always with a reason (FR-PUB-06)
--   public_timeline         status changes with time and responsible unit
--                           (FR-PUB-02)


-- FR-PUB-04: complaints with this many upvotes are highlighted to the
-- Complaint Authority and Management.
ALTER TABLE institution ADD COLUMN upvote_threshold integer NOT NULL DEFAULT 10
  CONSTRAINT ck_institution_upvote_threshold CHECK (upvote_threshold BETWEEN 1 AND 10000);

-- A key for the tenant-composite reference from abuse_report.
ALTER TABLE comment ADD CONSTRAINT uq_comment_institution UNIQUE (institution_id, comment_id);

CREATE TYPE report_status AS ENUM ('OPEN', 'DISMISSED', 'ACTIONED');

CREATE TABLE abuse_report (
  report_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint        NOT NULL,
  complaint_id   bigint        NOT NULL,
  -- NULL: the report is about the complaint itself.
  comment_id     bigint,
  reporter_id    bigint        NOT NULL,
  reason         varchar(500)  NOT NULL,
  status         report_status NOT NULL DEFAULT 'OPEN',
  created_at     timestamptz   NOT NULL DEFAULT now(),
  resolved_by_id bigint,
  resolved_at    timestamptz,
  resolution_note varchar(500),

  CONSTRAINT fk_abuse_report_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_abuse_report_reporter FOREIGN KEY (institution_id, reporter_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_abuse_report_resolver FOREIGN KEY (institution_id, resolved_by_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_abuse_report_comment FOREIGN KEY (institution_id, comment_id)
    REFERENCES comment (institution_id, comment_id),
  CONSTRAINT ck_abuse_report_reason CHECK (char_length(btrim(reason)) BETWEEN 1 AND 500),
  CONSTRAINT ck_abuse_report_resolved CHECK (
    (status = 'OPEN') = (resolved_at IS NULL) AND (resolved_at IS NULL) = (resolved_by_id IS NULL)
  )
);
-- One report per member per complaint or comment (a rule, so a unique index).
CREATE UNIQUE INDEX uq_abuse_report_once ON abuse_report (reporter_id, complaint_id, coalesce(comment_id, 0));

-- Reporters see their own reports; the Complaint Authority sees all of the
-- institution's. Rows are written by the routines below.
GRANT SELECT, INSERT, UPDATE ON abuse_report TO clearissue_app;
ALTER TABLE abuse_report ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_abuse_report_scope ON abuse_report
  USING (institution_id = app_institution_id() AND (reporter_id = app_user_id() OR app_role() = 'AUTHORITY'))
  WITH CHECK (institution_id = app_institution_id());


-- in_public_feed: is this complaint in the institution's public feed?
-- (FR-PUB-01, FR-PUB-08). Row-level security lets members read exactly
-- these rows, but staff read more, so the feed asks explicitly.
CREATE FUNCTION in_public_feed(p_visibility complaint_visibility, p_status complaint_status, p_category_id bigint)
RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT p_visibility = 'PUBLIC' AND is_public_status(p_status)
         AND p_category_id NOT IN (SELECT sensitive_category_ids())
$$;
GRANT EXECUTE ON FUNCTION in_public_feed(complaint_visibility, complaint_status, bigint) TO clearissue_app;

-- lock_feed_complaint: a complaint of the feed, locked, or "not found".
CREATE FUNCTION lock_feed_complaint(p_complaint_id bigint) RETURNS complaint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  SELECT * INTO v_complaint FROM complaint c
  WHERE c.complaint_id = p_complaint_id AND in_public_feed(c.visibility, c.status, c.category_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  RETURN v_complaint;
END;
$$;

-- public_author_name: the complainant's name on a feed card, or NULL when
-- the complaint is anonymous (FR-PUB-03, BR-07). SECURITY DEFINER because
-- members cannot read other members' rows; it answers only for complaints
-- in the feed.
CREATE FUNCTION public_author_name(p_complaint_id bigint) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT u.full_name::text
  FROM complaint c JOIN app_user u ON u.user_id = c.complainant_id
  WHERE c.complaint_id = p_complaint_id AND c.institution_id = app_institution_id()
    AND NOT c.is_anonymous AND in_public_feed(c.visibility, c.status, c.category_id)
$$;
REVOKE EXECUTE ON FUNCTION public_author_name(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public_author_name(bigint) TO clearissue_app;


-- v_public_feed: one card per complaint of the feed (FR-PUB-02).
CREATE VIEW v_public_feed WITH (security_invoker = true) AS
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
       EXISTS (SELECT 1 FROM upvote v WHERE v.complaint_id = c.complaint_id AND v.user_id = app_user_id()) AS has_upvoted,
       c.upvote_count >= i.upvote_threshold AS is_trending,
       (SELECT count(*) FROM comment m WHERE m.complaint_id = c.complaint_id AND m.thread = 'PUBLIC' AND NOT m.is_hidden)
         AS comment_count,
       (SELECT min(a.attachment_id) FROM attachment a
        WHERE a.complaint_id = c.complaint_id AND a.comment_id IS NULL AND a.kind = 'IMAGE') AS image_id,
       c.created_at
FROM complaint c
JOIN institution i ON i.institution_id = c.institution_id
JOIN category cat ON cat.category_id = c.category_id
LEFT JOIN category parent ON parent.category_id = cat.parent_id
LEFT JOIN department d ON d.department_id = c.department_id
WHERE c.institution_id = app_institution_id()
  AND c.visibility = 'PUBLIC' AND is_public_status(c.status)
  AND c.category_id NOT IN (SELECT sensitive_category_ids());
GRANT SELECT ON v_public_feed TO clearissue_app;


-- upvote_complaint: "me too" (FR-PUB-04): once, and not on your own.
CREATE PROCEDURE upvote_complaint(p_complaint_id bigint)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  PERFORM require_role('COMPLAINANT', 'AUTHORITY', 'MANAGEMENT', 'WORKER', 'INSTITUTION_ADMIN');
  v_complaint := lock_feed_complaint(p_complaint_id);
  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot upvote your own complaint' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM upvote WHERE complaint_id = p_complaint_id AND user_id = app_user_id()) THEN
    RAISE EXCEPTION 'You have already upvoted this complaint' USING ERRCODE = '55000';
  END IF;

  INSERT INTO upvote (institution_id, complaint_id, user_id)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id());
  PERFORM log_action('UPVOTED', p_complaint_id);
END;
$$;
GRANT EXECUTE ON PROCEDURE upvote_complaint(bigint) TO clearissue_app;

-- trg_upvote_count: the count on the complaint follows the upvote rows.
-- Statement-level with a transition table: one UPDATE per statement, however
-- many upvotes it inserted (the bulk seed inserts thousands at once), and
-- the count is recounted, so it can never drift from the rows.
-- SECURITY DEFINER: the member who upvotes may not change the complaint.
CREATE FUNCTION upvote_count() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE complaint c
  SET upvote_count = (SELECT count(*) FROM upvote u WHERE u.complaint_id = c.complaint_id)
  WHERE c.complaint_id IN (SELECT complaint_id FROM new_upvotes);
  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION upvote_count() FROM PUBLIC;

CREATE TRIGGER trg_upvote_count AFTER INSERT ON upvote
  REFERENCING NEW TABLE AS new_upvotes
  FOR EACH STATEMENT EXECUTE FUNCTION upvote_count();


-- add_public_comment: a comment on a feed complaint (FR-PUB-05). The
-- complainant hears of it (trg_notify).
CREATE FUNCTION add_public_comment(p_complaint_id bigint, p_body text) RETURNS bigint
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

  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), 'PUBLIC', v_body)
  RETURNING comment_id INTO v_id;
  PERFORM log_action('COMMENTED', p_complaint_id, jsonb_build_object('comment_id', v_id, 'thread', 'PUBLIC'));
  RETURN v_id;
END;
$$;
GRANT EXECUTE ON FUNCTION add_public_comment(bigint, text) TO clearissue_app;


-- report_abuse: a member reports a feed complaint, or one of its public
-- comments, once (FR-PUB-05).
CREATE FUNCTION report_abuse(p_complaint_id bigint, p_comment_id bigint, p_reason text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_reason    text := btrim(coalesce(p_reason, ''));
  v_id        bigint;
BEGIN
  PERFORM require_role('COMPLAINANT', 'AUTHORITY', 'MANAGEMENT', 'WORKER', 'INSTITUTION_ADMIN');
  v_complaint := lock_feed_complaint(p_complaint_id);
  IF p_comment_id IS NOT NULL AND NOT EXISTS (
       SELECT 1 FROM comment m WHERE m.comment_id = p_comment_id AND m.complaint_id = p_complaint_id
         AND m.thread = 'PUBLIC' AND NOT m.is_hidden) THEN
    RAISE EXCEPTION 'Comment not found' USING ERRCODE = 'P0002';
  END IF;
  IF char_length(v_reason) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Please say what is wrong, in at most 500 characters' USING ERRCODE = '22023', COLUMN = 'reason';
  END IF;
  IF EXISTS (SELECT 1 FROM abuse_report r WHERE r.reporter_id = app_user_id() AND r.complaint_id = p_complaint_id
               AND r.comment_id IS NOT DISTINCT FROM p_comment_id) THEN
    RAISE EXCEPTION 'You have already reported this' USING ERRCODE = '55000';
  END IF;

  INSERT INTO abuse_report (institution_id, complaint_id, comment_id, reporter_id, reason)
  VALUES (v_complaint.institution_id, p_complaint_id, p_comment_id, app_user_id(), v_reason)
  RETURNING report_id INTO v_id;
  PERFORM log_action('REPORTED', p_complaint_id,
                     jsonb_strip_nulls(jsonb_build_object('report_id', v_id, 'comment_id', p_comment_id)));
  RETURN v_id;
END;
$$;
GRANT EXECUTE ON FUNCTION report_abuse(bigint, bigint, text) TO clearissue_app;


-- resolve_abuse_report: the Complaint Authority acts on a report
-- (FR-PUB-06), with a reason:
--   HIDE     the reported comment is hidden (kept, and logged as HIDDEN)
--   PRIVATE  the reported complaint leaves the feed (make_complaint_private)
--   DISMISS  nothing is wrong
-- Every other open report on the same comment or complaint is closed with
-- it, so the queue does not ask twice.
CREATE PROCEDURE resolve_abuse_report(p_report_id bigint, p_action text, p_note text)
LANGUAGE plpgsql AS $$
DECLARE
  v_report abuse_report%ROWTYPE;
  v_note   text := btrim(coalesce(p_note, ''));
BEGIN
  PERFORM require_role('AUTHORITY');
  SELECT * INTO v_report FROM abuse_report WHERE report_id = p_report_id FOR UPDATE;
  IF NOT FOUND OR NOT can_access_complaint(v_report.complaint_id) THEN
    RAISE EXCEPTION 'Report not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_report.status <> 'OPEN' THEN
    RAISE EXCEPTION 'This report has already been handled' USING ERRCODE = '55000';
  END IF;
  IF char_length(v_note) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Please give the reason, in at most 500 characters' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;

  CASE p_action
    WHEN 'HIDE' THEN
      IF v_report.comment_id IS NULL THEN
        RAISE EXCEPTION 'Only a comment can be hidden; make the complaint private instead'
          USING ERRCODE = '22023', COLUMN = 'action';
      END IF;
      UPDATE comment SET is_hidden = true, hidden_reason = v_note WHERE comment_id = v_report.comment_id;
      PERFORM log_action('HIDDEN', v_report.complaint_id,
                         jsonb_build_object('comment_id', v_report.comment_id, 'note', v_note));
    WHEN 'PRIVATE' THEN
      CALL make_complaint_private(v_report.complaint_id, v_note);
    WHEN 'DISMISS' THEN
      NULL;  -- the report is closed below; nothing else changes
    ELSE
      RAISE EXCEPTION 'Choose hide, make private or dismiss' USING ERRCODE = '22023', COLUMN = 'action';
  END CASE;

  UPDATE abuse_report
  SET status = CASE WHEN p_action = 'DISMISS' THEN 'DISMISSED' ELSE 'ACTIONED' END::report_status,
      resolved_by_id = app_user_id(), resolved_at = now(), resolution_note = v_note
  WHERE status = 'OPEN' AND complaint_id = v_report.complaint_id
    AND (report_id = p_report_id
         OR (p_action <> 'DISMISS' AND (p_action = 'PRIVATE' OR comment_id = v_report.comment_id)));
END;
$$;
GRANT EXECUTE ON PROCEDURE resolve_abuse_report(bigint, text, text) TO clearissue_app;


-- public_timeline: a feed complaint's status changes, with when and the
-- unit responsible now (FR-PUB-02). Nothing else of the log is public.
CREATE FUNCTION public_timeline(p_complaint_id bigint)
RETURNS TABLE (created_at timestamptz, new_status complaint_status)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = p_complaint_id
                   AND c.institution_id = app_institution_id()
                   AND in_public_feed(c.visibility, c.status, c.category_id)) THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  RETURN QUERY
  SELECT l.created_at, l.new_status FROM action_log l
  WHERE l.complaint_id = p_complaint_id AND l.new_status IS NOT NULL
    AND l.new_status IS DISTINCT FROM l.prev_status
    AND l.new_status <> 'UNDER_REVIEW'
  ORDER BY l.log_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public_timeline(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public_timeline(bigint) TO clearissue_app;


-- The staff list shows the upvote highlight too (FR-PUB-04): a new last
-- column, is_trending.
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
       sla_used_pct(c.complaint_id) AS sla_used_pct,
       c.upvote_count >= i.upvote_threshold AS is_trending
FROM v_complaint_in_scope c
JOIN institution i ON i.institution_id = c.institution_id
JOIN category cat ON cat.category_id = c.category_id
LEFT JOIN category parent ON parent.category_id = cat.parent_id
LEFT JOIN department d ON d.department_id = c.department_id
LEFT JOIN work_order w ON w.complaint_id = c.complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS')
LEFT JOIN LATERAL user_label(c.complainant_id) complainant ON true
LEFT JOIN LATERAL user_label(c.claimed_by_id) claimer ON true
LEFT JOIN LATERAL user_label(c.responsible_user_id) responsible ON true
LEFT JOIN LATERAL user_label(w.worker_id) assignee ON true;


-- public_comments: the public comments of a feed complaint with their
-- authors' names (FR-PUB-05). An anonymous complainant commenting on their
-- own complaint stays "Anonymous" (BR-07). Hidden comments are left out,
-- except for the Complaint Authority, who sees them marked with the reason
-- (FR-PUB-06, FR-AUD-08). SECURITY DEFINER because members cannot read
-- each other's names.
CREATE FUNCTION public_comments(p_complaint_id bigint)
RETURNS TABLE (comment_id bigint, body text, created_at timestamptz, author_name text,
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
  SELECT m.comment_id, m.body, m.created_at,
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
