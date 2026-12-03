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
2. [The 14 tables](#the-14-tables)
3. [Design decisions](#design-decisions)
4. [Rules: where each one is enforced](#rules-where-each-one-is-enforced)
5. [Routine roadmap](#routine-roadmap)
6. [Tables still to add](#tables-still-to-add)
7. [Working with migrations](#working-with-migrations)
8. [Testing with pgTAP](#testing-with-pgtap)
9. [Seed data](#seed-data)
10. [Reference formats](#reference-formats)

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
10. **No indexes beyond keys yet.** The course requires before/after
    `EXPLAIN ANALYZE` evidence for the performance feature. Indexes are added
    by S3-05 and TH-03 against 50k seeded rows, with the plans recorded in the
    report. (Exception: `uq_work_order_one_active` is a rule, not a speed-up.)
11. **`entry_hash` and `prev_hash` are nullable for now.** `trg_log_hash`
    (S3-03) fills them; the same migration makes them `NOT NULL`.
12. **`review_due_at` and `resolution_due_at` are nullable for now.**
    `compute_due_at` (S3-02) fills them.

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
| `worker_skill.user_id` is a WORKER | trigger or procedure | S1-01 |
| Email domain is allowed for the institution (FR-AUTH-02) | sign-up procedure | S1-02 |
| Tenant isolation on reads (NFR-SEC-08) | row-level security policies, DB roles | S1-03 |
| Sensitive category forces PRIVATE (FR-SUB-04, BR-06) | `trg_new_complaint` | S1-05 |
| Edits only while SUBMITTED, kept as revisions (BR-02) | `submit_complaint` / edit procedure | S1-05 |
| Sensitive complaints only to designated reviewers (FR-REV-07) | review procedure | S2-02 |
| One responsible user from APPROVED on (BR-08) | `assign_work_order`, `review_complaint` | S2-03 |
| No reviewing/assigning your own complaint (BR-11) | `review_complaint`, `assign_work_order` | S2-01, S2-03 |
| Only valid status transitions (FR-SLA-01, 4.2) | `can_transition`, `trg_status_guard` | S3-01 |
| Reopen within 7 days, at most twice (BR-05) | `reopen_complaint` | S3-01 |
| SLA deadlines and escalation (4.4) | `compute_due_at`, `sla_used_pct`, `escalate_overdue` | S3-02 |
| Log is append-only and hash-chained (FR-AUD-02/03) | `trg_log_locked`, `trg_log_hash`, `trg_audit` | S3-03 |
| Upvote once, not your own, public only (FR-PUB-04) | trigger; `trg_upvote_count` keeps `upvote_count` | S4-01 |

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
| `can_transition` | function | Is this status change allowed? | Zahin Ahmed | S3-01 |
| `verify_log_chain` | function | First tampered log entry | Abrar Faiyaz | S3-03 |
| `trg_status_guard` | BEFORE trigger | Block invalid status moves | Zahin Ahmed | S3-01 |
| `trg_new_complaint` | BEFORE trigger | Sensitive → private | Mahir Labib | S1-05 |
| `trg_log_hash` | BEFORE trigger | Chain log hashes | Abrar Faiyaz | S3-03 |
| `trg_log_locked` | BEFORE trigger | Log is append-only | Abrar Faiyaz | S3-03 |
| `trg_audit` | AFTER trigger | Write the audit row | Abrar Faiyaz | S3-03 |
| `trg_upvote_count` | AFTER statement trigger | Recount upvotes | Mueej Al Basit | S4-01 |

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
| session / OTP / password-reset tokens | FR-AUTH-03/05/06 | S1-02 |
| `attachment` | 6.2.4 | S1-04 |
| `notification` | 6.2.4 | S3-04 |
| `emergency_contact` | 6.2.4 | S4-03 |
| `ai_classification` | 6.2.4 | S4-04 |

## Working with migrations

- Files: `db/migrations/NNNN_short_description.sql`, four digits, next free
  number. One coherent change per file.
- `db/migrate.sh` (run by `make migrate`, and automatically on `make up`)
  applies every file not yet recorded in `schema_migrations`, in order, each
  inside one transaction.
- **Never edit a migration that is on `main`.** Other machines and CI have
  already applied it. Write a new migration (`ALTER TABLE ...`) instead.
- Before merging, check a clean rebuild works: `make reset-db && make test-db`.
- Adding an enum value: `ALTER TYPE x ADD VALUE 'NEW';` in its own migration
  (it cannot be used in the same transaction that adds it).
- After changing tables or keys: `make er-diagram` and commit the images.

## Testing with pgTAP

- Tests live in `db/tests/NNNN_<topic>_test.sql`; run with `make test-db`
  (pg_prove). CI runs them on every PR.
- Each file: `BEGIN; CREATE EXTENSION IF NOT EXISTS pgtap; SELECT plan(n);`
  … `SELECT * FROM finish(); ROLLBACK;`. Everything is rolled back, so tests
  can insert freely and never depend on each other.
- Shared fixtures: start a test with `\ir fixtures.psql`. It creates two
  institutions (TUA, TUB) with users, categories and one complaint, plus
  lookup helpers (`pg_temp.inst('TUA')`, `pg_temp.usr('student_a')`,
  `pg_temp.cat(...)`, `pg_temp.dept(...)`, `pg_temp.cmp(...)`). Do not rely
  on seed data: CI's database is seeded, but tests must not break when seeds
  change.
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
- For each routine test at least: the normal path, each rule it enforces
  (`throws_ok` with the SQLSTATE), and its effect on `action_log`.
- Useful SQLSTATEs: `23505` unique, `23503` foreign key, `23514` check,
  `P0001` `RAISE EXCEPTION` default. Raise your own errors with a clear
  message and an explicit `ERRCODE` so the API can map them.

## Seed data

`db/seeds/*.sql` runs after migrations (`make seed`, automatic on `make up`).
`0001_iut_config.sql` creates the IUT pilot institution, its departments,
the default categories (SRS 4.5) and the default SLA table (SRS 4.4). Seeds
must be safe to run twice (`ON CONFLICT DO NOTHING`). Users are seeded from
S1-02 on, once the API can hash passwords; the 50k-row performance dataset
belongs to TH-03.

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
