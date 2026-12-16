# Progress log

Developers work on this project one after another, so this file is the
hand-over. **Read the latest entries before you start. Add an entry when you
finish a piece of work** (newest at the top), in the same PR as the work.

Each entry: date, backlog ID, who, what was delivered, what is *not* done or
was decided, and what the next person should know.

---

## 2026-12-16 · Forum-style UI and threaded comments (S4-01 follow-up)

**Who**: Mueej Al Basit (branch `mueej/reddit-ui`).

**Delivered**

- **New look for the whole app** (`docs/ui-guidelines.md` rewritten): grey
  page with white cards, a white top bar (logo, search over the public
  feed, bell, "New complaint" and the profile for complainants), blue pill
  buttons, IBM Plex Sans, new tokens `page`, `brand`, `upvote`,
  `upvote-fg`; on a desktop a left navigation column (the bottom navigation
  stays on phones, UI-01). Staff consoles sit on one white sheet; the
  sign-in screens on a white card.
- **Feed** (`/public`): post cards with an upvote column, `c/Category •
  Posted by … • 3h ago`, Hot / New / Top tabs (Hot is the default), a
  sidebar of categories and statuses (a "Filter" menu with search on
  phones). `/public/[id]`: the post, status history and details beside it,
  threaded comments with Reply, "OP" for the complainant.
- **Threaded comments** (migration 0037): `comment.parent_comment_id` with a
  tenant-composite FK and `ck_comment_parent`; `add_public_comment` takes
  the comment it replies to (it must be a visible public comment of the
  same complaint, else P0002); `public_comments` returns
  `parent_comment_id`. pgTAP `0024_comment_replies_test.sql`; pytest
  `test_reply_to_a_comment`, `test_hot_sort`.
- **Hot sort** in `GET /public/complaints?sort=hot`: `(upvotes + 1) / (age
  in hours + 2)^1.5`. No index (it changes with the clock); 12 ms on the
  bulk data, 45 ms through the view (`docs/performance.md`, Q13).

- **Notion-like restyle** (same day, after feedback that the first version
  looked dated): white canvas, warm `sidebar` (desktop navigation with logo
  and search), warm text `#37352f`, hairline borders, soft status and
  category tags, Inter, links as text with a soft underline, and subtle
  motion (`animate-fade-in`, `animate-rise`, `animate-pop`, all behind
  `motion-safe:`).
- **Layout simplified** (same day): the search is in the centre of an
  always-visible top bar; the sidebar is gone and Home / Public / Emergency
  / Profile are a fixed bottom bar on every screen size, with bottom
  padding so nothing is hidden under it; the feed is just the posts, with
  Hot / New / Top and a Filter menu (categories, statuses) and removable
  filter tags. Upvotes stay one-way (no undo, no downvote).

**Verified**: `npm run lint`, `npm run reset-db`, `npm test` (838 pgTAP in
24 files, all 150 routines covered, 164 pytest), `npm run test:e2e`; every
screen checked in the browser at 1366 px and 390 px.

**Not done / decided**

- This replaces the prototype look that SRS 8.1.3 refers to; **the team
  should agree** before it is merged, and the SRS/report should say the
  design changed.
- `docs/wireframes/` still show the first prototype.
- `docs/er-diagram.*` not regenerated (graphviz is not installed here); run
  `make er-diagram` for the new `comment.parent_comment_id`.
- There is no downvote on purpose: an upvote means "this affects me too"
  (FR-PUB-04).

**Next**: team review of the new look; regenerate the ER diagram; FD-01.

---

## 2026-12-06 · Sprints 3 and 4 and most of hardening (S3-01 – S3-05, S4-01 – S4-03, TH-01, TH-02, TH-03)

**Who**: Mahir Labib (on branch `mahir`, one commit per item; the backlog
owners should read the code credited to them before the viva).

**Delivered**

- **S3-01 – S3-05** (migrations 0024–0029): the lifecycle state machine and
  scheduler, SLA deadlines and escalation, the hash-chained append-only log
  with timeline and public receipt check, notifications (bell and emails with
  retries), privacy in the row policies, and the indexes with before/after
  evidence (`docs/performance.md`).
