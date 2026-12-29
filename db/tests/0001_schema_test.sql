-- Schema structure: the 14 tables, their keys and the enum types exist,
-- and schema-wide invariants that every later migration must keep.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgtap;

SELECT plan(61);

SELECT tables_are('public', ARRAY[
  'schema_migrations',
  -- The 14 course tables (S0-02).
  'institution', 'institution_domain', 'department', 'app_user', 'category',
  'sla_policy', 'worker_skill', 'complaint', 'complaint_revision', 'comment',
  'upvote', 'review_decision', 'work_order', 'action_log',
  -- Added by later items (docs/database.md, "Tables still to add").
  'user_session', 'email_otp', 'account_token',   -- S1-02
  'attachment',                                   -- S1-04
  'log_chain_check',                              -- S3-03
  'notification',                                 -- S3-04
  'abuse_report',                                 -- S4-01
  'emergency_contact',                            -- S4-03
  'rate_limit',                                   -- TH-03
  'intake_suggestion'                             -- S4-05
], 'the 14 domain tables, the tables added since, and schema_migrations exist');

-- Primary keys (weak entities and M:N links have composite keys).
SELECT col_is_pk('institution',        'institution_id');
SELECT col_is_pk('institution_domain', ARRAY['institution_id', 'domain']);
SELECT col_is_pk('department',         'department_id');
SELECT col_is_pk('app_user',           'user_id');
SELECT col_is_pk('category',           'category_id');
SELECT col_is_pk('sla_policy',         ARRAY['category_id', 'priority']);
SELECT col_is_pk('worker_skill',       ARRAY['user_id', 'category_id']);
SELECT col_is_pk('complaint',          'complaint_id');
SELECT col_is_pk('complaint_revision', ARRAY['complaint_id', 'revision_no']);
SELECT col_is_pk('comment',            'comment_id');
SELECT col_is_pk('upvote',             ARRAY['complaint_id', 'user_id']);
SELECT col_is_pk('review_decision',    'review_id');
SELECT col_is_pk('work_order',         'work_order_id');
SELECT col_is_pk('action_log',         'log_id');
SELECT col_is_pk('user_session',       'session_id');
SELECT col_is_pk('email_otp',          'otp_id');
SELECT col_is_pk('account_token',      'token_id');
SELECT col_is_pk('attachment',         'attachment_id');

-- Every tenant-owned table carries a NOT NULL institution_id
-- (app_user is the exception: the Platform Operator has none).
SELECT col_not_null(t, 'institution_id', t || '.institution_id is NOT NULL')
FROM unnest(ARRAY[
  'institution_domain', 'department', 'category', 'sla_policy', 'worker_skill',
  'complaint', 'complaint_revision', 'comment', 'upvote', 'review_decision',
  'work_order', 'action_log', 'attachment', 'notification', 'abuse_report',
  'emergency_contact'
]) AS t;

-- Tenant-safe foreign keys.
SELECT fk_ok('complaint', ARRAY['institution_id', 'category_id'],
             'category',  ARRAY['institution_id', 'category_id']);
SELECT fk_ok('complaint', ARRAY['institution_id', 'complainant_id'],
             'app_user',  ARRAY['institution_id', 'user_id']);

-- Tables that reference institution directly (the rest reach it through a
-- composite key to their parent).
SELECT fk_ok(t, 'institution_id', 'institution', 'institution_id')
FROM unnest(ARRAY['institution_domain', 'department', 'category', 'app_user', 'complaint', 'action_log',
                   'attachment']) AS t;

-- Sessions, codes and links belong to a user (who may be the Platform
-- Operator, so these tables have no institution_id).
SELECT fk_ok(t, 'user_id', 'app_user', 'user_id')
FROM unnest(ARRAY['user_session', 'email_otp', 'account_token']) AS t;

-- Status values match the SRS state machine (section 4.2).
SELECT enum_has_labels('complaint_status', ARRAY[
  'SUBMITTED', 'UNDER_REVIEW', 'APPROVED', 'ASSIGNED', 'IN_PROGRESS',
  'AWAITING_VERIFICATION', 'RESOLVED', 'CLOSED', 'DISCARDED', 'WITHDRAWN'
]);
SELECT enum_has_labels('complaint_priority', ARRAY['LOW', 'MEDIUM', 'HIGH', 'URGENT']);

-- Invariants over the whole schema. They also guard future migrations.

-- A foreign key between two tenant tables must include institution_id, so it
-- cannot cross institutions. action_log.actor_id is the one documented
-- exception (the Platform Operator has no institution).
SELECT is_empty($$
  SELECT con.conname
  FROM pg_constraint con
  JOIN pg_attribute child_col  ON child_col.attrelid  = con.conrelid  AND child_col.attname  = 'institution_id'
  JOIN pg_attribute parent_col ON parent_col.attrelid = con.confrelid AND parent_col.attname = 'institution_id'
  WHERE con.contype = 'f'
    AND con.connamespace = 'public'::regnamespace
    AND con.confrelid <> 'institution'::regclass
    AND NOT child_col.attnum = ANY (con.conkey)
    AND con.conname <> 'action_log_actor_id_fkey'
$$, 'every foreign key between tenant tables includes institution_id');

-- Constraint names follow docs/database.md, because the API maps them to messages.
SELECT is_empty($$
  SELECT conrelid::regclass || '.' || conname
  FROM pg_constraint
  WHERE connamespace = 'public'::regnamespace
    AND ((contype = 'c' AND conname NOT LIKE 'ck\_%') OR (contype = 'u' AND conname NOT LIKE 'uq\_%'))
$$, 'CHECK constraints are named ck_*, UNIQUE constraints uq_*');

-- NFR-SEC-08: every table with an institution_id has row-level security.
SELECT is_empty($$
  SELECT c.relname
  FROM pg_class c
  JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'institution_id' AND NOT a.attisdropped
  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND NOT c.relrowsecurity
$$, 'every table with institution_id has row-level security enabled');

-- The API role never reads the auth tables directly (only via 0013 routines).
SELECT is_empty($$
  SELECT t FROM unnest(ARRAY['user_session', 'email_otp', 'account_token']) AS t
  WHERE has_table_privilege('clearissue_app', t, 'SELECT, INSERT, UPDATE, DELETE')
$$, 'clearissue_app has no privileges on the auth tables');

-- No physical deletes (SRS 7.4): the only DELETE the API role has is on skill links.
SELECT is_empty($$
  SELECT c.relname FROM pg_class c
  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r'
    AND has_table_privilege('clearissue_app', c.oid, 'DELETE')
    AND c.relname <> 'worker_skill'
$$, 'clearissue_app can delete from no table except worker_skill');

-- SECURITY DEFINER routines pin search_path and are not callable by PUBLIC.
SELECT is_empty($$
  SELECT p.proname FROM pg_proc p
  WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
    AND (NOT coalesce(p.proconfig::text LIKE '%search_path=%', false)
         OR has_function_privilege('public', p.oid, 'EXECUTE'))
$$, 'every SECURITY DEFINER function sets search_path and is not executable by PUBLIC');

-- Tables whose rows change keep updated_at current.
SELECT has_trigger(t, 'trg_' || t || '_updated_at', t || ' has its updated_at trigger')
FROM unnest(ARRAY['institution', 'department', 'category', 'app_user', 'complaint', 'work_order']) AS t;

SELECT * FROM finish();
ROLLBACK;
