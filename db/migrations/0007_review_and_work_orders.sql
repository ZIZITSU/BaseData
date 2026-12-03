-- 0007: review decisions (accountability for verification) and work orders
-- (field work and worker accountability). SRS 6.2.4.

CREATE TABLE review_decision (
  review_id      bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint         NOT NULL,
  complaint_id   bigint         NOT NULL,
  reviewer_id    bigint         NOT NULL,
  decision       review_outcome NOT NULL,
  reason_code    discard_reason,
  note           varchar(500),
  decided_at     timestamptz    NOT NULL DEFAULT now(),

  CONSTRAINT fk_review_decision_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_review_decision_reviewer FOREIGN KEY (institution_id, reviewer_id)
    REFERENCES app_user (institution_id, user_id),
  -- BR-03: a discard needs a reason code; an approval has none.
  CONSTRAINT ck_review_decision_reason CHECK ((decision = 'DISCARDED') = (reason_code IS NOT NULL)),
  -- BR-03: the note is mandatory when the reason is OTHER.
  CONSTRAINT ck_review_decision_other_note CHECK (
    reason_code IS DISTINCT FROM 'OTHER' OR btrim(coalesce(note, '')) <> ''
  )
);


CREATE TABLE work_order (
  work_order_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id   bigint             NOT NULL,
  complaint_id     bigint             NOT NULL,
  worker_id        bigint             NOT NULL,
  assigned_by_id   bigint             NOT NULL,
  task_description varchar(500)       NOT NULL,
  priority         complaint_priority NOT NULL,
  due_at           timestamptz,
  status           work_order_status  NOT NULL DEFAULT 'OPEN',
  assigned_at      timestamptz        NOT NULL DEFAULT now(),
  completed_at     timestamptz,
  updated_at       timestamptz        NOT NULL DEFAULT now(),

  CONSTRAINT fk_work_order_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_work_order_worker FOREIGN KEY (institution_id, worker_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_work_order_assigned_by FOREIGN KEY (institution_id, assigned_by_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT ck_work_order_task      CHECK (btrim(task_description) <> ''),
  CONSTRAINT ck_work_order_completed CHECK ((status = 'DONE') = (completed_at IS NOT NULL))
);

-- One responsible worker at a time (FR-ASG-06): at most one live order per complaint.
CREATE UNIQUE INDEX uq_work_order_one_active
  ON work_order (complaint_id)
  WHERE status IN ('OPEN', 'IN_PROGRESS');

CREATE TRIGGER trg_work_order_updated_at BEFORE UPDATE ON work_order
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
