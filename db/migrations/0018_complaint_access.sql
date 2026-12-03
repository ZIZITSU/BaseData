-- 0018: who may work on a complaint, the working calendar, and files on
-- messages (S2-01, S2-02, S2-04, S2-05).


-- add_working_hours: the moment p_hours of working time after p_start, in
-- the institution's working calendar (institution.calendar: time zone,
-- working days, day start and end, holidays; docs/database.md "Reference
-- formats"). Time outside working hours does not count. Used for the
-- 4-working-hour review claim (FR-REV-02); compute_due_at (S3-02) builds
-- the SLA deadlines on it.
CREATE FUNCTION add_working_hours(p_institution_id bigint, p_start timestamptz, p_hours numeric)
RETURNS timestamptz
LANGUAGE plpgsql STABLE AS $$
DECLARE
  v_calendar  jsonb;
  v_time_zone text;
  v_days      integer[];
  v_holidays  date[];
  v_day_start time;
  v_day_end   time;
  v_left      interval := make_interval(secs => p_hours * 3600);
  v_local     timestamp;
  v_day       date;
  v_from      timestamp;
  v_close     timestamp;
BEGIN
  SELECT i.calendar INTO v_calendar FROM institution i WHERE i.institution_id = p_institution_id;
  v_time_zone := v_calendar ->> 'time_zone';
  v_days      := ARRAY(SELECT jsonb_array_elements_text(v_calendar -> 'working_days')::integer);
  v_holidays  := ARRAY(SELECT jsonb_array_elements_text(coalesce(v_calendar -> 'holidays', '[]'))::date);
  v_day_start := (v_calendar ->> 'day_start')::time;
  v_day_end   := (v_calendar ->> 'day_end')::time;

  -- Walk forward one local day at a time, spending the working time of each
  -- working day. Ten years of days at most: a calendar without any working
  -- time would otherwise never end.
  v_local := p_start AT TIME ZONE v_time_zone;
  FOR i IN 1 .. 3660 LOOP
    v_day := v_local::date;
    IF extract(DOW FROM v_day)::integer = ANY (v_days) AND NOT v_day = ANY (v_holidays) THEN
      v_from  := greatest(v_local, v_day + v_day_start);
      v_close := v_day + v_day_end;
      IF v_from < v_close THEN
        IF v_from + v_left <= v_close THEN
          RETURN (v_from + v_left) AT TIME ZONE v_time_zone;
        END IF;
        v_left := v_left - (v_close - v_from);
      END IF;
    END IF;
    v_local := (v_day + 1)::timestamp;
  END LOOP;

  RAISE EXCEPTION 'The working calendar has no working time' USING ERRCODE = '22023';
END;
$$;


-- can_access_complaint: may the signed-in user see and work on this
-- complaint? (FR-COM-01, FR-REV-07, BR-10)
--   Complainant: their own complaints.
--   Complaint Authority: every complaint of the institution, except that
--     sensitive categories are only for designated sensitive-case reviewers.
--   Management: complaints routed to their department.
--   Worker: complaints with a work order of theirs (not a cancelled one).
--   Institution Admin, Platform Operator: none.
-- Always within the user's own institution. (S3-05 applies the same scope
-- to the complaint rows themselves through row-level security.)
CREATE FUNCTION can_access_complaint(p_complaint_id bigint) RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT EXISTS (
    SELECT 1
    FROM complaint c
    JOIN category cat ON cat.category_id = c.category_id
    JOIN app_user me ON me.user_id = app_user_id()
    WHERE c.complaint_id = p_complaint_id
      AND c.institution_id = me.institution_id
      AND CASE me.role
            WHEN 'COMPLAINANT' THEN c.complainant_id = me.user_id
            WHEN 'AUTHORITY'   THEN NOT cat.is_sensitive OR me.is_sensitive_reviewer
            WHEN 'MANAGEMENT'  THEN c.department_id = me.department_id
            WHEN 'WORKER'      THEN EXISTS (SELECT 1 FROM work_order w
                                            WHERE w.complaint_id = c.complaint_id
                                              AND w.worker_id = me.user_id
                                              AND w.status <> 'CANCELLED')
            ELSE false
          END
  )
$$;


-- lock_accessible_complaint: the complaint, locked for change, if the
-- signed-in user may work on it. Out of scope looks the same as missing
-- (P0002), so nobody learns that a sensitive complaint exists.
CREATE FUNCTION lock_accessible_complaint(p_complaint_id bigint) RETURNS complaint
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  SELECT c.* INTO v_complaint FROM complaint c WHERE c.complaint_id = p_complaint_id FOR UPDATE;
  IF NOT FOUND OR NOT can_access_complaint(p_complaint_id) THEN
    RAISE EXCEPTION 'Complaint not found' USING ERRCODE = 'P0002';
  END IF;
  RETURN v_complaint;
