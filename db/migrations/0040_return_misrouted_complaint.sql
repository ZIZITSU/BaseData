CREATE OR REPLACE FUNCTION can_transition(p_from complaint_status, p_to complaint_status) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT (p_from, p_to) IN (
    ('SUBMITTED',             'UNDER_REVIEW'),
    ('SUBMITTED',             'WITHDRAWN'),
    ('UNDER_REVIEW',          'APPROVED'),
    ('UNDER_REVIEW',          'DISCARDED'),
    ('UNDER_REVIEW',          'SUBMITTED'),              -- claim released
    ('APPROVED',              'ASSIGNED'),
    ('APPROVED',              'SUBMITTED'),              -- returned for rerouting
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

ALTER TYPE action_type ADD VALUE 'ROUTING_RETURNED';

CREATE PROCEDURE return_misrouted_complaint(p_complaint_id bigint, p_reason text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_reason text;
BEGIN
  PERFORM require_role('MANAGEMENT');
  v_complaint := lock_accessible_complaint(p_complaint_id);
  IF v_complaint.complainant_id = app_user_id() OR v_complaint.status <> 'APPROVED' THEN
    RAISE EXCEPTION 'Only an approved, unassigned complaint can be sent back'
      USING ERRCODE = '55000';
  END IF;
  v_reason := check_status_note(p_reason, true, 'Explain why the complaint should be rerouted');

  UPDATE complaint SET status = 'SUBMITTED', department_id = NULL,
    responsible_user_id = NULL, claimed_by_id = NULL, claimed_at = NULL,
    is_no_capacity = false, is_awaiting_complainant = false,
    resolution_due_at = NULL, sla_started_at = now(),
    review_due_at = compute_due_at(institution_id, category_id, priority, now(), 'REVIEW'),
    escalation_level = 0, sla_warned_at = NULL, escalated_at = NULL
  WHERE complaint_id = p_complaint_id;

  PERFORM log_action('ROUTING_RETURNED', p_complaint_id,
    jsonb_build_object('reason', v_reason, 'previous_department_id', v_complaint.department_id),
    'APPROVED', 'SUBMITTED');
END;
$$;
REVOKE EXECUTE ON PROCEDURE return_misrouted_complaint(bigint, text) FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE return_misrouted_complaint(bigint, text) TO clearissue_app;