- **S4-01 Public feed** (0030–0031): approved, public, non-sensitive
  complaints for every member (`/public`, `/public/[id]`), search, status and
  category filters, newest or most upvoted, "me too" upvotes (statement-level
  `trg_upvote_count`), a Trending badge at the institution's threshold,
  public comments, abuse reports, and the Authority's moderation queue
  (`/review/moderation`: hide comment, make private, dismiss). The 0028
  policies were split so that seeing a complaint in the feed never allows
  changing it.
- **S4-02 Reports** (0032): `report_base` (definer; admin = institution,
  Management = department) and analytic queries on top of it: R1 by status
  and a department × category ROLLUP, R3 backlog ageing by escalation level,
  the top 10 hotspots (RANK), the monthly volume (LAG). Counts of sensitive
  categories below 5 are "<5". `/reports` for Management and the admin;
  counters on `/profile`.
- **S4-03 Emergency contacts** (0033–0034): `emergency_contact` with E.164
  numbers, duty hours ("24/7" or weekly windows), consent for personal
  numbers, one primary per department, 90-day confirmation; `/emergency`
  (999 banner, search, on duty first, Call is logged, Copy) with add, edit,
  deactivate and confirm for the admin and Management. Seed contacts in
  `db/seeds/0003_emergency_contacts.sql`.
- **TH-03 (part)** (0035–0036): rate limits counted in the database per
  client address (sign-in 10/min, sign-up, email codes, password links,
  receipt check) and per author for comments; `ix_comment_author` with
  EXPLAIN evidence (Q11), report timing (Q12).
- **TH-01**: `backend/tests/test_access_matrix.py` (every role × every
  screen's endpoint, signed-out 401, tenant isolation), and
  `npm run test:routines` (in `npm test` and CI): every function, procedure
  and trigger is named in a pgTAP test; `0023_helpers_test.sql` covers the
  helpers that were tested only through their callers.
- **TH-02 (part)**: `e2e/` with Playwright; `npm run test:e2e` takes one
  complaint from filing to closed through the real screens, one role at a
  time.

**Verified**: `npm run lint`, `npm run reset-db`, `npm test` (829 pgTAP in
23 files, all 150 routines covered, 162 pytest) and `npm run test:e2e`
pass. The feed, moderation, reports and emergency screens were checked in
the browser.

**Not done / decisions**

- AI (S4-04, S4-05) is left for later, as agreed. FD-01 (cloud VM) not done.
- TH-02: the usability test with 10 users, and the responsive and
  accessibility checks, need people; only the Playwright test exists.
- TH-03: no OWASP scan yet, and attachments are still `NOT_SCANNED`.
- Rate limits count per `X-Forwarded-For` address. The Next.js rewrite
  passes that header through but does not add one, so FD-01's HTTPS proxy
  must set it (architecture decision 22). In development every browser
  shares one address.
- Emergency contacts are typed names, not links to staff accounts; FR-EMC-07
  (contact on the complaint form), FR-EMC-11 (file after a call) and
  FR-EMC-12 (offline cache) are Should items not built.
- Reports: no CSV/PDF export and no R2, R4, R6 or R7 yet (Release 2 in the SRS).
- `docs/er-diagram.dot` is regenerated but the PNG/SVG need graphviz:
  run `make er-diagram` on a machine that has it.
- `npm run test:db` assumes a freshly reset database; after
  `npm run seed:bulk`, run `npm run reset-db` before testing.

**Next**: S4-04/S4-05 (AI), then FD-01 (deploy with an HTTPS proxy that sets
`X-Forwarded-For`), the OWASP scan, and the usability test.

---

## 2026-12-04 · `npm run dev` for the whole stack (tooling)

**Who**: Mahir Labib.

**Delivered**

- A root `package.json` with the everyday commands: `npm run dev`
  (everything, logs in the terminal, Ctrl+C stops), `npm start` / `npm stop`
  / `npm run logs`, `npm test` (`test:db`, `test:api`), `npm run lint`,
  `format`, `migrate`, `seed`, `reset-db`, `psql`. They run Docker Compose
  through `scripts/compose.mjs`, which sets your user ID like the Makefile
  does. You need only Docker and Node; no `make`.
- README, CLAUDE.md, CONTRIBUTING and `docs/` now show the npm commands
  (architecture decision 17).
- Fix: signing in on Safari left you on the sign-in page (the API said 200,
  but Safari drops a Secure cookie on `http://localhost`). Development now
  sets `COOKIE_SECURE=false` in `docker-compose.yml`; pytest still checks
  the production cookie (Secure).

**Verified**: `npm start`, `npm test` (527 pgTAP, 56 pytest) and
`npm run lint` pass; the web app and API answer.

**Not done / decisions**: the `Makefile` stays (CI uses it; `make
er-diagram` has no npm script because it needs graphviz on the host).

**Next**: unchanged, Sprint 3 (S3-01, then S3-02).

---

## 2026-12-03 · Sprint 2 complete (S2-01 – S2-05), and Sprint 1 fixes

**Who**: Eshad Bin Reza.

**Sprint 1 fixes**

- The email domain is now checked for every account, not only at sign-up:
  the first Admin of a new institution and invited staff were accepted with
  any address (`0016_email_domain_rule`, `trg_app_user_email_domain`; the
  Platform form also checks it as you type).
- The "New complaint" button on the home page is centred.
- The development database was reset (`make reset-db`): only IUT and the six
  development accounts remain.

**Delivered**

- Who may work on a complaint (`0018`): `can_access_complaint` (complainant;
  Complaint Authority, sensitive categories only for sensitive-case
  reviewers; Management of its department; the assigned worker). Comments,
  work orders and review decisions now follow the complaint under row-level
  security; internal notes are hidden from complainants.
  `add_working_hours` walks the institution's calendar (time zone, working
  days, hours, holidays) for the 4-working-hour claim; S3-02's
  `compute_due_at` should build on it.