END;
$$;


-- Messages, amendments and worker notes can carry files (FR-COM-04,
-- FR-SUB-11, FR-SLA-02). The composite key keeps a file on the same
-- complaint as its message.
ALTER TABLE comment
  ADD CONSTRAINT uq_comment_complaint UNIQUE (institution_id, complaint_id, comment_id);

ALTER TABLE attachment
  ADD COLUMN comment_id bigint,
  ADD CONSTRAINT fk_attachment_comment FOREIGN KEY (institution_id, complaint_id, comment_id)
    REFERENCES comment (institution_id, complaint_id, comment_id);


-- trg_attachment_limit, now per place a file can go (SRS 8.1.4):
--   the complaint itself: at most 5 files, one of them a voice message;
--   amendments: at most 5 more files in all (FR-SUB-11);
--   a message or worker note: at most 3 files (FR-COM-04).
-- Voice messages belong to the complaint itself only.
CREATE OR REPLACE FUNCTION attachment_limit() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  v_thread comment_thread;
BEGIN
  -- Lock the complaint so two uploads at the same moment cannot both pass.
  PERFORM 1 FROM complaint c WHERE c.complaint_id = NEW.complaint_id FOR UPDATE;

  IF NEW.comment_id IS NULL THEN
    IF (SELECT count(*) FROM attachment a
        WHERE a.complaint_id = NEW.complaint_id AND a.comment_id IS NULL) >= 5 THEN
      RAISE EXCEPTION 'You can attach at most 5 files' USING ERRCODE = '22023', COLUMN = 'files';
    END IF;
    IF NEW.kind = 'VOICE'
       AND EXISTS (SELECT 1 FROM attachment a
                   WHERE a.complaint_id = NEW.complaint_id AND a.comment_id IS NULL AND a.kind = 'VOICE') THEN
      RAISE EXCEPTION 'Only one voice message per complaint' USING ERRCODE = '22023', COLUMN = 'voice';
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.kind = 'VOICE' THEN
    RAISE EXCEPTION 'A voice message can only be added to the complaint itself'
      USING ERRCODE = '22023', COLUMN = 'files';
  END IF;

  SELECT m.thread INTO v_thread FROM comment m WHERE m.comment_id = NEW.comment_id;
  IF v_thread = 'AMENDMENT' THEN
    IF (SELECT count(*) FROM attachment a JOIN comment m ON m.comment_id = a.comment_id
        WHERE a.complaint_id = NEW.complaint_id AND m.thread = 'AMENDMENT') >= 5 THEN
      RAISE EXCEPTION 'Amendments can add at most 5 files in all' USING ERRCODE = '22023', COLUMN = 'files';
    END IF;
  ELSIF (SELECT count(*) FROM attachment a WHERE a.comment_id = NEW.comment_id) >= 3 THEN
    RAISE EXCEPTION 'A message can carry at most 3 files' USING ERRCODE = '22023', COLUMN = 'files';
  END IF;
  RETURN NEW;
END;
$$;


-- Row-level security. Until now a complainant could read every comment,
-- work order and review decision of the institution (the tables were still
-- empty). They now follow the complaint, like revisions and attachments;
-- internal notes are for staff only (FR-COM-02).
DROP POLICY p_comment_tenant ON comment;
CREATE POLICY p_comment_tenant ON comment
  USING (institution_id = app_institution_id()
         AND EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = comment.complaint_id)
         AND (app_role() <> 'COMPLAINANT' OR thread <> 'INTERNAL'))
  WITH CHECK (institution_id = app_institution_id());

DROP POLICY p_work_order_tenant ON work_order;
CREATE POLICY p_work_order_tenant ON work_order
  USING (institution_id = app_institution_id()
         AND EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = work_order.complaint_id))
  WITH CHECK (institution_id = app_institution_id());

DROP POLICY p_review_decision_tenant ON review_decision;
CREATE POLICY p_review_decision_tenant ON review_decision
  USING (institution_id = app_institution_id()
         AND EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = review_decision.complaint_id))
  WITH CHECK (institution_id = app_institution_id());

-- A file on an internal note is as hidden as the note.
DROP POLICY p_attachment_tenant ON attachment;
CREATE POLICY p_attachment_tenant ON attachment
  USING (institution_id = app_institution_id()
         AND EXISTS (SELECT 1 FROM complaint c WHERE c.complaint_id = attachment.complaint_id)
         AND (comment_id IS NULL
              OR EXISTS (SELECT 1 FROM comment m WHERE m.comment_id = attachment.comment_id)))
  WITH CHECK (institution_id = app_institution_id());
