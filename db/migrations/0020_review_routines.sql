-- 0020: reviewing complaints (S2-01, S2-02; FR-REV-01…04/06/07, BR-03,
-- BR-11, SRS 7.5.1, UC-10).


-- release_expired_claims: a claim not acted on within 4 working hours goes
-- back to the queue (FR-REV-02): UNDER_REVIEW → SUBMITTED, logged as a
-- SYSTEM action. Walks the expired claims with a cursor, skipping any row
-- another transaction holds. The API runs it before showing the queue and
-- before each claim; a scheduled job can run it too.
-- SECURITY DEFINER: it acts for the system, on every institution.
CREATE PROCEDURE release_expired_claims()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT c.complaint_id, c.institution_id, c.claimed_by_id
    FROM complaint c
    WHERE c.status = 'UNDER_REVIEW'
      AND add_working_hours(c.institution_id, c.claimed_at, 4) <= now()
    FOR UPDATE SKIP LOCKED
  LOOP
    UPDATE complaint c SET status = 'SUBMITTED', claimed_by_id = NULL, claimed_at = NULL
    WHERE c.complaint_id = r.complaint_id;

    INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type,
                            prev_status, new_status, details)
    VALUES (r.institution_id, r.complaint_id, NULL, 'SYSTEM', 'STATUS_CHANGED', 'UNDER_REVIEW', 'SUBMITTED',
            jsonb_build_object('reason', 'claim expired', 'released_from', r.claimed_by_id));
  END LOOP;
END;
$$;

REVOKE EXECUTE ON PROCEDURE release_expired_claims() FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE release_expired_claims() TO clearissue_app;


