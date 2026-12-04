-- 0024: the complaint lifecycle (S3-01; FR-SLA-01/03, FR-RES-01..04,
-- BR-04, BR-05, BR-09, BR-11, BR-12, SRS 4.1-4.3).


-- can_transition: is a move from one status to another allowed? The table
-- of SRS 4.2, plus two moves the reassignment rules need (architecture
-- decision 16): IN_PROGRESS -> ASSIGNED when Management reassigns work
-- already started, and a re-review going back to the queue
-- (DISCARDED -> SUBMITTED, decision 18) so that it can be claimed by a
-- different reviewer (BR-04).
CREATE FUNCTION can_transition(p_from complaint_status, p_to complaint_status) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT (p_from, p_to) IN (
    ('SUBMITTED',             'UNDER_REVIEW'),
    ('SUBMITTED',             'WITHDRAWN'),
    ('UNDER_REVIEW',          'APPROVED'),
    ('UNDER_REVIEW',          'DISCARDED'),
    ('UNDER_REVIEW',          'SUBMITTED'),              -- claim released
    ('APPROVED',              'ASSIGNED'),
    ('APPROVED',              'RESOLVED'),               -- resolved without field work
    ('ASSIGNED',              'IN_PROGRESS'),
    ('ASSIGNED',              'APPROVED'),               -- unassigned
    ('IN_PROGRESS',           'AWAITING_VERIFICATION'),
    ('IN_PROGRESS',           'ASSIGNED'),               -- reassigned
    ('AWAITING_VERIFICATION', 'RESOLVED'),               -- fix accepted
    ('AWAITING_VERIFICATION', 'IN_PROGRESS'),            -- fix rejected
    ('RESOLVED',              'CLOSED'),
    ('RESOLVED',              'APPROVED'),               -- reopened
    ('DISCARDED',             'SUBMITTED')               -- re-review requested
  )
$$;


-- trg_status_guard: no status change outside can_transition (FR-SLA-01),
-- whoever sends the UPDATE. A CLOSED complaint is read-only (FR-RES-04):
-- only its public-feed fields (visibility, upvotes, highlight) can change.
CREATE FUNCTION status_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status AND NOT can_transition(OLD.status, NEW.status) THEN
    RAISE EXCEPTION 'A complaint cannot move from % to %', OLD.status, NEW.status USING ERRCODE = '55000';
  END IF;
  IF OLD.status = 'CLOSED'
     AND (NEW.title, NEW.description, NEW.category_id, NEW.department_id, NEW.priority,
          NEW.responsible_user_id, NEW.location, NEW.resolution_summary)
         IS DISTINCT FROM
         (OLD.title, OLD.description, OLD.category_id, OLD.department_id, OLD.priority,
          OLD.responsible_user_id, OLD.location, OLD.resolution_summary) THEN
    RAISE EXCEPTION 'A closed complaint is read-only' USING ERRCODE = '55000';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_status_guard BEFORE UPDATE ON complaint
  FOR EACH ROW EXECUTE FUNCTION status_guard();


-- department_manager: the department's active Management user with the
-- fewest open complaints, who becomes responsible when nobody else is
-- (BR-08), e.g. after a reopen. NULL if the department has none.
-- SECURITY DEFINER: a complainant who reopens cannot see staff accounts.
CREATE FUNCTION department_manager(p_department_id bigint) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT u.user_id
  FROM app_user u
  WHERE u.department_id = p_department_id AND u.role = 'MANAGEMENT' AND u.status = 'ACTIVE'
  ORDER BY (SELECT count(*) FROM complaint c
            WHERE c.responsible_user_id = u.user_id AND c.status NOT IN ('RESOLVED', 'CLOSED')),
           u.user_id
  LIMIT 1
$$;

