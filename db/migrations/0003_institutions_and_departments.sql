-- 0003: tenants (institution), their allowed email domains, and departments.
-- Every tenant-owned table carries institution_id. Child tables reference
-- parents through (institution_id, <parent>_id), so a row can never point at
-- another institution's data. That is why each parent has the extra
-- UNIQUE (institution_id, <pk>) constraint.

CREATE TABLE institution (
  institution_id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name                     varchar(150)       NOT NULL,
  short_code               varchar(10)        NOT NULL,
  status                   institution_status NOT NULL DEFAULT 'ACTIVE',
  id_verification_required boolean            NOT NULL DEFAULT false,
  -- Working calendar used by compute_due_at (S3-02). Format: docs/database.md.
  -- working_days uses EXTRACT(DOW): 0 = Sunday ... 6 = Saturday.
  calendar                 jsonb              NOT NULL DEFAULT '{
    "time_zone": "Asia/Dhaka",
    "working_days": [0, 1, 2, 3, 4],
    "day_start": "09:00",
    "day_end": "17:00",
    "holidays": []
  }',
  created_at               timestamptz        NOT NULL DEFAULT now(),
  updated_at               timestamptz        NOT NULL DEFAULT now(),

  CONSTRAINT uq_institution_short_code UNIQUE (short_code),
  CONSTRAINT ck_institution_name       CHECK (btrim(name) <> ''),
  -- Used in public complaint IDs such as IUT-2026-000123.
  CONSTRAINT ck_institution_short_code CHECK (short_code ~ '^[A-Z0-9]{2,10}$'),
  CONSTRAINT ck_institution_calendar   CHECK (
    jsonb_typeof(calendar) = 'object'
    AND calendar ?& ARRAY['time_zone', 'working_days', 'day_start', 'day_end', 'holidays']
  )
);

CREATE TRIGGER trg_institution_updated_at BEFORE UPDATE ON institution
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();


-- Weak entity: a domain exists only for its institution (FR-AUTH-02).
-- A domain belongs to at most one institution.
CREATE TABLE institution_domain (
  institution_id bigint NOT NULL REFERENCES institution (institution_id),
  domain         citext NOT NULL,

  PRIMARY KEY (institution_id, domain),
  CONSTRAINT uq_institution_domain_domain UNIQUE (domain),
  CONSTRAINT ck_institution_domain_format CHECK (
    domain ~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$'
  )
);


CREATE TABLE department (
  department_id  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  institution_id bigint          NOT NULL REFERENCES institution (institution_id),
  name           varchar(100)    NOT NULL,
  type           department_type NOT NULL,
  -- FR-ASG-02: apply the suggested worker without waiting for Management.
  auto_assign    boolean         NOT NULL DEFAULT false,
  is_active      boolean         NOT NULL DEFAULT true,
  created_at     timestamptz     NOT NULL DEFAULT now(),
  updated_at     timestamptz     NOT NULL DEFAULT now(),

  CONSTRAINT uq_department_tenant UNIQUE (institution_id, department_id),
  CONSTRAINT uq_department_name   UNIQUE (institution_id, name),
  CONSTRAINT ck_department_name   CHECK (btrim(name) <> '')
);

CREATE TRIGGER trg_department_updated_at BEFORE UPDATE ON department
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
