# Database

PostgreSQL 16 is the heart of ClearIssue. The RDBMS course marks the
database, not the interface, so **business rules live in the database**:
constraints, triggers, functions and procedures. The API calls them; it does
not re-implement them. See [architecture.md](architecture.md).

![ER diagram](er-diagram.png)

`er-diagram.png` is generated from the live schema (`make er-diagram`), so it
always matches the migrations. Regenerate it whenever a migration changes
tables or keys, and commit the result with the migration.

## Contents

1. [Conventions](#conventions)
2. [The 14 tables](#the-14-tables) (and the tables added since)
3. [Design decisions](#design-decisions)
4. [Roles, row-level security and the request context](#roles-row-level-security-and-the-request-context)
5. [Error codes](#error-codes)
6. [Rules: where each one is enforced](#rules-where-each-one-is-enforced)
7. [Routines built so far](#routines-built-so-far)
8. [Routine roadmap](#routine-roadmap)
9. [Tables still to add](#tables-still-to-add)
10. [Working with migrations](#working-with-migrations)
11. [Testing with pgTAP](#testing-with-pgtap)
12. [Seed data](#seed-data)
13. [Reference formats](#reference-formats)

## Conventions

| Thing | Rule | Example |
|---|---|---|
| Tables | singular, `snake_case` | `complaint`, `work_order` |
| Primary key | `<table>_id`, `bigint GENERATED ALWAYS AS IDENTITY` | `complaint_id` |
| Exceptions | `app_user.user_id` (`user` is reserved), `review_decision.review_id`, `action_log.log_id` | |
| Foreign key column | `<role>_id` naming what it points at | `complainant_id`, `worker_id` |
| Timestamps | `timestamptz`, stored in UTC, named `*_at` | `created_at`, `resolved_at` |
| Booleans | `is_*` | `is_sensitive`, `is_anonymous` |
| Enums | PostgreSQL `ENUM` types, values in CAPITALS (SRS 1.4) | `complaint_status` |
| Constraint names | `pk_`/`uq_`/`fk_`/`ck_<table>_<what>` | `ck_review_decision_reason` |
| Triggers | `trg_<name>` | `trg_status_guard` |
| Keywords | SQL keywords in UPPER CASE, identifiers lower case | `SELECT title FROM complaint` |
| Deletes | **none**. Withdraw, deactivate, hide and cancel are status updates (SRS 7.4) | `is_active = false` |

Named constraints matter: the API maps a violated constraint name to a field
error message (SRS 8.1.4), so keep names stable once merged.

## The 14 tables

| Table | Kind | Key | Purpose |
|---|---|---|---|
| `institution` | entity | `institution_id` | A tenant (university). Owns everything else. Holds the working calendar. |
| `institution_domain` | weak | `(institution_id, domain)` | Email domains allowed at sign-up (FR-AUTH-02). |
| `department` | entity | `department_id` | Unit that handles complaints; `auto_assign` switch (FR-ASG-02). |
| `app_user` | entity | `user_id` | Every person, with exactly one `role`. |
| `category` | entity | `category_id` | Complaint classification; `parent_id` for sub-categories; sensitive flag; default department. |
| `sla_policy` | weak | `(category_id, priority)` | Review and resolution hours per category and priority. |
| `worker_skill` | M:N link | `(user_id, category_id)` | Categories a worker can handle. |
| `complaint` | entity | `complaint_id` | The complaint, its status and flags, SLA deadlines, receipt hash. |
| `complaint_revision` | weak | `(complaint_id, revision_no)` | Full content snapshot per edit. Revision 1 is the original. |
| `comment` | entity | `comment_id` | Private thread, internal notes and public comments (`thread`). |
| `upvote` | M:N link | `(complaint_id, user_id)` | "Me too" support. |
| `review_decision` | entity | `review_id` | Approve/discard decisions with reason code. |
| `work_order` | entity | `work_order_id` | Field work given to a worker. |
| `action_log` | entity | `log_id` | Append-only, hash-chained event log. |

Plus `schema_migrations`, the bookkeeping table of `db/migrate.sh`.

Added in Sprint 1 (the SRS names them in 6.2.4 and FR-AUTH):

| Table | Migration | Purpose |
|---|---|---|
| `user_session` | 0010 | One row per signed-in browser: SHA-256 of the cookie token, expiry, last seen, revoked. |
| `email_otp` | 0010 | 6-digit sign-up codes (hashed), expiry and attempt count (FR-AUTH-03). |
| `account_token` | 0010 | Password-reset and invitation links (hashed), with purpose and expiry. |
| `attachment` | 0011 | A file of a complaint: kind, type, size, length, random storage name, SHA-256. |

`app_user` also got `failed_sign_in_count` and `locked_until` (FR-AUTH-05).
The three sign-in tables have no `institution_id`: they belong to a user,
and the API role cannot read them at all (below).

Column-level detail lives in the migrations (`db/migrations/`), which are
commented, and in SRS section 6.2.

## Design decisions

These are deliberate; change them only with the team's agreement.

1. **Tenant-safe foreign keys.** Every tenant-owned table has `institution_id`
   and references its parents through `(institution_id, <parent>_id)`. Each
   parent has a matching `UNIQUE (institution_id, <pk>)`. The database itself
   therefore guarantees that a complaint can never point at another
   institution's category, user or department (NFR-SEC-08). Row-level security
   (S1-03) adds the second layer: users only *see* their own institution.
2. **Weak entities** (`institution_domain`, `sla_policy`, `complaint_revision`)
   have composite primary keys that include the owner's key.
3. **One user table, one role per user.** Role changes need no schema change
   (SRS 6.1). Role-specific rules are `CHECK`s (`ck_app_user_*`). The
   Platform Operator is the only user without an institution.
4. **`SYSTEM` actor.** Timers and escalations write `action_log` rows with
   `actor_role = 'SYSTEM'` and `actor_id = NULL`. `SYSTEM` is in the
   `user_role` enum but no `app_user` may have it.
5. **Flags are booleans, not a set.** `is_no_capacity`, `is_awaiting_complainant`,
   `is_highlighted` (SRS 4.2 "flags"). Simple to index and to test.
6. **Revisions are full snapshots.** Revision 1 is the original submission, so
   receipt verification (UC-09) re-hashes revision 1.
7. **`public_ref` is `varchar(22)`**, not 20 as in SRS 6.2.1: a 10-character
   short code plus `-YYYY-NNNNNN` needs 22.
8. **Skills are a table** (`worker_skill`), not the `skill_tags ARRAY` of SRS
   6.2.2, so they have foreign keys and can be joined and indexed.
9. **Email domains are a table** (`institution_domain`), not `TEXT[]` on
   `institution`, for the same reasons, and so a domain belongs to one
   institution only.
10. **Indexes only with evidence.** `0029_indexes.sql` adds the indexes
    for the main screens and the audit queries, each measured before and
    after on 50k seeded complaints (`docs/performance.md`). Besides keys,
    `uq_work_order_one_active` is a rule, not a speed-up.
11. **`entry_hash` and `prev_hash` are `NOT NULL` (0026).** `trg_log_hash`
    computes them, whatever the writer sends; the first entry of an
    institution chains to 64 zeros. `log_id` is drawn inside the trigger
    after a per-institution advisory lock, so log_id order is chain order.
12. **`review_due_at` and `resolution_due_at` stay nullable.** Each is set
    when its phase starts (`trg_complaint_sla`, 0025): review on filing or
    re-review, resolution on approval or reopen. `sla_started_at` marks the
    start of the running phase; `sla_warned_at` and `escalated_at` make the
    75% warning and each escalation level happen once per phase.

## Roles, row-level security and the request context

Two database roles with different privileges (course requirement, S1-03):

| Role | Used by | Can |
|---|---|---|
| `clearissue` | migrations, seeds, tests | everything (owner) |
| `clearissue_app` | the API (`DATABASE_URL`) | `SELECT/INSERT/UPDATE` on domain tables; `DELETE` only on `worker_skill`; `SELECT/INSERT` on `action_log`; nothing on `user_session`, `email_otp`, `account_token` |

`clearissue_app` is created by `0012_access_control` without a password;
`db/migrate.sh` sets its password from `APP_DB_PASSWORD`, so no secret is
ever in a migration.

**Request context.** Every API request starts with
`start_request(token_hash)`. It checks the session (not revoked, not
expired, staff idle under 30 minutes, account active, institution active),
updates `last_seen_at` and stores the user in transaction-local settings
(`set_config(..., true)`):

| Setting | Read with |
|---|---|
| `app.user_id` | `app_user_id()` |
| `app.institution_id` | `app_institution_id()` |
| `app.role` | `app_role()` |

**Row-level security** is enabled on every table with `institution_id`
(`0001_schema_test` checks that). Policies compare `institution_id` with
`app_institution_id()`, so a query can never return another institution's
rows, even with a bug in the API (NFR-SEC-08). In addition:

- a complainant sees only their own complaints (and their revisions,
  attachments and log entries) and only their own `app_user` row;
- the Platform Operator sees all institutions but no complaint content
  (FR-TEN-03);
- with no request context, nothing is visible;
- `action_log` rows can only be inserted in your own name.

Since Sprint 2 (`0018`) comments, work orders and review decisions follow
the complaint like revisions and attachments do, internal notes (and files on
them) are hidden from complainants, and a file on a message is as visible as
the message.

**Who may work on a complaint** (`can_access_complaint`, `0018`): the
complainant; the Complaint Authority (sensitive categories only for
designated sensitive-case reviewers, FR-REV-07); Management of the
department it is routed to; a worker with a live work order on it. Every
Sprint 2 routine checks this (`lock_accessible_complaint`), and
`v_complaint_overview` lists only these complaints; out of scope looks the
same as missing (`P0002`, 404).

**Privacy in the rows (S3-05, `0028`).** The complaint row policy is the
working scope above plus the public feed (PUBLIC, APPROVED or later, not
sensitive: FR-PUB-01/08), so no query can see a complaint out of scope.
`v_complaint_in_scope` is the working scope alone; `can_access_complaint`
and `v_complaint_overview` read it. Revisions, review decisions, work
orders and log entries follow the working scope; public comments and the
complaint's own photos follow the feed. The scope is written inline (in the
policy and the view) with each per-user value in `(SELECT ...)`, so it is
computed once per query (`docs/performance.md`).

**Views** (`0022`, `security_invoker`, so the caller's row-level security
applies): `v_complaint_overview`, one row per complaint the caller may work
on, with names, the claim's expiry, the current worker and message count; the
complainant's name is `NULL` there for Management and Workers when the
complaint is anonymous (BR-07). `v_my_work_orders`, a worker's open orders.

**Role checks.** `require_role('INSTITUTION_ADMIN', ...)` raises `42501`
unless the caller has one of the roles. Every routine that changes something
calls it (or `lock_own_complaint`, which checks ownership). The API logs a
refused request as `ACCESS_DENIED` (NFR-SEC-05).

**SECURITY DEFINER routines.** Sign-in routines must read the auth tables,
`next_public_ref` must count complaints the caller cannot see,
`release_expired_claims` releases other reviewers' claims, and `user_label`
names a message's author whose `app_user` row the caller cannot read; they
run with the owner's rights. Each sets `search_path = public, pg_temp`, and
`EXECUTE` is revoked from `PUBLIC` and granted to `clearissue_app` only
(`0001_schema_test` checks both).

## Error codes

Routines raise errors with an explicit SQLSTATE and a message that can be
shown to the user as is. The API (`backend/app/errors.py`) maps them:

| SQLSTATE | Meaning | HTTP | Extra |
|---|---|---|---|
| `22023` | an input is invalid | 422 | `COLUMN` names the form field |
| `28000` | cannot sign in | 401 | `HINT` is `LOCKED`, `VERIFY_EMAIL`, `INACTIVE` or `INSTITUTION_SUSPENDED` |
| `54000` | rate limit reached | 429 | |
| `42501` | not allowed | 403 | logged as `ACCESS_DENIED` |
| `P0002` | not found (or not visible) | 404 | |
| `55000` | not possible in the current state | 409 | |
| `23505`/`23514` | a named constraint | 422 | mapped by constraint name in `CONSTRAINT_MESSAGES` |

Anything else is a bug and returns 500.

## Rules: where each one is enforced

Single-row rules are already `CHECK` constraints (each one tested by name
in `db/tests/0002`–`0005`). Rules that need other rows belong to
triggers, functions or procedures, owned by the backlog item listed.

| Rule (SRS) | Enforced by | Status |
|---|---|---|
| Title 10–100, description 30–5,000 chars (8.1.4) | `ck_complaint_title`, `ck_complaint_description` | done |
| Username, full name, email format (8.1.4); full names also allow "." for "Md." | `ck_app_user_*` | done |
| Management and Workers need a department | `ck_app_user_staff_department` | done |
| Only Authority users can be sensitive reviewers | `ck_app_user_sensitive_reviewer` | done |
| Discard needs a reason; OTHER needs a note (BR-03) | `ck_review_decision_reason`, `ck_review_decision_other_note` | done |
| Approved or later complaints have a department (BR-01) | `ck_complaint_routed` | done |
| UNDER_REVIEW has a claiming reviewer (FR-REV-02) | `ck_complaint_claimed` | done |
| At most one live work order per complaint (FR-ASG-06) | `uq_work_order_one_active` | done |
| Escalation level 0–2 (4.4) | `ck_complaint_escalation_level` | done |
| References stay inside one institution (NFR-SEC-08) | composite foreign keys | done |
| `worker_skill.user_id` is a WORKER | `trg_worker_skill_role`, `trg_app_user_role_skills` | done (S1-01) |
| Sub-categories only one level deep; default department active (FR-TEN-05) | `check_category_links` | done (S1-01) |
| Staff only by invitation; complainants never promoted (FR-AUTH-07) | `invite_staff`, `update_staff` | done (S1-01) |
| An admin cannot demote or deactivate themselves | `update_staff`, `deactivate_user` | done (S1-01) |
| Every configuration change logged with old and new values (FR-TEN-11) | `log_config_change` | done (S1-01) |
| Email domain is one of the institution's, for every account: sign-up, first Admin, invited staff (FR-AUTH-02, 8.1.4) | `trg_app_user_email_domain` (0016) | done (S1-02) |
| Code: 10 min, 5 attempts, 60 s between, 5 per hour (FR-AUTH-03) | `issue_email_otp`, `verify_email_otp` | done (S1-02) |
| Lock for 15 min after 5 failed sign-ins (FR-AUTH-05) | `record_failed_sign_in`, `create_session` | done (S1-02) |
| Session lengths; staff idle 30 min (NFR-SEC-04) | `create_session`, `start_request` | done (S1-02) |
| An ACTIVE account has a password | `ck_app_user_password_when_active` (narrowed in 0014) | done |
| Tenant isolation on reads (NFR-SEC-08) | row-level security policies, DB roles | done (S1-03) |
| Up to 5 files, one voice message; type, size and length limits (8.1.4) | `trg_attachment_limit`, `ck_attachment_*` | done (S1-04) |
| Sensitive category forces PRIVATE (FR-SUB-04, BR-06) | `trg_new_complaint` | done (S1-05) |
| Edits only while SUBMITTED, kept as revisions (BR-02) | `edit_complaint`, `lock_own_complaint` | done (S1-05) |
| At most 10 complaints in 24 hours (FR-SUB-13) | `submit_complaint` | done (S1-05) |
| Sensitive complaints only to designated reviewers (FR-REV-07) | `can_access_complaint`; `review_complaint` (moving into a sensitive category) | done (S2-02) |
| A claim locks a complaint to one reviewer; released after 4 working hours (FR-REV-02) | `claim_complaint`, `release_expired_claims`, `add_working_hours` | done (S2-01) |
| Approve needs an active category and a department with an active Management user; discard needs a reason (FR-REV-03/04) | `review_complaint` | done (S2-01) |
| One responsible user from APPROVED on (BR-08) | `ck_complaint_responsible` (0019); set by `review_complaint`, `assign_work_order`, `unassign_work_order` | done (S2-03) |
| No reviewing/assigning your own complaint (BR-11) | `claim_complaint`, `lock_claimed_complaint`, `assign_work_order` | done (S2-01, S2-03) |
| Assign only to an active worker of the department with a skill for the category (or its parent); reassigning needs a note (FR-ASG-02..04) | `eligible_workers`, `assign_work_order` | done (S2-03) |
| Automatic assignment only to the suggested worker, only where the department has `auto_assign` (FR-ASG-05) | `review_complaint`, `assign_work_order` | done (S2-03) |
| A worker changes only their own open work order (BR-10) | `lock_own_work_order` | done (S2-04) |
| Internal notes for staff only (FR-COM-02) | `add_comment`, `p_comment_tenant` | done (S2-05) |
| Messages editable by their author for 5 minutes; earlier text logged (FR-COM-04) | `edit_comment`, `lock_own_recent_comment` | done (S2-05) |
| Anonymous complainant shown as "Complainant" to Management and Workers (BR-07) | `complaint_thread`, `v_complaint_overview` | done (S2-05) |
| Amendments only after review starts, never edited; 5 more files in all (FR-SUB-11) | `add_amendment`, `edit_comment`, `trg_attachment_limit` | done (S2-02) |
| At most 3 files per message; voice only on the complaint (FR-COM-04) | `trg_attachment_limit`, `fk_attachment_comment` | done (S2-05) |
| Making a complaint private needs a reason, is logged (FR-REV-06) | `make_complaint_private` | done (S2-02) |
| Only valid status transitions (FR-SLA-01, 4.2); CLOSED is read-only (FR-RES-04) | `can_transition`, `trg_status_guard` (0024) | done (S3-01) |
| Reopen within 7 days, at most twice by the complainant, with a reason (BR-05) | `reopen_complaint` | done (S3-01) |
| Accept a fix (with a summary) or reject it (with a reason) (FR-RES-01); no resolving your own complaint (BR-11) | `resolve_complaint` | done (S3-01) |
| Priority raised by reviewers or Management, lowered only by Management with a note (BR-12) | `set_priority` | done (S3-01) |
| One re-review, within 7 days of the discard, by a different reviewer (BR-04) | `request_re_review`, `claim_complaint` | done (S3-01) |
| Auto-close 7 days after RESOLVED (BR-09) | `close_resolved_complaints` (via `run_timers`) | done (S3-01) |
| SLA deadlines and escalation (4.4; FR-SLA-04/05/06): calendar hours for Urgent and sensitive, working hours otherwise; warning at 75%; level 1 at 100% (+1 priority), level 2 at 150% or unassigned 4 working hours after level 1; never reassigns | `sla_hours`, `compute_due_at`, `working_hours_between`, `sla_used_pct`, `trg_complaint_sla`, `escalate_overdue` (from `run_timers`), `escalated_complaints` (0025) | done (S3-02) |
| Log is append-only and hash-chained (FR-AUD-02/03), verified daily and on demand (FR-AUD-04/05) | `trg_log_locked` (UPDATE, DELETE, TRUNCATE, for every role), `trg_log_hash`, `verify_log_chain`, `check_log_chain`, `check_log_chains_daily` (from `run_timers`), `log_chain_check` (0026). Every routine logs its own action with `log_action`, so there is no generic `trg_audit` | done (S3-03) |
| Timeline filtered for the viewer (FR-AUD-08); public receipt check (FR-AUD-06) | `complaint_timeline`, `verify_receipt` (0026) | done (S3-03) |
| Who is notified of what (FR-NOT-01, Table 11); never the actor; optional emails can be turned off, mandatory ones cannot (FR-NOT-03); email retries for 24 h, then FAILED (FR-NOT-05); a broken log chain alerts the admin (FR-AUD-04) | `trg_notify` (deferred to commit, reads the action log), `notify`, `complaint_reviewers`, `set_email_preference`, `take_notification_emails`, `email_result`, `record_chain_check` (0027) | done (S3-04) |
| A complaint's rows follow the viewer's scope; the public feed shows PUBLIC, approved-or-later, non-sensitive complaints to every member; seeing a complaint in the feed is not working on it (FR-PRV-01/02, FR-PUB-01/08, BR-10) | `p_complaint_scope` (SELECT), `p_complaint_update`, `v_complaint_in_scope`, `can_access_complaint`, child-table policies (0028) | done (S3-05) |
| Upvote once, not your own, feed complaints only (FR-PUB-04); trending at the institution's threshold | `upvote_complaint`, `uq_upvote_once`, `trg_upvote_count` (statement-level, transition table), `institution.upvote_threshold` (0031) | done (S4-01) |
| Public comments 1–1000 characters on feed complaints (FR-PUB-05); anonymous authors stay anonymous (FR-PUB-03); the public timeline hides internal steps | `add_public_comment`, `public_author_name`, `v_public_feed`, `public_timeline`, `public_comments` (0031) | done (S4-01) |
| Threaded public comments: a reply answers a visible public comment of the same complaint; only public comments are threaded | `comment.parent_comment_id`, `fk_comment_parent`, `ck_comment_parent`, `add_public_comment` with a parent, `public_comments` returns it (0037) | done (S4-01) |
| Reports only for Management (own department) and the Institution Admin (institution); sensitive-category counts below 5 shown as "<5" (FR-RPT-08/10) | `report_base` (definer, role and scope), `report_count` (0032) | done (S4-02) |
| Emergency contacts: the admin manages all and the institution-wide numbers, Management their own department (FR-EMC-01/06); E.164 numbers, duty hours "24/7" or weekly windows, official number or a recorded agreement (FR-EMC-08); one primary per department, deactivated last (BR-14); on-duty first (FR-EMC-05); stale after 90 days (FR-EMC-09); call taps logged (FR-EMC-10) | `emergency_contact` checks and policies, `uq_emergency_contact_one_primary`, `can_manage_emergency_contact`, `valid_duty_hours`, `is_on_duty`, `add_emergency_contact`, `update_emergency_contact`, `deactivate_emergency_contact`, `confirm_emergency_contacts`, `log_emergency_call`, `emergency_directory`, `departments_without_emergency_contact` (0034) | done (S4-03) |
| Rate limits (NFR-SEC-06): per address on sign-in 10/min, sign-up 10/h, email codes 10/min, password links 5/15 min, receipt check 30/min; comments 20 per 10 min per author | `check_rate_limit`, `rate_limit` (unlogged), `trg_comment_rate_limit` (0035), `ix_comment_author` (0036) | done (TH-03) |
| Abuse reports once per reporter and target; only the Authority resolves them, with a note: hide the comment, make the complaint private, or dismiss (FR-PUB-06) | `report_abuse`, `uq_abuse_report_once`, `resolve_abuse_report`, `abuse_report` policy (0031) | done (S4-01) |

## Routines built so far

Every one has pgTAP tests (`db/tests/0006`–`0013`).

| Routine | Kind | Does | Item |
|---|---|---|---|
| `app_user_id`, `app_institution_id`, `app_role` | functions | The request context | S1-03 |
| `require_role` | function | Raise 42501 unless the caller has a listed role | S1-03 |
| `log_action` | function | Append an `action_log` row for the caller | S1-03 |
| `start_request` | function (definer) | Check a session, set the request context | S1-02 |
| `list_institutions` | function (definer) | Active institutions for the sign-up form | S1-02 |
| `register_complainant` | function (definer) | Pending complainant account (domain, consent) | S1-02 |
| `issue_email_otp`, `verify_email_otp` | functions (definer) | Sign-up codes | S1-02 |
| `find_sign_in_account`, `record_failed_sign_in`, `create_session` | functions (definer) | Sign-in and lockout | S1-02 |
| `end_session`, `end_all_sessions` | functions (definer) | Sign out, sign out of all devices | S1-02 |
| `request_password_reset`, `issue_invitation`, `describe_account_token`, `redeem_account_token` | functions (definer) | Emailed links | S1-02, S1-01 |
| `create_institution` | function (definer) | Institution, domains and first Admin | S1-01 |
| `create_department`, `update_department` | functions | Departments | S1-01 |
| `create_category`, `update_category`, `check_category_links` | functions | Categories (with default SLA rows) | S1-01 |
| `invite_staff`, `update_staff`, `set_worker_skills`, `check_staff_fields`, `deactivate_user` | functions | Staff accounts | S1-01 |
| `log_config_change` | function | CONFIG_CHANGED entry with old and new values | S1-01 |
| `trg_worker_skill_role`, `trg_app_user_role_skills` | BEFORE triggers | Skills only for workers | S1-01 |
| `trg_app_user_email_domain` | BEFORE trigger | Email on one of the institution's domains | S1-01, S1-02 |
| `submit_complaint` | procedure | Store, revision 1, readable ID, receipt hash, log | S1-05 |
| `edit_complaint`, `withdraw_complaint`, `lock_own_complaint` | procedures, function | Change own complaint before review | S1-05 |
| `next_public_ref` | function (definer) | Next `IUT-2026-000123` per institution and year | S1-05 |
| `check_complaint_fields` | function | Field rules with form messages | S1-05 |
| `trg_new_complaint` | BEFORE trigger | Sensitive → private | S1-05 |
| `add_attachment`, `trg_attachment_limit` | function, BEFORE trigger | Attachments and their count limits (per message and amendments from 0018) | S1-04, S2-05 |
| `add_working_hours` | function | A moment N working hours later in the institution's calendar | S2-01 |
| `can_access_complaint`, `lock_accessible_complaint` | functions | Who may work on a complaint (see above) | S2-01 |
| `claim_complaint`, `release_claim`, `lock_claimed_complaint` | procedures, function | Claim and release for review | S2-01 |
| `release_expired_claims` | procedure (definer, cursor) | Return claims older than 4 working hours to the queue | S2-01 |
| `review_complaint` | procedure | Approve (category, department, priority, responsible manager, auto-assign) or discard | S2-01 |
| `make_complaint_private` | procedure | Public → private with a logged reason | S2-02 |
| `worker_load`, `eligible_workers`, `suggest_worker` | functions | Weighted open work; who can take a complaint; the least-loaded one | S2-03 |
| `assign_work_order`, `unassign_work_order` | procedures | Assign, reassign (with note), take back before work starts | S2-03 |
| `start_work_order`, `mark_work_order_fixed`, `lock_own_work_order` | procedure, functions | Worker starts, then marks fixed with a note (AWAITING_VERIFICATION) | S2-04 |
| `add_comment`, `add_amendment`, `edit_comment`, `add_comment_attachment` | functions, procedure | Thread messages, internal notes, amendments, their files | S2-05, S2-02 |
| `complaint_thread`, `user_label`, `check_message_body` | functions (`user_label` definer) | The thread as the caller may see it | S2-05 |
| `can_transition`, `trg_status_guard` | function, BEFORE trigger | The state table of SRS 4.2; CLOSED read-only | S3-01 |
| `resolve_complaint`, `confirm_resolution`, `reopen_complaint` | procedures | Verify a fix, confirm (CLOSED), reopen | S3-01 |
| `set_priority`, `request_re_review` | procedures | BR-12 priority changes; BR-04 re-review | S3-01 |
| `department_manager`, `check_status_note` | functions (`department_manager` definer) | Least-busy manager; status note rules | S3-01 |
| `close_resolved_complaints`, `run_timers` | procedures (definer, cursor) | Auto-close; every timer, called by the scheduler each minute | S3-01 |
| `add_emergency_contact`, `update_emergency_contact`, `deactivate_emergency_contact`, `confirm_emergency_contacts`, `log_emergency_call`, `emergency_directory`, `departments_without_emergency_contact`, `valid_duty_hours`, `is_on_duty` | functions, procedures | Emergency contacts (0034, tests in `0021`) | S4-03 |
| `report_base`, `report_by_status`, `report_status_summary` (ROLLUP), `report_backlog_ageing`, `report_hotspots` (RANK), `report_monthly_volume` (LAG), `report_count`, `is_open_status`, `my_complaint_counts` | functions | Reports R1, R3, hotspots, monthly volume; profile counters (0032, tests in `0020`) | S4-02 |
| `in_public_feed`, `upvote_complaint`, `trg_upvote_count`, `add_public_comment`, `report_abuse`, `resolve_abuse_report`, `public_timeline`, `public_comments`, `public_author_name`, `v_public_feed` | functions, procedure, trigger, view | The public feed and its moderation (0031, tests in `0019`); replies (0037, tests in `0024`) | S4-01 |

## Routine roadmap

From the RDBMS proposal (section 3). "Owner" is the owner of the backlog
item that builds the routine. (The RDBMS proposal split the work by kind:
Zahin procedures, Mahir functions, Abrar triggers. The backlog assigns a few
routines differently; for the viva, each member must be able to explain the
code credited to them.) Every routine gets a pgTAP test (TH-01 checks they
all have one).

| Routine | Kind | Does | Owner | Item |
|---|---|---|---|---|
| `submit_complaint` | procedure | Store, revision 1, receipt hash, deadline, log | Mahir Labib | S1-05 |
| `review_complaint` | procedure | Approve and route, or discard with reason | Zahin Ahmed | S2-01 |
| `assign_work_order` | procedure | Create order, set ASSIGNED; reassign/unassign | Mahir Labib | S2-03 |
| `resolve_complaint` | procedure | Complainant accepts or rejects the fix | Zahin Ahmed | S3-01 |
| `reopen_complaint` | procedure | 7-day / 2-reopen limits | Zahin Ahmed | S3-01 |
| `escalate_overdue` | procedure (cursor) | Raise priority on late complaints | Mahir Labib | S3-02 |
| `compute_due_at` | function | Deadline, skipping non-working time | Mahir Labib | S3-02 |
| `worker_load` | function | Open orders weighted by priority (Urgent 3, High 2, Medium 1, Low 1) | Mahir Labib | S2-03 |
| `suggest_worker` | function | Least-loaded eligible worker | Mahir Labib | S2-03 |
| `sla_used_pct` | function | Share of SLA time used | Mahir Labib | S3-02 |
| `sla_hours`, `sla_uses_calendar`, `working_hours_between` | functions | Policy hours (category, parent, default); which clock; elapsed working hours | Mahir Labib | S3-02 |
| `trg_complaint_sla` | BEFORE trigger | Set the deadline when a phase starts | Mahir Labib | S3-02 |
| `escalated_complaints` | function (definer) | Level-2 escalations for the admin | Mahir Labib | S3-02 |
| `can_transition` | function | Is this status change allowed? | Zahin Ahmed | S3-01 |
| `verify_log_chain` | function | First tampered log entry | Abrar Faiyaz | S3-03 |
| `trg_status_guard` | BEFORE trigger | Block invalid status moves | Zahin Ahmed | S3-01 |
| `trg_new_complaint` | BEFORE trigger | Sensitive → private | Mahir Labib | S1-05 |
| `trg_log_hash` | BEFORE trigger | Chain log hashes | Abrar Faiyaz | S3-03 |
| `trg_log_locked` | BEFORE trigger | Log is append-only | Abrar Faiyaz | S3-03 |
| `check_log_chain`, `check_log_chains_daily`, `record_chain_check` | function, procedure | On-demand and daily chain checks | Abrar Faiyaz | S3-03 |
| `complaint_timeline` | function (definer) | The log of one complaint, filtered for the viewer | Abrar Faiyaz | S3-03 |
| `verify_receipt` | function (definer) | Public receipt check | Mahir Labib | S3-03 |
| `trg_notify` | AFTER constraint trigger (deferred) | Notifications from each log entry | Eshad Bin Reza | S3-04 |
| `take_notification_emails`, `email_result` | function, procedure | Email queue with back-off | Eshad Bin Reza | S3-04 |
| `mark_notifications_read`, `set_email_preference` | procedures | Bell and email setting | Eshad Bin Reza | S3-04 |
| `trg_upvote_count` | AFTER statement trigger | Recount upvotes | Mueej Al Basit | S4-01 |
| `upvote_complaint`, `add_public_comment`, `report_abuse`, `resolve_abuse_report` | procedure, functions | Feed actions and moderation | Mueej Al Basit | S4-01 |
| `v_public_feed`, `public_timeline`, `public_comments` | view, functions (definer) | What the feed shows | Mueej Al Basit | S4-01 |
| `report_base`, `report_by_status`, `report_status_summary`, `report_backlog_ageing`, `report_hotspots`, `report_monthly_volume`, `my_complaint_counts` | functions (analytic: ROLLUP, RANK, LAG, FILTER) | Reports and profile counters | Abrar Faiyaz | S4-02 |

Course minimums (Lab 4 handout): 3 functions, 3 procedures with transaction
control, 3 triggers (at least one BEFORE, one AFTER, one statement-level), a
cursor or bulk operation, real exception handling (never
`WHEN OTHERS THEN NULL`), an audit table written by triggers, two roles with
different privileges, thousands of rows, at least 10 queries of which 5 are
analytical, views, and indexes with before/after evidence.

## Tables still to add

The 14 tables are the course schema. The SRS also names these; each arrives
as a new migration with the item that first needs it:

| Table | SRS | Item |
|---|---|---|
| `log_chain_check` | FR-AUD-04/05 | S3-03 ✓ (0026) |
| `notification` | 6.2.4 | S3-04 ✓ (0027) |
| `abuse_report` | FR-PUB-06 | S4-01 ✓ (0031) |
| `emergency_contact` | 6.2.4 | S4-03 ✓ (0034; no `user_id`: contacts are typed names, FR-EMC-01) |
| `ai_classification` | 6.2.4 | S4-04 |

## Working with migrations

- Files: `db/migrations/NNNN_short_description.sql`, four digits, next free
  number. One coherent change per file.
- `db/migrate.sh` (run by `npm run migrate`, and automatically on `npm run dev`)
  applies every file not yet recorded in `schema_migrations`, in order, each
  inside one transaction.
- **Never edit a migration that is on `main`.** Other machines and CI have
  already applied it. Write a new migration (`ALTER TABLE ...`) instead.
- Before merging, check a clean rebuild works: `npm run reset-db && npm run test:db`.
- Adding an enum value: `ALTER TYPE x ADD VALUE 'NEW';` in its own migration
  (it cannot be used in the same transaction that adds it).
- After changing tables or keys: `make er-diagram` and commit the images.

## Testing with pgTAP

- Tests live in `db/tests/NNNN_<topic>_test.sql`; run with `npm run test:db`
  (pg_prove). CI runs them on every PR.
- Each file: `BEGIN; CREATE EXTENSION IF NOT EXISTS pgtap; SELECT plan(n);`
  … `SELECT * FROM finish(); ROLLBACK;`. Everything is rolled back, so tests
  can insert freely and never depend on each other.
- Shared fixtures: start a test with `\ir fixtures.psql`. It creates two
  institutions (TUA, TUB) with users of every role, categories and one
  complaint, plus lookup helpers (`pg_temp.inst('TUA')`,
  `pg_temp.usr('student_a')`, `pg_temp.cat(...)`, `pg_temp.dept(...)`,
  `pg_temp.cmp(...)`). Do not rely on seed data: CI's database is seeded,
  but tests must not break when seeds change.
- **Run as the API does.** Tests run as the owner, which bypasses row-level
  security. To test a routine as a signed-in user, use
  `pg_temp.exec_as('student_a', <sql>)` or
  `pg_temp.value_as('reviewer_a', <query>)` (first column of the first row,
  as text). They switch to `clearissue_app` with that user's request context.
  Build the SQL with `format()` so ids are looked up before the switch:
  `SELECT pg_temp.exec_as('student_a', format('CALL withdraw_complaint(%s)', pg_temp.cmp('TUA-2026-000001')));`
- A function called in `WHERE` or `BETWEEN` may run more than once. Put a
  call with side effects in a subquery or a temp table first.
- Name the constraint you expect:
  `throws_like($$...$$, '%"ck_complaint_title"%', '...')`. A bare SQLSTATE
  (`23514`) also passes when some *other* check fails, so the test proves
  nothing. Test both sides of every boundary (e.g. 10 accepted, 9 rejected).
- Every tenant foreign key has a cross-tenant test, and `0001_schema_test`
  checks schema-wide invariants (composite tenant keys, constraint naming,
  `updated_at` triggers) that also cover future migrations.
- Each test can be checked by mutation: drop the constraint in a copy of the
  database and confirm the suite fails. At Sprint 0 every one of the 98
  constraints was confirmed this way.
- **Every function, procedure and trigger is named in a test** (TH-01):
  `npm run test:routines` (part of `npm test` and CI) lists them from the
  catalogue and fails if one appears in no file of `db/tests`. Helpers
  reached only through their callers are tested by name in
  `0023_helpers_test.sql`. The API has a role-by-endpoint access matrix and
  tenant-isolation checks in `backend/tests/test_access_matrix.py`.
- For each routine test at least: the normal path, each rule it enforces
  (`throws_ok` with the SQLSTATE), and its effect on `action_log`.
- Useful SQLSTATEs: `23505` unique, `23503` foreign key, `23514` check,
  `P0001` `RAISE EXCEPTION` default. Raise your own errors with a clear
  message and an explicit `ERRCODE` so the API can map them.

## Seed data

`db/seeds/*.sql` runs after migrations (`npm run seed`, automatic on `npm run dev`).
`0001_iut_config.sql` creates the IUT pilot institution, its departments,
the default categories (SRS 4.5) and the default SLA table (SRS 4.4). `0002_dev_users.sql` adds one active account per role (usernames
`operator`, `admin`, `authority`, `facilities`, `electrician`, `student`), all
with the password `Dev-pass-2026` (Argon2id hash in the file).
`0003_emergency_contacts.sql` adds made-up emergency contacts (two
institution-wide numbers, Facilities and the Provost Office). Seeds
must be safe to run twice (`ON CONFLICT DO NOTHING`). The 50k-row
performance dataset belongs to TH-03.

## Reference formats

**`institution.calendar`** (used by `compute_due_at`):

```json
{
  "time_zone": "Asia/Dhaka",
  "working_days": [0, 1, 2, 3, 4],
  "day_start": "09:00",
  "day_end": "17:00",
  "holidays": ["2026-12-16"]
}
```

`working_days` uses `EXTRACT(DOW ...)`: 0 = Sunday … 6 = Saturday. The
default is Sunday–Thursday, 09:00–17:00. A business day is 8 working hours.

**Default SLA hours** (seeded per category):

| Priority | Review | Resolution | Clock |
|---|---|---|---|
| URGENT | 2 | 24 | calendar hours |
| HIGH | 8 | 24 (3 business days) | working hours |
| MEDIUM | 16 | 56 (7 business days) | working hours |
| LOW | 24 | 112 (14 business days) | working hours |

Sensitive categories always use calendar hours (FR-SLA-04).

**`complaint.preferred_slots`**: JSON array of up to 3
`{"start": "<ISO timestamp>", "end": "<ISO timestamp>"}` (FR-SUB-05).

**`complaint.public_ref`**: `<short_code>-<YYYY>-<6-digit sequence>`, e.g.
`IUT-2026-000123`.
