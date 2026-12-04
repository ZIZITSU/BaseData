-- 0025: SLA deadlines, the share of SLA time used, and escalation (S3-02;
-- FR-SLA-04/05/06, SRS 4.4, BR-12).
--
-- Each complaint has one SLA "phase" running at a time:
--   review      SUBMITTED, UNDER_REVIEW            deadline review_due_at
--   resolution  APPROVED .. AWAITING_VERIFICATION  deadline resolution_due_at
-- A phase starts at sla_started_at. Urgent priority and sensitive categories
-- count calendar hours; everything else counts the institution's working
-- hours (add_working_hours, 0018).

ALTER TABLE complaint
  ADD COLUMN sla_started_at timestamptz,   -- start of the running SLA phase
  ADD COLUMN sla_warned_at  timestamptz,   -- 75% warning sent in this phase
  ADD COLUMN escalated_at   timestamptz;   -- when escalation_level last rose


-- sla_uses_calendar: Urgent priority and sensitive categories (or
-- sub-categories of a sensitive one) use calendar hours (FR-SLA-04).
CREATE FUNCTION sla_uses_calendar(p_category_id bigint, p_priority complaint_priority) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT p_priority = 'URGENT'
         OR EXISTS (SELECT 1 FROM category cat
                    LEFT JOIN category parent ON parent.category_id = cat.parent_id
                    WHERE cat.category_id = p_category_id
                      AND (cat.is_sensitive OR coalesce(parent.is_sensitive, false)))
$$;


-- sla_hours: the allowed hours for a phase (p_kind 'REVIEW' or
-- 'RESOLUTION'), from the category's SLA policy, else its parent's, else
-- the SRS 4.4 defaults.
CREATE FUNCTION sla_hours(p_category_id bigint, p_priority complaint_priority, p_kind text) RETURNS integer
LANGUAGE sql STABLE AS $$
  SELECT coalesce(
    (SELECT CASE p_kind WHEN 'REVIEW' THEN p.review_hours ELSE p.resolution_hours END
     FROM category cat
     JOIN sla_policy p ON p.category_id IN (cat.category_id, cat.parent_id) AND p.priority = p_priority
     WHERE cat.category_id = p_category_id
     ORDER BY p.category_id = cat.category_id DESC
     LIMIT 1),
    CASE p_kind
      WHEN 'REVIEW' THEN CASE p_priority WHEN 'URGENT' THEN 2 WHEN 'HIGH' THEN 8 WHEN 'MEDIUM' THEN 16 ELSE 24 END
      ELSE CASE p_priority WHEN 'URGENT' THEN 24 WHEN 'HIGH' THEN 24 WHEN 'MEDIUM' THEN 56 ELSE 112 END
    END)
$$;


-- compute_due_at: the deadline of a phase that starts at p_start, skipping
-- non-working time unless the complaint uses calendar hours (FR-SLA-04).
CREATE FUNCTION compute_due_at(
  p_institution_id bigint,
  p_category_id    bigint,
  p_priority       complaint_priority,
  p_start          timestamptz,
  p_kind           text
) RETURNS timestamptz
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_hours integer := sla_hours(p_category_id, p_priority, p_kind);
BEGIN
  IF p_kind NOT IN ('REVIEW', 'RESOLUTION') THEN
    RAISE EXCEPTION 'Unknown SLA phase %', p_kind USING ERRCODE = '22023';
  END IF;
  IF sla_uses_calendar(p_category_id, p_priority) THEN
    RETURN p_start + make_interval(hours => v_hours);
  END IF;
  RETURN add_working_hours(p_institution_id, p_start, v_hours);
END;
$$;


-- working_hours_between: how many working hours of the institution's
-- calendar lie between two moments (the reverse of add_working_hours).
CREATE FUNCTION working_hours_between(p_institution_id bigint, p_from timestamptz, p_to timestamptz)
RETURNS numeric
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_calendar  jsonb;
  v_time_zone text;
  v_days      integer[];
  v_holidays  date[];
  v_day_start time;
  v_day_end   time;
  v_total     interval := interval '0';
  v_local     timestamp;
  v_end       timestamp;
  v_day       date;
  v_open      timestamp;
  v_close     timestamp;
BEGIN
  IF p_to <= p_from THEN
    RETURN 0;
  END IF;
  SELECT i.calendar INTO v_calendar FROM institution i WHERE i.institution_id = p_institution_id;
  v_time_zone := v_calendar ->> 'time_zone';
  v_days      := ARRAY(SELECT jsonb_array_elements_text(v_calendar -> 'working_days')::integer);
  v_holidays  := ARRAY(SELECT jsonb_array_elements_text(coalesce(v_calendar -> 'holidays', '[]'))::date);
  v_day_start := (v_calendar ->> 'day_start')::time;
  v_day_end   := (v_calendar ->> 'day_end')::time;

  v_local := p_from AT TIME ZONE v_time_zone;
  v_end   := p_to AT TIME ZONE v_time_zone;
  WHILE v_local::date <= v_end::date LOOP
    v_day := v_local::date;
    IF extract(DOW FROM v_day)::integer = ANY (v_days) AND NOT v_day = ANY (v_holidays) THEN
      v_open  := greatest(v_local, v_day + v_day_start);
      v_close := least(v_end, v_day + v_day_end);
      IF v_open < v_close THEN
        v_total := v_total + (v_close - v_open);
      END IF;
    END IF;
    v_local := (v_day + 1)::timestamp;
  END LOOP;
  RETURN extract(EPOCH FROM v_total) / 3600;
