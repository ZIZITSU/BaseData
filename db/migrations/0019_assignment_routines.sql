-- 0019: work assignment and field work (S2-03, S2-04; FR-ASG-01…06,
-- FR-SLA-02, BR-08, BR-10, BR-11, SRS 7.5.2, UC-12, UC-13).


-- BR-08 (FR-ASG-06): from APPROVED on, a complaint always has exactly one
-- responsible user: the assigned worker, or else the Management user who
-- last acted on it (on approval, the department's Management user with the
-- fewest open complaints, see review_complaint).
ALTER TABLE complaint ADD CONSTRAINT ck_complaint_responsible CHECK (
  status IN ('SUBMITTED', 'UNDER_REVIEW', 'DISCARDED', 'WITHDRAWN') OR responsible_user_id IS NOT NULL
);


-- worker_load: a worker's open work, weighted by priority (SRS 7.5.2):
-- Urgent 3, High 2, Medium 1, Low 1 per open or in-progress work order.
CREATE FUNCTION worker_load(p_worker_id bigint) RETURNS integer
LANGUAGE sql STABLE AS $$
  SELECT coalesce(sum(CASE w.priority WHEN 'URGENT' THEN 3 WHEN 'HIGH' THEN 2 ELSE 1 END), 0)::integer
  FROM work_order w
  WHERE w.worker_id = p_worker_id AND w.status IN ('OPEN', 'IN_PROGRESS')
$$;


-- eligible_workers: who can take this complaint (SRS 7.5.2): active
-- workers of its department with a skill for its category (or for the
-- parent of its sub-category), with their load and when they were last
-- given work. Sort by load, then last assigned (never first), for the
-- suggestion order.
CREATE FUNCTION eligible_workers(p_complaint_id bigint)
RETURNS TABLE (user_id bigint, full_name varchar, load integer, last_assigned_at timestamptz)
LANGUAGE sql STABLE AS $$
  SELECT u.user_id, u.full_name, worker_load(u.user_id),
         (SELECT max(w.assigned_at) FROM work_order w WHERE w.worker_id = u.user_id)
  FROM complaint c
  JOIN category cat ON cat.category_id = c.category_id
  JOIN app_user u ON u.institution_id = c.institution_id AND u.department_id = c.department_id
  WHERE c.complaint_id = p_complaint_id
    AND u.role = 'WORKER'
    AND u.status = 'ACTIVE'
    AND EXISTS (SELECT 1 FROM worker_skill s
                WHERE s.user_id = u.user_id AND s.category_id IN (cat.category_id, cat.parent_id))
$$;


-- suggest_worker: the eligible worker with the lowest load; ties go to the
-- one who has waited longest for work (FR-ASG-02). NULL when nobody is
-- eligible (FR-ASG-05: "Unassigned: no capacity").
CREATE FUNCTION suggest_worker(p_complaint_id bigint) RETURNS bigint
LANGUAGE sql STABLE AS $$
  SELECT e.user_id FROM eligible_workers(p_complaint_id) e
  ORDER BY e.load, e.last_assigned_at NULLS FIRST, e.user_id
  LIMIT 1
$$;


