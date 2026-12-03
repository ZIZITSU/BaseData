-- 0004: complaint categories (with sub-categories) and their SLA policies.

CREATE TABLE category (
  category_id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id        bigint       NOT NULL REFERENCES institution (institution_id),
  -- Sub-category of parent_id; NULL for a top-level category.
  parent_id             bigint,
  name                  varchar(50)  NOT NULL,
  -- Shown in the New Complaint form with example issues (FR-SUB-03).
  description           varchar(200),
  -- Sensitive: always private, designated reviewers only (FR-SUB-04, FR-REV-07).
  is_sensitive          boolean      NOT NULL DEFAULT false,
  -- Complainant may give preferred visit slots (FR-SUB-05).
  requires_site_visit   boolean      NOT NULL DEFAULT false,
  -- Where approved complaints are routed by default (FR-TEN-05). NULL means
  -- the Complaint Authority picks a department at review.
  default_department_id bigint,
  is_active             boolean      NOT NULL DEFAULT true,
  created_at            timestamptz  NOT NULL DEFAULT now(),
  updated_at            timestamptz  NOT NULL DEFAULT now(),

  CONSTRAINT uq_category_tenant UNIQUE (institution_id, category_id),
  CONSTRAINT uq_category_name   UNIQUE (institution_id, name),
  CONSTRAINT fk_category_parent FOREIGN KEY (institution_id, parent_id)
    REFERENCES category (institution_id, category_id),
  CONSTRAINT fk_category_default_department FOREIGN KEY (institution_id, default_department_id)
    REFERENCES department (institution_id, department_id),
  CONSTRAINT ck_category_name       CHECK (btrim(name) <> ''),
  CONSTRAINT ck_category_not_own_parent CHECK (parent_id <> category_id)
);

CREATE TRIGGER trg_category_updated_at BEFORE UPDATE ON category
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();


-- Weak entity keyed by (category, priority). Hours are working hours, except
-- for URGENT priority and sensitive categories, which use calendar hours
-- (FR-SLA-04). compute_due_at (S3-02) applies that rule.
CREATE TABLE sla_policy (
  institution_id   bigint             NOT NULL,
  category_id      bigint             NOT NULL,
  priority         complaint_priority NOT NULL,
  review_hours     integer            NOT NULL,
  resolution_hours integer            NOT NULL,

  PRIMARY KEY (category_id, priority),
  CONSTRAINT fk_sla_policy_category FOREIGN KEY (institution_id, category_id)
    REFERENCES category (institution_id, category_id),
  CONSTRAINT ck_sla_policy_review_hours     CHECK (review_hours > 0),
  CONSTRAINT ck_sla_policy_resolution_hours CHECK (resolution_hours > 0)
);