END;
$$;


-- sla_used_pct: the share of the running phase's SLA time used so far, in
-- percent (75 = warning, 100 = breach, 150 = level 2; SRS 4.4). NULL when
-- no SLA runs (not yet routed, or finished). Elapsed and allowed time are
-- counted on the same clock, so a priority change does not distort it.
CREATE FUNCTION sla_used_pct(p_complaint_id bigint) RETURNS numeric
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_c        complaint%ROWTYPE;
  v_due      timestamptz;
  v_calendar boolean;
  v_used     numeric;
  v_allowed  numeric;
BEGIN
  SELECT c.* INTO v_c FROM complaint c WHERE c.complaint_id = p_complaint_id;
  v_due := CASE
             WHEN v_c.status IN ('SUBMITTED', 'UNDER_REVIEW') THEN v_c.review_due_at
             WHEN v_c.status IN ('APPROVED', 'ASSIGNED', 'IN_PROGRESS', 'AWAITING_VERIFICATION')
               THEN v_c.resolution_due_at
           END;
  IF v_due IS NULL OR v_c.sla_started_at IS NULL THEN
    RETURN NULL;
  END IF;
  v_calendar := sla_uses_calendar(v_c.category_id, v_c.priority);
  IF v_calendar THEN
    v_used    := extract(EPOCH FROM now() - v_c.sla_started_at) / 3600;
    v_allowed := extract(EPOCH FROM v_due - v_c.sla_started_at) / 3600;
  ELSE
    v_used    := working_hours_between(v_c.institution_id, v_c.sla_started_at, now());
    v_allowed := working_hours_between(v_c.institution_id, v_c.sla_started_at, v_due);
  END IF;
  IF v_allowed <= 0 THEN
    RETURN 100;
  END IF;
  RETURN round(greatest(v_used, 0) * 100 / v_allowed, 1);
END;
$$;


-- trg_complaint_sla: sets the deadline whenever a phase starts:
--   a new complaint                     review deadline from created_at
--   approved (or reopened, RESOLVED ->
--   APPROVED)                           resolution deadline from now
--   a re-review (DISCARDED -> SUBMITTED) review deadline from now
-- A new phase also starts escalation afresh.
CREATE FUNCTION complaint_sla() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    NEW.sla_started_at := NEW.created_at;
    NEW.review_due_at := compute_due_at(NEW.institution_id, NEW.category_id, NEW.priority, NEW.created_at, 'REVIEW');
    RETURN NEW;
  END IF;
  IF NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;
  IF NEW.status = 'APPROVED' AND OLD.status IN ('UNDER_REVIEW', 'RESOLVED') THEN
    NEW.sla_started_at    := now();
    NEW.resolution_due_at := compute_due_at(NEW.institution_id, NEW.category_id, NEW.priority, now(), 'RESOLUTION');
  ELSIF NEW.status = 'SUBMITTED' AND OLD.status = 'DISCARDED' THEN
    NEW.sla_started_at := now();
    NEW.review_due_at  := compute_due_at(NEW.institution_id, NEW.category_id, NEW.priority, now(), 'REVIEW');
  ELSE
    RETURN NEW;
  END IF;
  NEW.escalation_level := 0;
  NEW.sla_warned_at    := NULL;
  NEW.escalated_at     := NULL;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_complaint_sla BEFORE INSERT OR UPDATE OF status ON complaint
  FOR EACH ROW EXECUTE FUNCTION complaint_sla();

-- Complaints filed before this migration get their review deadline now.
UPDATE complaint c
SET sla_started_at = c.created_at,
    review_due_at  = compute_due_at(c.institution_id, c.category_id, c.priority, c.created_at, 'REVIEW')
WHERE c.status IN ('SUBMITTED', 'UNDER_REVIEW');


-- escalate_overdue: the escalation ladder of SRS 4.4, for every complaint
-- whose SLA is running (FR-SLA-05/06). Walks them with a cursor:
--   75%   warning, once per phase                        SLA_WARNING
--   100%  level 1: priority one level up (max Urgent)    ESCALATED
--   150%, or still unassigned 4 working hours after
--   level 1                                              ESCALATED (level 2)
-- It never reassigns (FR-SLA-06). Logged as SYSTEM actions; the
-- notifications follow from the log entries (S3-04).
-- SECURITY DEFINER: it acts for the system, on every institution.
CREATE PROCEDURE escalate_overdue()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  r      record;
  v_pct  numeric;
  v_next complaint_priority;
  v_phase text;