-- assign_work_order: assigns or reassigns a complaint to a worker
-- (FR-ASG-03/04, UC-12). Cancels the current work order if there is one
-- (reassignment, which needs a note saying why), creates the new one with
-- the complaint's priority and resolution deadline, sets ASSIGNED and makes
-- the worker the responsible user (BR-08).
-- Called by Management for complaints of their department, and by
-- review_complaint when the department assigns automatically (FR-ASG-02):
-- a reviewer may only place the suggested worker on a complaint just
-- approved into such a department.
-- Raises P0002 outside the caller's scope (BR-10), 42501 on their own
-- complaint (BR-11), 55000 in the wrong state, 22023 for an invalid field.
CREATE PROCEDURE assign_work_order(
  p_complaint_id     bigint,
  p_worker_id        bigint,
  p_task_description text,
  p_note             text DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_current   bigint;
  v_note      text := NULLIF(btrim(p_note), '');
  v_task      text := btrim(coalesce(p_task_description, ''));
  v_id        bigint;
BEGIN
  PERFORM require_role('MANAGEMENT', 'AUTHORITY');
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF app_role() = 'AUTHORITY'
     AND (v_complaint.status <> 'APPROVED'
          OR NOT (SELECT d.auto_assign FROM department d WHERE d.department_id = v_complaint.department_id)
          OR p_worker_id IS DISTINCT FROM suggest_worker(p_complaint_id)) THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.complainant_id = app_user_id() THEN
    RAISE EXCEPTION 'You cannot assign your own complaint' USING ERRCODE = '42501';
  END IF;
  IF v_complaint.status NOT IN ('APPROVED', 'ASSIGNED', 'IN_PROGRESS') THEN
    RAISE EXCEPTION 'A complaint can be assigned only after approval and before the work is done'
      USING ERRCODE = '55000';
  END IF;

  SELECT w.worker_id INTO v_current FROM work_order w
  WHERE w.complaint_id = p_complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS');
  IF v_current = p_worker_id THEN
    RAISE EXCEPTION 'This complaint is already assigned to that worker' USING ERRCODE = '55000';
  END IF;
  IF v_current IS NOT NULL AND v_note IS NULL THEN
    RAISE EXCEPTION 'Please say why you are reassigning' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;
  IF char_length(v_note) > 500 THEN
    RAISE EXCEPTION 'The note can be at most 500 characters' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;
  IF char_length(v_task) NOT BETWEEN 1 AND 500 THEN
    RAISE EXCEPTION 'Describe the task in 1–500 characters'
      USING ERRCODE = '22023', COLUMN = 'task_description';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM eligible_workers(p_complaint_id) e WHERE e.user_id = p_worker_id) THEN
    RAISE EXCEPTION 'Choose an active worker of this department with a skill for this category'
      USING ERRCODE = '22023', COLUMN = 'worker_id';
  END IF;

  UPDATE work_order w SET status = 'CANCELLED'
  WHERE w.complaint_id = p_complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS');

  INSERT INTO work_order (institution_id, complaint_id, worker_id, assigned_by_id, task_description,
                          priority, due_at)
  VALUES (v_complaint.institution_id, p_complaint_id, p_worker_id, app_user_id(), v_task,
          v_complaint.priority, v_complaint.resolution_due_at)
  RETURNING work_order_id INTO v_id;

  UPDATE complaint c
  SET status = 'ASSIGNED', responsible_user_id = p_worker_id, is_no_capacity = false
  WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('ASSIGNED', p_complaint_id,
                     jsonb_strip_nulls(jsonb_build_object(
                       'work_order_id', v_id, 'worker_id', p_worker_id, 'previous_worker_id', v_current,
                       'note', v_note, 'automatic', app_role() = 'AUTHORITY')),
                     v_complaint.status, 'ASSIGNED');
END;
$$;


-- unassign_work_order: Management takes the complaint back from the worker
-- before the work has started (ASSIGNED → APPROVED, SRS 4.2), saying why.
-- The manager becomes the responsible user (BR-08).
CREATE PROCEDURE unassign_work_order(p_complaint_id bigint, p_note text)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
  v_note      text := NULLIF(btrim(p_note), '');
  v_order     work_order%ROWTYPE;
BEGIN
  PERFORM require_role('MANAGEMENT');
  v_complaint := lock_accessible_complaint(p_complaint_id);

  IF v_complaint.status <> 'ASSIGNED' THEN
    RAISE EXCEPTION 'Only a complaint whose work has not started can be unassigned' USING ERRCODE = '55000';
  END IF;
  IF v_note IS NULL OR char_length(v_note) > 500 THEN
    RAISE EXCEPTION 'Please say why, in at most 500 characters' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;

  UPDATE work_order w SET status = 'CANCELLED'
  WHERE w.complaint_id = p_complaint_id AND w.status IN ('OPEN', 'IN_PROGRESS')
  RETURNING w.* INTO v_order;

  UPDATE complaint c SET status = 'APPROVED', responsible_user_id = app_user_id()
  WHERE c.complaint_id = p_complaint_id;

  PERFORM log_action('UNASSIGNED', p_complaint_id,
                     jsonb_build_object('work_order_id', v_order.work_order_id,
                                        'worker_id', v_order.worker_id, 'note', v_note),
                     'ASSIGNED', 'APPROVED');
