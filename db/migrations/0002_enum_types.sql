-- 0002: enumerated types. Values come from the SRS (sections given per type).
-- Add values later with ALTER TYPE ... ADD VALUE in a new migration;
-- never reorder or remove values.

CREATE TYPE institution_status AS ENUM ('ACTIVE', 'SUSPENDED');

CREATE TYPE department_type AS ENUM ('ACADEMIC', 'ADMINISTRATIVE');

-- SRS 6.2.2. SYSTEM is used only as action_log.actor_role for automatic
-- actions (timers, escalation); no app_user row may have it.
CREATE TYPE user_role AS ENUM (
  'COMPLAINANT', 'AUTHORITY', 'MANAGEMENT', 'WORKER',
  'INSTITUTION_ADMIN', 'PLATFORM_OPERATOR', 'SYSTEM'
);

CREATE TYPE user_status AS ENUM (
  'PENDING_VERIFICATION', 'ACTIVE', 'LOCKED', 'DEACTIVATED'
);

CREATE TYPE member_type AS ENUM ('STUDENT', 'FACULTY', 'STAFF');

-- SRS 4.2. Allowed transitions are enforced later by can_transition() and
-- trg_status_guard (S3-01).
CREATE TYPE complaint_status AS ENUM (
  'SUBMITTED', 'UNDER_REVIEW', 'APPROVED', 'ASSIGNED', 'IN_PROGRESS',
  'AWAITING_VERIFICATION', 'RESOLVED', 'CLOSED', 'DISCARDED', 'WITHDRAWN'
);

-- Declared lowest to highest, so priority comparisons (<, >, max) work.
CREATE TYPE complaint_priority AS ENUM ('LOW', 'MEDIUM', 'HIGH', 'URGENT');

CREATE TYPE complaint_visibility AS ENUM ('PRIVATE', 'PUBLIC');

-- SRS 6.2.4 Comment: private thread, internal staff notes, public discussion.
CREATE TYPE comment_thread AS ENUM ('PRIVATE', 'INTERNAL', 'PUBLIC');

CREATE TYPE review_outcome AS ENUM ('APPROVED', 'DISCARDED');

-- SRS 4.5, Table 23.
CREATE TYPE discard_reason AS ENUM (
  'DUPLICATE', 'INSUFFICIENT_DETAIL', 'OUT_OF_SCOPE', 'NOT_A_COMPLAINT',
  'ABUSIVE_OR_FALSE', 'ALREADY_RESOLVED', 'OTHER'
);

CREATE TYPE work_order_status AS ENUM ('OPEN', 'IN_PROGRESS', 'DONE', 'CANCELLED');

-- SRS 6.2.3.
CREATE TYPE action_type AS ENUM (
  'SUBMITTED', 'EDITED', 'WITHDRAWN', 'AMENDED', 'CLAIMED', 'APPROVED',
  'DISCARDED', 'RE_REVIEW_REQUESTED', 'ASSIGNED', 'UNASSIGNED',
  'STATUS_CHANGED', 'RESOLVED', 'REOPENED', 'CLOSED', 'COMMENTED', 'HIDDEN',
  'VISIBILITY_CHANGED', 'UPVOTED', 'SLA_WARNING', 'ESCALATED',
  'CONFIG_CHANGED', 'SIGN_IN', 'ACCESS_DENIED', 'BREAK_GLASS'
);