BEGIN
  FOR r IN
    SELECT c.complaint_id, c.institution_id, c.status, c.priority, c.escalation_level, c.sla_warned_at,
           c.escalated_at
    FROM complaint c
    WHERE c.status IN ('SUBMITTED', 'UNDER_REVIEW', 'APPROVED', 'ASSIGNED', 'IN_PROGRESS', 'AWAITING_VERIFICATION')
      AND c.escalation_level < 2
    FOR UPDATE SKIP LOCKED
  LOOP
    v_pct := sla_used_pct(r.complaint_id);
    CONTINUE WHEN v_pct IS NULL;
    v_phase := CASE WHEN r.status IN ('SUBMITTED', 'UNDER_REVIEW') THEN 'review' ELSE 'resolution' END;

    IF r.escalation_level = 0 AND v_pct >= 100 THEN
      v_next := CASE r.priority WHEN 'LOW' THEN 'MEDIUM' WHEN 'MEDIUM' THEN 'HIGH' ELSE 'URGENT' END;
      UPDATE complaint c
      SET escalation_level = 1, escalated_at = now(), priority = v_next,
          sla_warned_at = coalesce(c.sla_warned_at, now())
      WHERE c.complaint_id = r.complaint_id;
      UPDATE work_order w SET priority = v_next
      WHERE w.complaint_id = r.complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS');
      INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type, details)
      VALUES (r.institution_id, r.complaint_id, NULL, 'SYSTEM', 'ESCALATED',
              jsonb_build_object('level', 1, 'phase', v_phase, 'used_pct', v_pct,
                                 'from', r.priority, 'to', v_next));

    ELSIF r.escalation_level = 1
          AND (v_pct >= 150
               OR (r.status = 'APPROVED' AND add_working_hours(r.institution_id, r.escalated_at, 4) <= now())) THEN
      UPDATE complaint c SET escalation_level = 2, escalated_at = now() WHERE c.complaint_id = r.complaint_id;
      INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type, details)
      VALUES (r.institution_id, r.complaint_id, NULL, 'SYSTEM', 'ESCALATED',
              jsonb_build_object('level', 2, 'phase', v_phase, 'used_pct', v_pct,
                                 'unassigned', r.status = 'APPROVED'));

    ELSIF r.escalation_level = 0 AND v_pct >= 75 AND r.sla_warned_at IS NULL THEN
      UPDATE complaint c SET sla_warned_at = now() WHERE c.complaint_id = r.complaint_id;
      INSERT INTO action_log (institution_id, complaint_id, actor_id, actor_role, action_type, details)
      VALUES (r.institution_id, r.complaint_id, NULL, 'SYSTEM', 'SLA_WARNING',
              jsonb_build_object('phase', v_phase, 'used_pct', v_pct));
    END IF;
  END LOOP;
END;
$$;

REVOKE EXECUTE ON PROCEDURE escalate_overdue() FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE escalate_overdue() TO clearissue_app;


-- run_timers now escalates too.
CREATE OR REPLACE PROCEDURE run_timers()
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  CALL release_expired_claims();
  CALL close_resolved_complaints();
  CALL escalate_overdue();
END;
$$;


-- escalated_complaints: level-2 escalations of the Institution Admin's
-- institution, for the admin dashboard (SRS 4.4). The admin cannot read
-- complaints otherwise (can_access_complaint), hence SECURITY DEFINER; it
-- returns no content beyond the title.
CREATE FUNCTION escalated_complaints()
RETURNS TABLE (complaint_id bigint, public_ref varchar, title varchar, department_name varchar,
               status complaint_status, priority complaint_priority, escalated_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM require_role('INSTITUTION_ADMIN');
  RETURN QUERY
  SELECT c.complaint_id, c.public_ref, c.title, d.name, c.status, c.priority, c.escalated_at
  FROM complaint c
  LEFT JOIN department d ON d.department_id = c.department_id
  WHERE c.institution_id = app_institution_id() AND c.escalation_level = 2
    AND c.status NOT IN ('RESOLVED', 'CLOSED', 'DISCARDED', 'WITHDRAWN')
  ORDER BY c.escalated_at;
END;
$$;

REVOKE EXECUTE ON FUNCTION escalated_complaints() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION escalated_complaints() TO clearissue_app;


-- v_complaint_overview gains the SLA state the screens colour (amber at
-- 75%, red when breached; ui-guidelines).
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
       sla_used_pct(c.complaint_id) AS sla_used_pct
FROM complaint c
JOIN category cat ON cat.category_id = c.category_id
LEFT JOIN category parent ON parent.category_id = cat.parent_id
LEFT JOIN department d ON d.department_id = c.department_id
LEFT JOIN work_order w ON w.complaint_id = c.complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS')
LEFT JOIN LATERAL user_label(c.complainant_id) complainant ON true
LEFT JOIN LATERAL user_label(c.claimed_by_id) claimer ON true
LEFT JOIN LATERAL user_label(c.responsible_user_id) responsible ON true
LEFT JOIN LATERAL user_label(w.worker_id) assignee ON true
WHERE can_access_complaint(c.complaint_id);