-- claim_complaint: the reviewer takes a complaint from the queue: it
-- becomes UNDER_REVIEW and locked to them (FR-REV-02). Sensitive
-- complaints are only for designated reviewers (FR-REV-07: others get "not
-- found"). Claiming again your own claim does nothing.
CREATE PROCEDURE claim_complaint(p_complaint_id bigint)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  PERFORM require_role('AUTHORITY');
  CALL release_expired_claims();
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot review your own complaint' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.status = 'UNDER_REVIEW' AND v_complaint.claimed_by_id = app_user_id() THEN
    RETURN;
  END IF;
  IF v_complaint.status = 'UNDER_REVIEW' THEN
    RAISE EXCEPTION 'Another reviewer is already reviewing this complaint' USING ERRCODE = '55000';
  END IF;
  IF v_complaint.status <> 'SUBMITTED' THEN
    RAISE EXCEPTION 'This complaint is no longer waiting for review' USING ERRCODE = '55000';
  END IF;

  UPDATE complaint c SET status = 'UNDER_REVIEW', claimed_by_id = app_user_id(), claimed_at = now()
  WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('CLAIMED', p_complaint_id, '{}', 'SUBMITTED', 'UNDER_REVIEW');
END;
$$;


-- lock_claimed_complaint: the complaint, locked for change, which the
-- caller must have claimed (FR-REV-02: others cannot act on it).
CREATE FUNCTION lock_claimed_complaint(p_complaint_id bigint) RETURNS complaint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  PERFORM require_role('AUTHORITY');
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot review your own complaint' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.status <> 'UNDER_REVIEW' THEN
    RAISE EXCEPTION 'Claim this complaint before reviewing it' USING ERRCODE = '55000';
  END IF;
  IF v_complaint.claimed_by_id <> app_user_id() THEN
    RAISE EXCEPTION 'Another reviewer is reviewing this complaint' USING ERRCODE = '55000';
  END IF;
  RETURN v_complaint;
END;
$$;


-- release_claim: the reviewer hands a claimed complaint back to the queue.
CREATE PROCEDURE release_claim(p_complaint_id bigint)
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM lock_claimed_complaint(p_complaint_id);

  UPDATE complaint c SET status = 'SUBMITTED', claimed_by_id = NULL, claimed_at = NULL
  WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('STATUS_CHANGED', p_complaint_id, '{"reason": "released by reviewer"}',
                     'UNDER_REVIEW', 'SUBMITTED');
END;
$$;


-- review_complaint: the reviewer's decision on a claimed complaint
-- (FR-REV-03/04, SRS 7.5.1). Records it in review_decision and the log.
--   DISCARDED: needs a reason code, and a note for OTHER (BR-03).
--   APPROVED: optionally corrects category, department and priority (any
--     priority: this is the first classification; BR-12 governs later
--     changes). The department defaults to the category's default
--     department, must be active and must have an active Management user;
--     the one with the fewest open complaints becomes responsible (BR-08).
--     Only a sensitive-case reviewer may move a complaint into a sensitive
--     category (FR-REV-07); trg_new_complaint then makes it private.
--     Then FR-ASG-02/05: with no eligible worker the complaint is flagged
--     "Unassigned: no capacity"; if the department assigns automatically,
--     the suggested worker gets it at once.
-- The resolution deadline is set by compute_due_at in S3-02.
CREATE PROCEDURE review_complaint(
  p_complaint_id  bigint,
  p_decision      review_outcome,
  p_category_id   bigint             DEFAULT NULL,
  p_department_id bigint             DEFAULT NULL,
  p_priority      complaint_priority DEFAULT NULL,
  p_reason_code   discard_reason     DEFAULT NULL,
  p_note          text               DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint  complaint%ROWTYPE;
  v_note       text := NULLIF(btrim(p_note), '');
  v_category   category%ROWTYPE;
  v_department department%ROWTYPE;
  v_priority   complaint_priority;
  v_manager    bigint;
  v_worker     bigint;
BEGIN
  v_complaint := lock_claimed_complaint(p_complaint_id);

  IF char_length(v_note) > 500 THEN
    RAISE EXCEPTION 'The note can be at most 500 characters' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;

  IF p_decision = 'DISCARDED' THEN
    IF p_reason_code IS NULL THEN
      RAISE EXCEPTION 'Choose a reason for discarding' USING ERRCODE = '22023', COLUMN = 'reason_code';
    END IF;
    IF p_reason_code = 'OTHER' AND v_note IS NULL THEN
      RAISE EXCEPTION 'Please explain the reason' USING ERRCODE = '22023', COLUMN = 'note';
    END IF;

    UPDATE complaint c SET status = 'DISCARDED' WHERE c.complaint_id = p_complaint_id;
    INSERT INTO review_decision (institution_id, complaint_id, reviewer_id, decision, reason_code, note)
    VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), 'DISCARDED', p_reason_code, v_note);
    PERFORM log_action('DISCARDED', p_complaint_id,
                       jsonb_strip_nulls(jsonb_build_object('reason_code', p_reason_code, 'note', v_note)),
                       'UNDER_REVIEW', 'DISCARDED');
    RETURN;
  END IF;

  IF p_decision IS DISTINCT FROM 'APPROVED' THEN
    RAISE EXCEPTION 'Choose approve or discard' USING ERRCODE = '22023', COLUMN = 'decision';
  END IF;

  SELECT cat.* INTO v_category FROM category cat
  WHERE cat.category_id = coalesce(p_category_id, v_complaint.category_id) AND cat.is_active;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Choose an active category' USING ERRCODE = '22023', COLUMN = 'category_id';
  END IF;
  IF v_category.is_sensitive
     AND NOT (SELECT u.is_sensitive_reviewer FROM app_user u WHERE u.user_id = app_user_id()) THEN
    RAISE EXCEPTION 'Only a sensitive-case reviewer can move a complaint into a sensitive category'
      USING ERRCODE = '22023', COLUMN = 'category_id';
  END IF;

  SELECT d.* INTO v_department FROM department d
  WHERE d.department_id = coalesce(p_department_id, v_category.default_department_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Choose the department that will handle this complaint'
      USING ERRCODE = '22023', COLUMN = 'department_id';
  END IF;
  IF NOT v_department.is_active THEN
    RAISE EXCEPTION '% is not active', v_department.name USING ERRCODE = '22023', COLUMN = 'department_id';
  END IF;

  SELECT u.user_id INTO v_manager
  FROM app_user u
  WHERE u.department_id = v_department.department_id AND u.role = 'MANAGEMENT' AND u.status = 'ACTIVE'
  ORDER BY (SELECT count(*) FROM complaint c
            WHERE c.responsible_user_id = u.user_id AND c.status NOT IN ('RESOLVED', 'CLOSED')),
           u.user_id
  LIMIT 1;
  IF v_manager IS NULL THEN
    RAISE EXCEPTION '% has no active Management user yet, so it cannot take complaints', v_department.name
      USING ERRCODE = '22023', COLUMN = 'department_id';
  END IF;

  v_priority := coalesce(p_priority, v_complaint.priority);

  UPDATE complaint c
  SET status = 'APPROVED', category_id = v_category.category_id, department_id = v_department.department_id,
      priority = v_priority, responsible_user_id = v_manager
  WHERE c.complaint_id = p_complaint_id;

  INSERT INTO review_decision (institution_id, complaint_id, reviewer_id, decision, note)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), 'APPROVED', v_note);

  PERFORM log_action('APPROVED', p_complaint_id,
                     jsonb_strip_nulls(jsonb_build_object(
                       'department_id', v_department.department_id,
                       'responsible_user_id', v_manager,
                       'category_id', v_category.category_id,
                       'previous_category_id', NULLIF(v_complaint.category_id, v_category.category_id),
                       'priority', v_priority,
                       'previous_priority', NULLIF(v_complaint.priority, v_priority),
                       'note', v_note)),
                     'UNDER_REVIEW', 'APPROVED');

  v_worker := suggest_worker(p_complaint_id);
  IF v_worker IS NULL THEN
    UPDATE complaint c SET is_no_capacity = true WHERE c.complaint_id = p_complaint_id;
  ELSIF v_department.auto_assign THEN
    CALL assign_work_order(p_complaint_id, v_worker, v_complaint.title);
  END IF;
END;
$$;


-- make_complaint_private: a reviewer turns a public complaint private, for
-- example when it names individuals or holds personal data (FR-REV-06).
-- The reason is logged. (It never goes the other way: only the
-- complainant chooses to make a complaint public.)
CREATE PROCEDURE make_complaint_private(p_complaint_id bigint, p_reason text)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_reason    text := btrim(coalesce(p_reason, ''));
BEGIN
  PERFORM require_role('AUTHORITY');
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF v_complaint.visibility = 'PRIVATE' THEN
    RAISE EXCEPTION 'This complaint is already private' USING ERRCODE = '55000';
  END IF;
  IF char_length(v_reason) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Please give the reason, in at most 500 characters' USING ERRCODE = '22023', COLUMN = 'reason';
  END IF;

  UPDATE complaint c SET visibility = 'PRIVATE' WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('VISIBILITY_CHANGED', p_complaint_id,
                     jsonb_build_object('from', 'PUBLIC', 'to', 'PRIVATE', 'reason', v_reason));
END;
$$;
