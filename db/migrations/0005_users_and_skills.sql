-- 0005: every person is one app_user row with exactly one role (SRS 6.1),
-- plus the worker_skill link that makes a worker eligible for a category.
-- Named app_user because USER is a reserved word in PostgreSQL.

CREATE TABLE app_user (
  user_id               bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  -- NULL only for the Platform Operator, who belongs to no institution.
  institution_id        bigint       REFERENCES institution (institution_id),
  department_id         bigint,
  username              varchar(30)  NOT NULL,
  full_name             varchar(100) NOT NULL,
  email                 citext       NOT NULL,
  -- Argon2id hash, written by the API (NFR-SEC-02). NULL until an invited
  -- user sets a password.
  password_hash         varchar(255),
  role                  user_role    NOT NULL DEFAULT 'COMPLAINANT',
  member_type           member_type,
  status                user_status  NOT NULL DEFAULT 'PENDING_VERIFICATION',
  is_sensitive_reviewer boolean      NOT NULL DEFAULT false,
  designation           varchar(100),
  id_image_ref          varchar(255),
  avatar_ref            varchar(255),
  bio                   varchar(200),
  email_verified_at     timestamptz,
  privacy_accepted_at   timestamptz,
  created_at            timestamptz  NOT NULL DEFAULT now(),
  updated_at            timestamptz  NOT NULL DEFAULT now(),

  CONSTRAINT uq_app_user_tenant   UNIQUE (institution_id, user_id),
  CONSTRAINT uq_app_user_email    UNIQUE (email),
  CONSTRAINT uq_app_user_username UNIQUE (institution_id, username),
  CONSTRAINT fk_app_user_department FOREIGN KEY (institution_id, department_id)
    REFERENCES department (institution_id, department_id),

  -- Field rules from SRS 8.1.4. Full names also allow "." (not in the SRS)
  -- because "Md." is a very common name prefix in Bangladesh.
  CONSTRAINT ck_app_user_username  CHECK (username ~ '^[a-z0-9_.]{3,30}$'),
  CONSTRAINT ck_app_user_full_name CHECK (
    full_name = btrim(full_name)
    AND char_length(full_name) BETWEEN 2 AND 100
    AND full_name ~ '^[[:alpha:]][[:alpha:]''. -]*$'
  ),
  CONSTRAINT ck_app_user_email     CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),

  -- Role rules.
  CONSTRAINT ck_app_user_not_system           CHECK (role <> 'SYSTEM'),
  CONSTRAINT ck_app_user_operator_no_tenant   CHECK ((institution_id IS NULL) = (role = 'PLATFORM_OPERATOR')),
  CONSTRAINT ck_app_user_staff_department     CHECK (role NOT IN ('MANAGEMENT', 'WORKER') OR department_id IS NOT NULL),
  CONSTRAINT ck_app_user_member_type          CHECK (member_type IS NULL OR role = 'COMPLAINANT'),
  CONSTRAINT ck_app_user_sensitive_reviewer   CHECK (NOT is_sensitive_reviewer OR role = 'AUTHORITY'),
  CONSTRAINT ck_app_user_password_when_active CHECK (status = 'PENDING_VERIFICATION' OR password_hash IS NOT NULL)
);

CREATE TRIGGER trg_app_user_updated_at BEFORE UPDATE ON app_user
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();


-- M:N link between workers and the categories they can handle (FR-TEN-07).
-- "user_id must be a WORKER" is a cross-table rule: enforced in S1-01.
CREATE TABLE worker_skill (
  institution_id bigint NOT NULL,
  user_id        bigint NOT NULL,
  category_id    bigint NOT NULL,

  PRIMARY KEY (user_id, category_id),
  CONSTRAINT fk_worker_skill_user FOREIGN KEY (institution_id, user_id)
    REFERENCES app_user (institution_id, user_id),
  CONSTRAINT fk_worker_skill_category FOREIGN KEY (institution_id, category_id)
    REFERENCES category (institution_id, category_id)
);