REVOKE EXECUTE ON FUNCTION department_manager(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION department_manager(bigint) TO clearissue_app;


-- check_status_note: a status note is at most 500 characters, and required
-- where the SRS says so (rejecting a fix, reopening, lowering priority;
-- SRS 8.1.4). Returns the trimmed note, or NULL.
CREATE FUNCTION check_status_note(p_note text, p_required boolean, p_message text DEFAULT 'Please add a note')
RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
  v_note text := NULLIF(btrim(p_note), '');
BEGIN
  IF v_note IS NULL AND p_required THEN
    RAISE EXCEPTION '%', p_message USING ERRCODE = '22023', COLUMN = 'note';
  END IF;
  IF char_length(v_note) > 500 THEN
    RAISE EXCEPTION 'Note exceeds maximum length of 500 characters' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;
  RETURN v_note;
END;
$$;


-- resolve_complaint: Management verifies the outcome (FR-RES-01, UC-14).
--   AWAITING_VERIFICATION, accepted: RESOLVED with a resolution summary.
--   AWAITING_VERIFICATION, rejected: back to IN_PROGRESS with a reason; the
--     worker's work order is reopened, so the same worker carries on, and
--     the reason is posted in the private thread for the worker to read.
--   APPROVED, accepted: RESOLVED without field work (e.g. an administrative
--     fix done by the office itself).
-- The manager cannot resolve a complaint they filed (BR-11).
CREATE PROCEDURE resolve_complaint(p_complaint_id bigint, p_accept boolean, p_note text)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_note      text;
  v_order     work_order%ROWTYPE;
BEGIN
  PERFORM require_role('MANAGEMENT');
  v_complaint := lock_accessible_complaint(p_complaint_id);
  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot resolve your own complaint' USING ERRCODE = '42501';
  END IF;

  IF p_accept THEN
    IF v_complaint.status NOT IN ('APPROVED', 'AWAITING_VERIFICATION') THEN
      RAISE EXCEPTION 'Only an approved complaint, or one whose fix is waiting for checking, can be resolved'
        USING ERRCODE = '55000';
    END IF;
    v_note := check_status_note(p_note, true, 'Please write a resolution summary');
    UPDATE complaint c
    SET status = 'RESOLVED', resolution_summary = v_note, resolved_at = now(), responsible_user_id = app_user_id()
    WHERE c.complaint_id = p_complaint_id;
    PERFORM log_action('RESOLVED', p_complaint_id, jsonb_build_object('summary', v_note),
                       v_complaint.status, 'RESOLVED');
    RETURN;
  END IF;

  IF v_complaint.status <> 'AWAITING_VERIFICATION' THEN
    RAISE EXCEPTION 'Only a fix waiting for checking can be rejected' USING ERRCODE = '55000';
  END IF;
  v_note := check_status_note(p_note, true, 'Please say why the fix is not accepted');

  SELECT w.* INTO v_order FROM work_order w
  WHERE w.complaint_id = p_complaint_id AND w.status = 'DONE'
  ORDER BY w.completed_at DESC, w.work_order_id DESC
  LIMIT 1;
  UPDATE work_order w SET status = 'IN_PROGRESS', completed_at = NULL
  WHERE w.work_order_id = v_order.work_order_id;
  UPDATE complaint c SET status = 'IN_PROGRESS', responsible_user_id = v_order.worker_id
  WHERE c.complaint_id = p_complaint_id;
  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
  VALUES (v_complaint.institution_id, p_complaint_id, app_user_id(), 'PRIVATE', 'Fix not accepted: ' || v_note);

  PERFORM log_action('STATUS_CHANGED', p_complaint_id,
                     jsonb_build_object('reason', v_note, 'work_order_id', v_order.work_order_id),
                     'AWAITING_VERIFICATION', 'IN_PROGRESS');
END;
$$;


-- confirm_resolution: the complainant confirms that the problem is solved
-- (FR-RES-02/04): RESOLVED -> CLOSED, after which it is read-only.
CREATE PROCEDURE confirm_resolution(p_complaint_id bigint)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  PERFORM require_role('COMPLAINANT');
  v_complaint := lock_accessible_complaint(p_complaint_id);
  IF v_complaint.status <> 'RESOLVED' THEN
    RAISE EXCEPTION 'Only a resolved complaint can be confirmed' USING ERRCODE = '55000';
  END IF;
  UPDATE complaint c SET status = 'CLOSED', closed_at = now() WHERE c.complaint_id = p_complaint_id;
  PERFORM log_action('CLOSED', p_complaint_id, '{"confirmed": true}', 'RESOLVED', 'CLOSED');
END;
$$;


-- reopen_complaint: the problem is not solved after all (FR-RES-03, BR-05).
-- The complainant may reopen within 7 days of resolution, at most twice;
-- Management of the department may also reopen. Either way a reason is
-- required. The complaint goes back to APPROVED, waiting for a worker, with
-- a Management user responsible (BR-08); the resolution SLA restarts
-- (trg_complaint_sla, S3-02).
CREATE PROCEDURE reopen_complaint(p_complaint_id bigint, p_reason text)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_reason    text;
  v_by_complainant boolean := app_role() = 'COMPLAINANT';
BEGIN
  PERFORM require_role('COMPLAINANT', 'MANAGEMENT');
  v_complaint := lock_accessible_complaint(p_complaint_id);
  IF v_complaint.status <> 'RESOLVED' THEN
    RAISE EXCEPTION 'Only a resolved complaint can be reopened' USING ERRCODE = '55000';
  END IF;
  IF v_by_complainant AND v_complaint.resolved_at < now() - interval '7 days' THEN
    RAISE EXCEPTION 'A complaint can be reopened only within 7 days of resolution. Please file a new complaint'
      USING ERRCODE = '55000';
  END IF;
  IF v_by_complainant AND v_complaint.reopen_count >= 2 THEN
    RAISE EXCEPTION 'This complaint has already been reopened twice. Please file a new complaint'
      USING ERRCODE = '55000';
  END IF;
  v_reason := check_status_note(p_reason, true, 'Please say why you are reopening');

  UPDATE complaint c
  SET status = 'APPROVED', resolved_at = NULL, resolution_summary = NULL, escalation_level = 0,
      reopen_count = c.reopen_count + CASE WHEN v_by_complainant THEN 1 ELSE 0 END,
      responsible_user_id = CASE WHEN v_by_complainant THEN department_manager(c.department_id)
                                 ELSE app_user_id() END
  WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('REOPENED', p_complaint_id, jsonb_build_object('reason', v_reason),
                     'RESOLVED', 'APPROVED');
END;
$$;


-- set_priority: change a complaint's priority (BR-12). Reviewers and
-- Management may raise it; only Management may lower it, with a note.
-- The live work order follows.
CREATE PROCEDURE set_priority(p_complaint_id bigint, p_priority complaint_priority, p_note text)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_note      text;
BEGIN
  PERFORM require_role('AUTHORITY', 'MANAGEMENT');
  v_complaint := lock_accessible_complaint(p_complaint_id);
  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot change the priority of your own complaint' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.status IN ('CLOSED', 'DISCARDED', 'WITHDRAWN') THEN
    RAISE EXCEPTION 'The priority of a finished complaint cannot change' USING ERRCODE = '55000';
  END IF;
  IF p_priority IS NULL OR p_priority = v_complaint.priority THEN
    RAISE EXCEPTION 'Choose a different priority' USING ERRCODE = '22023', COLUMN = 'priority';
  END IF;
  IF p_priority < v_complaint.priority AND app_role() <> 'MANAGEMENT' THEN
    RAISE EXCEPTION 'Only Management can lower a priority' USING ERRCODE = '42501';
  END IF;
  v_note := check_status_note(p_note, p_priority < v_complaint.priority,
                              'Please say why the priority is lowered');

  UPDATE complaint c SET priority = p_priority WHERE c.complaint_id = p_complaint_id;
  UPDATE work_order w SET priority = p_priority
  WHERE w.complaint_id = p_complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS');

  PERFORM log_action('PRIORITY_CHANGED', p_complaint_id,
                     jsonb_strip_nulls(jsonb_build_object('from', v_complaint.priority, 'to', p_priority,
                                                          'note', v_note)));
END;
$$;


-- request_re_review: the complainant asks for a discarded complaint to be
-- looked at again (BR-04): once, within 7 days of the discard. It goes back
-- to the queue; claim_complaint keeps the reviewer who discarded it away.
CREATE PROCEDURE request_re_review(p_complaint_id bigint, p_reason text)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint  complaint%ROWTYPE;
  v_reason     text;
  v_discarded  timestamptz;
BEGIN
  PERFORM require_role('COMPLAINANT');
  v_complaint := lock_accessible_complaint(p_complaint_id);
  IF v_complaint.status <> 'DISCARDED' THEN
    RAISE EXCEPTION 'Only a discarded complaint can be reviewed again' USING ERRCODE = '55000';
  END IF;
  IF EXISTS (SELECT 1 FROM action_log l
             WHERE l.complaint_id = p_complaint_id AND l.action_type = 'RE_REVIEW_REQUESTED') THEN
    RAISE EXCEPTION 'A complaint can be reviewed again only once' USING ERRCODE = '55000';
  END IF;
  SELECT max(r.decided_at) INTO v_discarded FROM review_decision r
  WHERE r.complaint_id = p_complaint_id AND r.decision = 'DISCARDED';
  IF v_discarded < now() - interval '7 days' THEN
    RAISE EXCEPTION 'A re-review can be requested only within 7 days of the discard' USING ERRCODE = '55000';
  END IF;
  v_reason := check_status_note(p_reason, false);

  UPDATE complaint c SET status = 'SUBMITTED', claimed_by_id = NULL, claimed_at = NULL
  WHERE c.complaint_id = p_complaint_id;
  PERFORM log_action('RE_REVIEW_REQUESTED', p_complaint_id,
                     jsonb_strip_nulls(jsonb_build_object('reason', v_reason)), 'DISCARDED', 'SUBMITTED');
END;
$$;


-- claim_complaint, now with BR-04: a reviewer who discarded a complaint
-- cannot take its re-review.
CREATE OR REPLACE PROCEDURE claim_complaint(p_complaint_id bigint)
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
  IF EXISTS (SELECT 1 FROM review_decision r
             WHERE r.complaint_id = p_complaint_id AND r.reviewer_id = app_user_id() AND r.decision = 'DISCARDED') THEN
    RAISE EXCEPTION 'You discarded this complaint, so a different reviewer must handle the re-review'
      USING ERRCODE = '55000';
  END IF;

  UPDATE complaint c SET status = 'UNDER_REVIEW', claimed_by_id = app_user_id(), claimed_at = now()
  WHERE c.complaint_id = p_complaint_id;
  PERFORM log_action('CLAIMED', p_complaint_id, '{}', 'SUBMITTED', 'UNDER_REVIEW');
END;
$$;


-- close_resolved_complaints: BR-09, a RESOLVED complaint closes by itself
-- 7 calendar days after resolution if the complainant does nothing. Walks
-- them with a cursor, skipping rows another transaction holds; logged as a
-- SYSTEM action. Run by the scheduled job (run_timers).
-- SECURITY DEFINER: it acts for the system, on every institution.
CREATE PROCEDURE close_resolved_complaints()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT c.complaint_id, c.institution_id
    FROM complaint c
    WHERE c.status = 'RESOLVED' AND c.resolved_at <= now() - interval '7 days'
    FOR UPDATE SKIP LOCKED
  LOOP
    UPDATE complaint c SET status = 'CLOSED', closed_at = now() WHERE c.complaint_id = r.complaint_id;
    INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type,
                            prev_status, new_status, details)
    VALUES (r.institution_id, r.complaint_id, NULL, 'SYSTEM', 'CLOSED', 'RESOLVED', 'CLOSED',
            '{"reason": "no response 7 days after resolution"}');
  END LOOP;
END;
$$;

REVOKE EXECUTE ON PROCEDURE close_resolved_complaints() FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE close_resolved_complaints() TO clearissue_app;


-- run_timers: everything that happens because time passed, called every
-- minute by the scheduler (backend/app/worker.py). Later items add their
-- timers here.
CREATE PROCEDURE run_timers()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  CALL release_expired_claims();
  CALL close_resolved_complaints();
END;
$$;

REVOKE EXECUTE ON PROCEDURE run_timers() FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE run_timers() TO clearissue_app;
