# Progress log

Developers work on this project one after another, so this file is the
hand-over. **Read the latest entries before you start. Add an entry when you
finish a piece of work** (newest at the top), in the same PR as the work.

Each entry: date, backlog ID, who, what was delivered, what is *not* done or
was decided, and what the next person should know.

---

## 2026-12-03 · Sprint 1 complete (S1-01 – S1-05)

**Who**: Eshad Bin Reza.

**Delivered**

- S1-03 · Security base (`0012_access_control`): API connects as a second
  role, `clearissue_app` (no DELETE except skill links, no access to the
  sign-in tables). Row-level security on every tenant table, driven by
  `start_request()` setting the user, institution and role per transaction;
  `require_role()` in every changing routine; refused requests logged as
  `ACCESS_DENIED`. Argon2id passwords, opaque session tokens in an
  HttpOnly/Secure/SameSite=Lax cookie (only the SHA-256 stored). One error
  contract from SQLSTATE to HTTP (`backend/app/errors.py`,
  `docs/database.md` "Error codes").
- S1-02 · Accounts (`0010_auth_tables`, `0013_auth_routines`): sign-up
  with institutional email domain and privacy consent, 6-digit emailed code
  (10 min, 5 attempts, 60 s resend), sign-in by email or username with a
  15-minute lock after 5 failures, password reset link (30 min), sign out
  and sign out of all devices. Mailpit catches email in development
  (http://localhost:8025).
- S1-01 · Admin (`0014_admin_routines`): Platform Operator creates an
  institution with its domains and first Admin (invitation link). Institution
  Admin console (`/admin`): departments, categories (sub-categories,
  sensitive flag, default department, default SLA rows), staff invitations
  with role, department, skills and sensitive-reviewer flag, deactivation.
  Every change logged as CONFIG_CHANGED with old and new values.
- S1-04 · New Complaint form (`/complaints/new`, `0011_attachments`): field
  rules on both sides, category examples, up to 5 photos/videos/PDFs and one
  voice message (recorded in the browser, max 3 minutes). The API checks the
  real file type from its bytes, removes EXIF/GPS and video metadata
  (images re-encoded, HEIC → JPEG; ffmpeg for audio/video).
- S1-05 · Filing (`0015_complaint_filing`): `submit_complaint` stores
  revision 1, the readable ID (`IUT-2026-000123`) and a SHA-256 receipt
  hash, emails the receipt; sensitive categories forced Private
  (`trg_new_complaint`); 10 complaints per 24 h; edit (kept as revisions)
  and withdraw while SUBMITTED; "My complaints" home, detail and receipt
  pages.
- Development accounts, one per role, password `Dev-pass-2026`
  (`db/seeds/0002_dev_users.sql`, listed in the README).

**Verified**: `make reset-db`, `make lint`, `make test`: 395 pgTAP tests
(10 files) and 47 pytest tests pass. Mutation run on the 27 Sprint 1
constraints: every one is caught. End to end through the web origin with
curl: sign-up → code from Mailpit → verify → filing with attachments →
receipt email; each role lands on the right screen and gets the right
"not for you" message or 404.

**Not done / decisions**

- The UI was **not checked visually in a browser** this sprint (only through
  rendered HTML). Do a click-through on a phone-sized window before the demo.
- Endpoints take the connection as `conn: Conn` (`app/db.py`), which commits
  *before* the response is sent. FastAPI's default commits afterwards, and a
  sign-in followed at once by a page load sometimes saw no session
  (architecture decision 11).
- Staff can read every complaint of their institution at the row level;
  private/anonymous rules for staff and the public feed are S3-05/S4-01.
- Attachments are recorded as `NOT_SCANNED`; malware scanning is TH-03.
- No warning when leaving a half-filled New Complaint form; no rate limit on
  sign-up attempts per IP (only per email). Add if the team wants them.
- Staff home pages are placeholders until their Sprint 2 screens.
- `COOKIE_SECURE=false` (api environment) is needed only if the app is served over plain HTTP
  on a host other than localhost.

**Next**: Sprint 2. S2-01 (review queue and `review_complaint`) first; S2-03
(`assign_work_order`, `worker_load`, `suggest_worker`) builds on it.

---

## 2026-12-02 · Sprint 0 complete (S0-01, S0-02)

**Who**: Eshad Bin Reza.

**Delivered**

- S0-01 · Repository set up: Docker Compose stack (PostgreSQL 16 + pgTAP,
  migration runner, FastAPI, Next.js 16), `Makefile` for every task, GitHub
  Actions CI (ruff, eslint, tsc, pgTAP, pytest, web build), PR and issue
  templates, and `scripts/github/setup-board.sh` to create the labels,
  sprint milestones, backlog issues and the Projects board.
- S0-02 · The 14-table schema as nine numbered migrations
  (`db/migrations/0001`–`0009`), with tenant-safe composite foreign keys and
  the single-row business rules as named CHECK constraints. 177 pgTAP tests
  (`db/tests/`) that name the constraint they expect; a mutation run
  (dropping each of the 98 constraints in turn) confirmed every one is
  covered. IUT seed: 11 departments, 16 categories, 64 SLA rows. Final
  ER diagram generated from the live schema (`docs/er-diagram.png`,
  `make er-diagram`). Wireframes for 11 key screens (`docs/wireframes/`).
- Documentation: `CLAUDE.md`, `CONTRIBUTING.md`, `docs/*`.

**Verified**: `make up` from scratch; `make test` (177 pgTAP + pytest) and
`make lint` pass; web → API → database round trip shows the schema version
on the home page.

**Not done / decisions**

- The GitHub Projects board and issues are not created yet: run
  `scripts/github/setup-board.sh` once with the GitHub CLI (see the script
  header), then assign issues to each owner's GitHub account.
- Enable branch protection on `main` (require PR + green CI) in the GitHub
  settings; see CONTRIBUTING.md.
- Full names allow "." as well as the SRS characters, because "Md." is a
  common name prefix in Bangladesh. Update the SRS if the team agrees.
- Indexes beyond keys are deliberately absent until S3-05 (see
  `docs/database.md`, decision 10).
- `action_log` hashes and complaint SLA deadlines are nullable until their
  routines exist (S3-03, S3-02).

**Next**: Sprint 1. S1-01 (institution admin) and S1-03 (security base: DB
roles, row-level security, sessions) come first, since S1-02, S1-04 and
S1-05 build on them.
