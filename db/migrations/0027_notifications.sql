-- Notifications (S3-04; FR-NOT-01..05, SRS Table 11).
--
-- Every notification comes from an action_log entry: trg_notify reads the
-- entry once the transaction's work is done and writes one row per
-- recipient. The bell reads these rows; the scheduler (app/worker.py)
-- emails the ones marked PENDING, with retries for 24 hours.


CREATE TYPE email_status AS ENUM (
  'PENDING',   -- waiting for the scheduler (or for a retry)
  'SENT',
  'FAILED',    -- gave up after 24 hours; shown in-app (FR-NOT-05)
  'SKIPPED'    -- the user turned optional emails off, or the email went already
);

-- FR-NOT-03: users may turn off email for non-mandatory events.
ALTER TABLE app_user ADD COLUMN email_optional_events boolean NOT NULL DEFAULT true;

-- A key for the tenant-composite reference from notification.
ALTER TABLE action_log ADD CONSTRAINT uq_action_log_institution UNIQUE (institution_id, log_id);

CREATE TABLE notification (
  notification_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id  bigint       NOT NULL,
  user_id         bigint       NOT NULL,
  complaint_id    bigint,
  -- The log entry that caused it; NULL for alerts not about one entry.
  log_id          bigint,
  message         varchar(300) NOT NULL,
  -- Path in the web app the notification opens (a deep link).
  link            varchar(200) NOT NULL,
  is_mandatory    boolean      NOT NULL DEFAULT false,
  created_at      timestamptz  NOT NULL DEFAULT now(),
  read_at         timestamptz,
  email_status    email_status NOT NULL,
  email_attempts  smallint     NOT NULL DEFAULT 0,
  email_next_at   timestamptz,
  email_sent_at   timestamptz,

  CONSTRAINT fk_notification_user FOREIGN KEY (institution_id, user_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_notification_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_notification_log FOREIGN KEY (institution_id, log_id)
    REFERENCES action_log (institution_id, log_id),
  CONSTRAINT ck_notification_message CHECK (btrim(message) <> ''),
  CONSTRAINT ck_notification_link CHECK (link LIKE '/%'),
  CONSTRAINT ck_notification_email CHECK (
    (email_status = 'PENDING') = (email_next_at IS NOT NULL)
    AND (email_status = 'SENT') = (email_sent_at IS NOT NULL)
    AND email_attempts >= 0
  )
);

-- Users read their own notifications and mark them read; nothing else.
GRANT SELECT ON notification TO clearissue_app;
GRANT UPDATE (read_at) ON notification TO clearissue_app;
ALTER TABLE notification ENABLE ROW LEVEL SECURITY;
CREATE POLICY p_notification_own ON notification FOR SELECT
  USING (user_id = app_user_id());
CREATE POLICY p_notification_mark_read ON notification FOR UPDATE
  USING (user_id = app_user_id()) WITH CHECK (user_id = app_user_id());


-- notify: one notification for one user. The email waits for the
-- scheduler unless the event is optional and the user turned those off, or
-- the email was already sent another way (the receipt).
CREATE FUNCTION notify(p_user_id bigint, p_complaint_id bigint, p_log_id bigint, p_message text,
                       p_link text, p_mandatory boolean, p_emailed boolean DEFAULT false)
RETURNS void
LANGUAGE sql AS $$
  INSERT INTO notification (institution_id, user_id, complaint_id, log_id, message, link, is_mandatory,
                            email_status, email_next_at)
  SELECT u.institution_id, u.user_id, p_complaint_id, p_log_id, left(p_message, 300), p_link, p_mandatory,
         s.status, CASE WHEN s.status = 'PENDING' THEN now() END
  FROM app_user u
  CROSS JOIN LATERAL (SELECT CASE WHEN p_emailed OR NOT (p_mandatory OR u.email_optional_events)
                                  THEN 'SKIPPED' ELSE 'PENDING' END::email_status AS status) s
  WHERE u.user_id = p_user_id AND u.status = 'ACTIVE'
$$;
REVOKE EXECUTE ON FUNCTION notify(bigint, bigint, bigint, text, text, boolean, boolean) FROM PUBLIC;


-- complaint_reviewers: the Complaint Authority users for a complaint in
-- review: the one who claimed or reviewed it, otherwise everyone who may
-- review it (sensitive categories only to sensitive-case reviewers).
CREATE FUNCTION complaint_reviewers(p_complaint_id bigint) RETURNS SETOF bigint
LANGUAGE sql STABLE AS $$
  SELECT DISTINCT coalesce(c.claimed_by_id, d.reviewer_id)
  FROM complaint c
  LEFT JOIN LATERAL (SELECT reviewer_id FROM review_decision r WHERE r.complaint_id = c.complaint_id
                     ORDER BY r.decided_at DESC LIMIT 1) d ON true
  WHERE c.complaint_id = p_complaint_id AND coalesce(c.claimed_by_id, d.reviewer_id) IS NOT NULL
  UNION
  SELECT u.user_id
  FROM complaint c
  JOIN category cat ON cat.category_id = c.category_id
  JOIN app_user u ON u.institution_id = c.institution_id AND u.role = 'AUTHORITY'
  WHERE c.complaint_id = p_complaint_id
    AND (NOT cat.is_sensitive OR u.is_sensitive_reviewer)
    AND c.claimed_by_id IS NULL
    AND NOT EXISTS (SELECT 1 FROM review_decision r WHERE r.complaint_id = c.complaint_id)
$$;
REVOKE EXECUTE ON FUNCTION complaint_reviewers(bigint) FROM PUBLIC;


-- log_notify / trg_notify: who hears about a log entry (SRS Table 11).
--   SUBMITTED            complainant (the receipt was emailed already), reviewers (queue)
--   APPROVED             complainant (mandatory), department Management
--   DISCARDED            complainant (mandatory)
--   ASSIGNED             complainant, the new worker
--   status changed       complainant, Management, the worker (other actions that move the status)
--   COMMENTED            private thread: everyone on the complaint; internal: staff; public: complainant
--   AMENDED              staff on the complaint
--   RESOLVED             complainant (mandatory; asks to confirm)
--   REOPENED             Management, the worker
--   RE_REVIEW_REQUESTED  reviewers
--   SLA_WARNING          in review: reviewers; after: Management and the worker
--   ESCALATED            the same; level 2 also the Institution Admin
-- The actor is never notified of their own action. A DEFERRABLE INITIALLY
-- DEFERRED constraint trigger runs at commit, when the routine has finished
-- every change, so the recipients (the new worker, the department) are
-- read from the complaint's final state.
CREATE FUNCTION log_notify() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_c         complaint;
  v_ref       text;
  v_link      text;
  v_thread    comment_thread;
  v_worker    bigint;
  v_staff     bigint[];
  v_managers  bigint[];
  v_reviewers bigint[];
  v_message   text;
  v_mandatory boolean := false;
  v_to        bigint[] := '{}';
  v_user      bigint;
BEGIN
  IF NEW.complaint_id IS NULL THEN
    RETURN NULL;
  END IF;
  SELECT * INTO v_c FROM complaint WHERE complaint_id = NEW.complaint_id;
  v_ref  := v_c.public_ref;
  v_link := '/complaints/' || v_c.complaint_id;

  SELECT worker_id INTO v_worker FROM work_order
  WHERE complaint_id = v_c.complaint_id AND status IN ('OPEN', 'IN_PROGRESS')
  ORDER BY work_order_id DESC LIMIT 1;
  v_managers := ARRAY(SELECT user_id FROM app_user WHERE institution_id = v_c.institution_id
                        AND role = 'MANAGEMENT' AND department_id = v_c.department_id);
  v_reviewers := ARRAY(SELECT complaint_reviewers(v_c.complaint_id));
  v_staff := v_reviewers || v_managers || coalesce(ARRAY[v_worker], '{}');

  CASE NEW.action_type
    WHEN 'SUBMITTED' THEN
      PERFORM notify(v_c.complainant_id, v_c.complaint_id, NEW.log_id,
                     v_ref || ': received. We will review it soon.', v_link, true, true);
      v_to := v_reviewers;
      v_message := v_ref || ': a new complaint is waiting for review.';
    WHEN 'APPROVED' THEN
      PERFORM notify(v_c.complainant_id, v_c.complaint_id, NEW.log_id,
                     v_ref || ': approved and sent to the department.', v_link, true);
      v_to := v_managers;
      v_message := v_ref || ': a new complaint was routed to your department.';
    WHEN 'DISCARDED' THEN
      v_to := ARRAY[v_c.complainant_id];
      v_message := v_ref || ': not accepted. Open it to see why.';
      v_mandatory := true;
    WHEN 'ASSIGNED' THEN
      PERFORM notify(v_c.complainant_id, v_c.complaint_id, NEW.log_id,
                     v_ref || ': a worker has been assigned.', v_link, false);
      v_to := ARRAY[(NEW.details ->> 'worker_id')::bigint];
      v_message := v_ref || ': a new task has been assigned to you.';
      v_link := '/tasks';
    WHEN 'COMMENTED' THEN
      IF NEW.details ? 'edited' THEN
        RETURN NULL;
      END IF;
      SELECT thread INTO v_thread FROM comment WHERE comment_id = (NEW.details ->> 'comment_id')::bigint;
      v_to := CASE v_thread
                WHEN 'PRIVATE' THEN v_staff || v_c.complainant_id
                WHEN 'INTERNAL' THEN v_staff
                ELSE ARRAY[v_c.complainant_id] END;
      v_message := v_ref || CASE v_thread WHEN 'INTERNAL' THEN ': new internal note.'
                                          WHEN 'PUBLIC' THEN ': new public comment on your complaint.'
                                          ELSE ': new message.' END;
    WHEN 'AMENDED' THEN
      v_to := v_staff;
      v_message := v_ref || ': the complainant added information.';
    WHEN 'RESOLVED' THEN
      v_to := ARRAY[v_c.complainant_id];
      v_message := v_ref || ': resolved. Please confirm it is fixed, or reopen it.';
      v_mandatory := true;
    WHEN 'REOPENED' THEN
      v_to := v_managers || coalesce(ARRAY[v_worker], '{}');
      v_message := v_ref || ': reopened.';
    WHEN 'RE_REVIEW_REQUESTED' THEN
      v_to := ARRAY(SELECT u.user_id FROM app_user u JOIN category cat ON cat.category_id = v_c.category_id
                    WHERE u.institution_id = v_c.institution_id AND u.role = 'AUTHORITY'
                      AND (NOT cat.is_sensitive OR u.is_sensitive_reviewer));
      v_message := v_ref || ': the complainant asked for a re-review.';
    WHEN 'SLA_WARNING', 'ESCALATED' THEN
      v_to := CASE WHEN v_c.status IN ('SUBMITTED', 'UNDER_REVIEW') THEN v_reviewers
                   ELSE v_managers || coalesce(ARRAY[v_worker], '{}') END;
      IF NEW.action_type = 'SLA_WARNING' THEN
        v_message := v_ref || ': 75% of the time allowed has been used.';
      ELSE
        v_message := v_ref || ': overdue, escalated to level ' || (NEW.details ->> 'level') || '.';
        IF NEW.details ->> 'level' = '2' THEN
          v_to := v_to || ARRAY(SELECT user_id FROM app_user WHERE institution_id = v_c.institution_id
                                  AND role = 'INSTITUTION_ADMIN');
        END IF;
      END IF;
    ELSE
      -- Any other action that moves the status (WITHDRAWN, UNASSIGNED,
      -- STATUS_CHANGED, CLOSED).
      IF NEW.new_status IS NULL OR NEW.new_status IS NOT DISTINCT FROM NEW.prev_status THEN
        RETURN NULL;
      END IF;
      v_to := ARRAY[v_c.complainant_id] || v_managers || coalesce(ARRAY[v_worker], '{}');
      v_message := v_ref || ': status changed to ' || lower(replace(NEW.new_status::text, '_', ' ')) || '.';
  END CASE;

  FOR v_user IN SELECT DISTINCT u FROM unnest(v_to) AS u
                WHERE u IS NOT NULL AND u IS DISTINCT FROM NEW.actor_id LOOP
    PERFORM notify(v_user, v_c.complaint_id, NEW.log_id, v_message,
                   CASE WHEN v_user = v_c.complainant_id THEN '/complaints/' || v_c.complaint_id ELSE v_link END,
                   v_mandatory);
  END LOOP;
  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION log_notify() FROM PUBLIC;

CREATE CONSTRAINT TRIGGER trg_notify AFTER INSERT ON action_log
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION log_notify();


-- A broken hash chain is a critical alert to the Institution Admin
-- (FR-AUD-04): record_chain_check now notifies when it finds one.
CREATE OR REPLACE FUNCTION record_chain_check(p_institution_id bigint) RETURNS log_chain_check
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_check log_chain_check;
  v_admin bigint;
BEGIN
  INSERT INTO log_chain_check (institution_id, head_log_id, head_hash, broken_log_id)
  SELECT p_institution_id, head.log_id, head.entry_hash, verify_log_chain(p_institution_id)
  FROM (SELECT NULL) AS one
  LEFT JOIN LATERAL (SELECT log_id, entry_hash FROM action_log WHERE institution_id = p_institution_id
                     ORDER BY log_id DESC LIMIT 1) AS head ON true
  RETURNING * INTO v_check;

  IF v_check.broken_log_id IS NOT NULL THEN
    FOR v_admin IN SELECT user_id FROM app_user WHERE institution_id = p_institution_id
                     AND role = 'INSTITUTION_ADMIN' LOOP
      PERFORM notify(v_admin, NULL, NULL,
                     'Critical: the action log does not match its hash chain at entry '
                       || v_check.broken_log_id || '.', '/admin/audit', true);
    END LOOP;
  END IF;
  RETURN v_check;
END;
$$;


-- set_email_preference: the signed-in user turns optional emails on or off
-- (FR-NOT-03). Receipts, review decisions, resolutions and alerts are
-- mandatory and always emailed.
CREATE PROCEDURE set_email_preference(p_optional_events boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_optional_events IS NULL THEN
    RAISE EXCEPTION 'Choose on or off' USING ERRCODE = '22023', COLUMN = 'email_optional_events';
  END IF;
  UPDATE app_user SET email_optional_events = p_optional_events WHERE user_id = app_user_id();
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Please sign in' USING ERRCODE = '42501';
  END IF;
END;
$$;
REVOKE EXECUTE ON PROCEDURE set_email_preference(boolean) FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE set_email_preference(boolean) TO clearissue_app;


-- mark_notifications_read: one notification, or all of the user's.
CREATE PROCEDURE mark_notifications_read(p_notification_id bigint DEFAULT NULL)
LANGUAGE sql AS $$
  UPDATE notification SET read_at = now()
  WHERE user_id = app_user_id() AND read_at IS NULL
    AND (p_notification_id IS NULL OR notification_id = p_notification_id)
$$;
GRANT EXECUTE ON PROCEDURE mark_notifications_read(bigint) TO clearissue_app;


-- Email delivery (FR-NOT-02/05). The scheduler takes a batch of due emails
-- (take_notification_emails), sends them, and reports each result
-- (email_result). Taking an email already books its next attempt with
-- back-off (1, 2, 4 ... minutes, at most 2 hours), so an email whose result
-- never arrives (the scheduler crashed) is simply retried. After 24 hours a
-- failure is final.
CREATE FUNCTION take_notification_emails(p_limit integer DEFAULT 50)
RETURNS TABLE (notification_id bigint, email citext, full_name varchar, message varchar, link varchar)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  RETURN QUERY
  WITH due AS (
    SELECT n.notification_id FROM notification n
    WHERE n.email_status = 'PENDING' AND n.email_next_at <= now()
    ORDER BY n.email_next_at
    LIMIT p_limit
    FOR UPDATE SKIP LOCKED
  ), taken AS (
    UPDATE notification n
    SET email_attempts = n.email_attempts + 1,
        email_next_at = now() + least(interval '1 minute' * power(2, n.email_attempts), interval '2 hours')
    FROM due WHERE n.notification_id = due.notification_id
    RETURNING n.notification_id, n.user_id, n.message, n.link
  )
  SELECT t.notification_id, u.email, u.full_name, t.message, t.link
  FROM taken t JOIN app_user u ON u.user_id = t.user_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION take_notification_emails(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION take_notification_emails(integer) TO clearissue_app;

CREATE PROCEDURE email_result(p_notification_id bigint, p_sent boolean)
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  UPDATE notification
  SET email_status  = CASE WHEN p_sent THEN 'SENT'
                           WHEN created_at < now() - interval '24 hours' THEN 'FAILED'
                           ELSE 'PENDING' END::email_status,
      email_sent_at = CASE WHEN p_sent THEN now() END,
      email_next_at = CASE WHEN p_sent OR created_at < now() - interval '24 hours' THEN NULL
                           ELSE email_next_at END
  WHERE notification_id = p_notification_id AND email_status = 'PENDING'
$$;
REVOKE EXECUTE ON PROCEDURE email_result(bigint, boolean) FROM PUBLIC;
GRANT EXECUTE ON PROCEDURE email_result(bigint, boolean) TO clearissue_app;