END;
$$;


-- lock_own_work_order: the caller's live work order, locked for change
-- (BR-10: workers update only their own work orders).
CREATE FUNCTION lock_own_work_order(p_work_order_id bigint) RETURNS work_order
LANGUAGE plpgsql AS $$
DECLARE
  v_order work_order%ROWTYPE;
BEGIN
  PERFORM require_role('WORKER');
  SELECT w.* INTO v_order FROM work_order w WHERE w.work_order_id = p_work_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Work order not found' USING ERRCODE = 'P0002';
  END IF;
  IF v_order.worker_id <> app_user_id() THEN
    RAISE EXCEPTION 'You do not have permission to do this.' USING ERRCODE = '42501';
  END IF;
  IF v_order.status IN ('DONE', 'CANCELLED') THEN
    RAISE EXCEPTION 'This work order is closed' USING ERRCODE = '55000';
  END IF;
  RETURN v_order;
END;
$$;


-- start_work_order: the worker starts the work (FR-SLA-02, UC-13 step 1):
-- work order IN_PROGRESS, complaint ASSIGNED → IN_PROGRESS.
CREATE PROCEDURE start_work_order(p_work_order_id bigint)
LANGUAGE plpgsql AS $$
DECLARE
  v_order work_order%ROWTYPE;
BEGIN
  v_order := lock_own_work_order(p_work_order_id);
  IF v_order.status <> 'OPEN' THEN
    RAISE EXCEPTION 'This work has already started' USING ERRCODE = '55000';
  END IF;

  UPDATE work_order w SET status = 'IN_PROGRESS' WHERE w.work_order_id = p_work_order_id;
  UPDATE complaint c SET status = 'IN_PROGRESS' WHERE c.complaint_id = v_order.complaint_id;

  PERFORM log_action('STATUS_CHANGED', v_order.complaint_id,
                     jsonb_build_object('work_order_id', p_work_order_id), 'ASSIGNED', 'IN_PROGRESS');
END;
$$;


-- mark_work_order_fixed: the worker reports the work done with completion
-- evidence (FR-SLA-02, UC-13 step 3): a note in the private thread (the
-- API attaches the photos to it), work order DONE, complaint
-- AWAITING_VERIFICATION. Management accepts or rejects the fix in S3-01.
-- Returns the note's comment_id.
CREATE FUNCTION mark_work_order_fixed(p_work_order_id bigint, p_note text) RETURNS bigint
LANGUAGE plpgsql AS $$
DECLARE
  v_order   work_order%ROWTYPE;
  v_note    text := btrim(coalesce(p_note, ''));
  v_comment bigint;
BEGIN
  v_order := lock_own_work_order(p_work_order_id);
  IF v_order.status <> 'IN_PROGRESS' THEN
    RAISE EXCEPTION 'Start the work before marking it fixed' USING ERRCODE = '55000';
  END IF;
  IF char_length(v_note) NOT BETWEEN 1 AND 2000 THEN
    RAISE EXCEPTION 'Describe what was fixed (1–2,000 characters)' USING ERRCODE = '22023', COLUMN = 'note';
  END IF;

  INSERT INTO comment (institution_id, complaint_id, author_id, thread, body)
  VALUES (v_order.institution_id, v_order.complaint_id, app_user_id(), 'PRIVATE', v_note)
  RETURNING comment_id INTO v_comment;

  UPDATE work_order w SET status = 'DONE', completed_at = now() WHERE w.work_order_id = p_work_order_id;
  UPDATE complaint c SET status = 'AWAITING_VERIFICATION' WHERE c.complaint_id = v_order.complaint_id;

  PERFORM log_action('STATUS_CHANGED', v_order.complaint_id,
                     jsonb_build_object('work_order_id', p_work_order_id, 'comment_id', v_comment),
                     'IN_PROGRESS', 'AWAITING_VERIFICATION');
  RETURN v_comment;
END;
$$;