- S2-01 · Review queue (`/review`, `0020`): oldest first, claim (locked to
  one reviewer, released after 4 working hours), release, approve with
  corrections to category, department and priority, or discard with a
  reason code (shown to the complainant).
- S2-02 · Sensitive complaints only reach designated reviewers; a reviewer
  makes a public complaint private with a logged reason; after review starts
  the complainant adds amendments (text and up to 5 more files) instead of
  editing.
- S2-03 · Routing and assignment (`0019`): approval routes to the
  department and makes its least-busy Management user responsible;
  `worker_load`, `eligible_workers` (skill for the category or its parent),
  `suggest_worker` (lowest load, then longest without work); "no capacity"
  flag; automatic assignment where the department has `auto_assign`;
  `assign_work_order` (assign, reassign with a note) and
  `unassign_work_order`. BR-08 is a constraint (`ck_complaint_responsible`).
- S2-04 · Management dashboard (`/manage`: stat bar, filters, search,
  assign/reassign/unassign dialogs) and worker tasks (`/tasks`: start, mark
  fixed with a note and up to 3 photos → AWAITING_VERIFICATION).
- S2-05 · The private thread on `/complaints/[id]` for everyone with access
  (`0021`): messages with up to 3 files, internal notes for staff, edit own
  message for 5 minutes (earlier text logged), "Complainant" instead of the
  name on anonymous complaints for Management and Workers.
- Views `v_complaint_overview` and `v_my_work_orders` (`0022`,
  `security_invoker`).

**Verified**: `make reset-db`, `make lint`, `make test`: 527 pgTAP tests
(13 files) and 56 pytest tests pass. Mutation run on the three new
constraints: every one is caught. End to end through the web origin with the
development accounts: file → claim → approve → assign → start → messages,
internal note, amendment → mark fixed with a photo, and a discard; each
page checked in the rendered HTML, including that the student never receives
the internal note and the manager never receives the anonymous student's
name.

**Not done / decisions** (see architecture decisions 13–16)

- Still **not checked visually in a browser**: click through `/review`,
  `/manage` and `/tasks` before the demo.
- Expired claims are released when the queue is opened or a claim is made
  (no scheduler).
- Notifications for assignment and messages are S3-04; SLA deadlines
  (`review_due_at`, `resolution_due_at`, so "Breached" stays 0) are S3-02;
  accepting or rejecting a fix is S3-01. Reassigning from IN_PROGRESS goes
  back to ASSIGNED; S3-01's transition table must allow it.
- "Ask the complainant for information" (FR-COM-03) is not built; reviewers
  can write in the thread.
- Staff can still read all complaint rows of their institution directly;
  the screens and routines use `can_access_complaint`. Moving it into the
  row-level policies is S3-05.
- Queue tabs and dashboard filters are not kept in the URL.

**Next**: Sprint 3. S3-01 (state machine, `resolve_complaint`,
`reopen_complaint`) first; S3-02 builds the SLA deadlines on
`add_working_hours`.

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
