-- 0006: complaints and their revision history (SRS 6.2.1).

CREATE TABLE complaint (
  complaint_id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id      bigint               NOT NULL REFERENCES institution (institution_id),
  -- Human-readable ID: <short_code>-<YYYY>-<6 digits>, e.g. IUT-2026-000123.
  -- (SRS says VARCHAR(20), but a 10-character short code needs 22.)
  public_ref          varchar(22)          NOT NULL,
  complainant_id      bigint               NOT NULL,
  category_id         bigint               NOT NULL,
  -- Handling department: NULL until the complaint is approved and routed.
  department_id       bigint,
  title               varchar(100)         NOT NULL,
  description         text                 NOT NULL,
  location            varchar(150),
  visibility          complaint_visibility NOT NULL DEFAULT 'PRIVATE',
  is_anonymous        boolean              NOT NULL DEFAULT false,
  priority            complaint_priority   NOT NULL DEFAULT 'MEDIUM',
  status              complaint_status     NOT NULL DEFAULT 'SUBMITTED',

  -- Flags: conditions that are not states (SRS 4.2).
  escalation_level    smallint             NOT NULL DEFAULT 0,
  is_no_capacity      boolean              NOT NULL DEFAULT false,  -- "Unassigned: no capacity"
  is_awaiting_complainant boolean          NOT NULL DEFAULT false,
  is_highlighted      boolean              NOT NULL DEFAULT false,  -- upvote threshold reached

  -- Reviewer holding the UNDER_REVIEW lock (FR-REV-02).
  claimed_by_id       bigint,
  claimed_at          timestamptz,
  -- The one user accountable from APPROVED onwards (FR-ASG-06, BR-08).
  responsible_user_id bigint,

  review_due_at       timestamptz,
  resolution_due_at   timestamptz,
  -- 0-3 {"start": ..., "end": ...} windows for site visits (FR-SUB-05).
  preferred_slots     jsonb                NOT NULL DEFAULT '[]',
  reopen_count        smallint             NOT NULL DEFAULT 0,
  -- Maintained by trg_upvote_count (S4-01).
  upvote_count        integer              NOT NULL DEFAULT 0,
  -- SHA-256 hex of the original submission (revision 1), shown on the receipt.
  receipt_hash        char(64)             NOT NULL,
  resolution_summary  text,

  created_at          timestamptz          NOT NULL DEFAULT now(),
  updated_at          timestamptz          NOT NULL DEFAULT now(),
  resolved_at         timestamptz,
  closed_at           timestamptz,

  CONSTRAINT uq_complaint_tenant     UNIQUE (institution_id, complaint_id),
  CONSTRAINT uq_complaint_public_ref UNIQUE (public_ref),
  CONSTRAINT fk_complaint_complainant FOREIGN KEY (institution_id, complainant_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_complaint_category FOREIGN KEY (institution_id, category_id)
    REFERENCES category (institution_id, category_id),
  CONSTRAINT fk_complaint_department FOREIGN KEY (institution_id, department_id)
    REFERENCES department (institution_id, department_id),
  CONSTRAINT fk_complaint_claimed_by FOREIGN KEY (institution_id, claimed_by_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_complaint_responsible_user FOREIGN KEY (institution_id, responsible_user_id)
    REFERENCES app_user (institution_id, user_id),

  -- Field rules from SRS 8.1.4.
  CONSTRAINT ck_complaint_public_ref  CHECK (public_ref ~ '^[A-Z0-9]{2,10}-[0-9]{4}-[0-9]{6}$'),
  CONSTRAINT ck_complaint_title       CHECK (char_length(btrim(title)) BETWEEN 10 AND 100),
  CONSTRAINT ck_complaint_description CHECK (char_length(btrim(description)) BETWEEN 30 AND 5000),
  CONSTRAINT ck_complaint_preferred_slots CHECK (
    jsonb_typeof(preferred_slots) = 'array' AND jsonb_array_length(preferred_slots) <= 3
  ),
  CONSTRAINT ck_complaint_escalation_level CHECK (escalation_level BETWEEN 0 AND 2),
  CONSTRAINT ck_complaint_reopen_count     CHECK (reopen_count >= 0),
  CONSTRAINT ck_complaint_upvote_count     CHECK (upvote_count >= 0),
  CONSTRAINT ck_complaint_receipt_hash     CHECK (receipt_hash ~ '^[0-9a-f]{64}$'),

  -- State consistency.
  CONSTRAINT ck_complaint_claimed CHECK (
    status <> 'UNDER_REVIEW' OR (claimed_by_id IS NOT NULL AND claimed_at IS NOT NULL)
  ),
  CONSTRAINT ck_complaint_routed CHECK (
    status IN ('SUBMITTED', 'UNDER_REVIEW', 'DISCARDED', 'WITHDRAWN') OR department_id IS NOT NULL
  ),
  CONSTRAINT ck_complaint_resolved_at CHECK (
    status NOT IN ('RESOLVED', 'CLOSED') OR resolved_at IS NOT NULL
  ),
  CONSTRAINT ck_complaint_closed_at CHECK ((status = 'CLOSED') = (closed_at IS NOT NULL))
);

CREATE TRIGGER trg_complaint_updated_at BEFORE UPDATE ON complaint
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();


-- Weak entity: full snapshot of the editable content at each revision.
-- Revision 1 is the original submission (the receipt hash is computed from
-- it); each edit while SUBMITTED adds the next revision (FR-SUB-09).
CREATE TABLE complaint_revision (
  institution_id bigint       NOT NULL,
  complaint_id   bigint       NOT NULL,
  revision_no    smallint     NOT NULL,
  title          varchar(100) NOT NULL,
  description    text         NOT NULL,
  category_id    bigint       NOT NULL,
  location       varchar(150),
  edited_at      timestamptz  NOT NULL DEFAULT now(),

  PRIMARY KEY (complaint_id, revision_no),
  CONSTRAINT fk_complaint_revision_complaint FOREIGN KEY (institution_id, complaint_id)
    REFERENCES complaint (institution_id, complaint_id),
  CONSTRAINT fk_complaint_revision_category FOREIGN KEY (institution_id, category_id)
    REFERENCES category (institution_id, category_id),
  CONSTRAINT ck_complaint_revision_no          CHECK (revision_no >= 1),
  CONSTRAINT ck_complaint_revision_title       CHECK (char_length(btrim(title)) BETWEEN 10 AND 100),
  CONSTRAINT ck_complaint_revision_description CHECK (char_length(btrim(description)) BETWEEN 30 AND 5000)
);
