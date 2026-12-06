# Architecture

ClearIssue is a multi-tenant web application: one deployment serves many
institutions, each fully isolated (SRS 1.2). It is built for two courses at
once: CSE 4508 (RDBMS Programming Lab, marks the **database**) and CSE 4510
(Software Development Lab, marks the **product and process**).

## Stack

| Layer | Technology | Where |
|---|---|---|
| Database | PostgreSQL 16, PL/pgSQL, pgcrypto, pgTAP | `db/` |
| API | Python 3.12, FastAPI, Pydantic, psycopg 3 (no ORM) | `backend/` |
| Web | Next.js 16 (App Router), React 19, TypeScript, Tailwind CSS 4 | `frontend/` |
| Local runtime | Docker Compose | `docker-compose.yml` |
| CI | GitHub Actions: ruff, eslint, tsc, pgTAP, pytest, next build | `.github/workflows/ci.yml` |
| Tracking | GitHub Projects board + issues per backlog item | `scripts/github/setup-board.sh` |
| Demo hosting | One cloud VM with HTTPS and backups | FD-01 |

## The one principle: the database owns the rules

> "Rules in database. Fast app development. Our trade-off: database first;
> API only calls it." (SWE proposal, slide 10)

```
 Browser ──► Next.js (web) ──/api/*──► FastAPI (api) ──SQL──► PostgreSQL
              UI, forms,               auth, sessions,         constraints, triggers,
              client-side              input shape checks,     functions, procedures,
              validation               calls routines,         row-level security,
              for UX only              maps errors to HTTP     action log
```

- **PostgreSQL** enforces every business rule: states and transitions, SLA
  maths, assignment, privacy, the audit log. A rule is "done" only when the
  database rejects a violation, whatever client sends it (Lab 4 handout:
  "Validation by constraints and triggers, not by the front end").
- **FastAPI** is thin. It authenticates the user, checks the shape of the
  input with Pydantic, calls one procedure or query inside one transaction,
  and turns database errors into HTTP responses (constraint → 422 with a
  field message, permission → 403, invalid transition → 409). It holds no
  business logic of its own.
- **Next.js** renders the UI. It validates forms too, but only so users get
  instant feedback (FR-SUB-06); the server is the authority.

Why no ORM: the API mostly calls PL/pgSQL routines and hand-written queries
whose SQL the team must be able to explain in the viva. Plain SQL through
psycopg keeps that SQL visible.

## Request flow

1. The browser calls `/api/v1/...` on the web origin (`localhost:3000`).
2. Next.js rewrites `/api/*` to FastAPI (`next.config.ts`). Cookies therefore
   stay first-party, which secure session cookies need (NFR-SEC-04, S1-03).
   Server components may also call FastAPI directly at `API_INTERNAL_URL`.
3. FastAPI gets a pooled connection (`conn: Conn` from `app/db.py`); the
   request runs in one transaction that commits on success and rolls back on
   error, **before** the response is sent.
4. If the endpoint needs a user (`user: User` from `app/session.py`), the
   API calls `start_request()` with the hash of the session cookie. The
   database checks the session and stores the user, institution and role for
   this transaction, so row-level security, `require_role` and `log_action`
   know who is acting ([database.md](database.md#roles-row-level-security-and-the-request-context)).
5. The endpoint calls a routine. A database error comes back as JSON
   `{"detail", "field", "code"}` with the HTTP status from the SQLSTATE
   (`app/errors.py`, [database.md](database.md#error-codes)).

## Accounts and sessions (S1-02, S1-03)

- Passwords: Argon2id (`app/security.py`). The database never sees a
  password, so the password rule (8–128 characters, a letter and a digit,
  not a common password) is checked in the API.
- Sessions: a random 256-bit token in the `clearissue_session` cookie
  (HttpOnly, Secure, SameSite=Lax, Path=/). Local development over http
  drops Secure (`COOKIE_SECURE=false` in `docker-compose.yml`), because
  Safari refuses Secure cookies on `http://localhost`. The database stores only its
  SHA-256. Complainants: 24 hours, or 7 days with "keep me signed in";
  staff: at most 12 hours and 30 minutes idle.
- Codes and links: sign-up codes, reset links (30 minutes) and invitation
  links (7 days) are emailed; only hashes are stored. Answers to "resend
  code" and "forgot password" are the same whether or not the email has an
  account.
- Email: SMTP. In development every email goes to Mailpit
  (http://localhost:8025); in tests to `app.email.outbox`.
- CSRF: the cookie is SameSite=Lax, so browsers do not send it with a POST
  or PUT from another site, and no GET endpoint changes anything.

## Attachments (S1-04)

`app/files.py` reads each file's type from its first bytes, re-encodes
images without metadata (EXIF and GPS gone; HEIC becomes JPEG), copies
videos and voice messages through ffmpeg without metadata and measures their
length with ffprobe. Files are stored under random names in `UPLOAD_DIR`
(a docker volume); the `attachment` row holds the name, type, size, length
and SHA-256. If anything in the request fails, the saved files are removed
and the transaction is rolled back. Malware scanning (NFR-SEC-07) is not
done yet: every file is recorded as `NOT_SCANNED` (TH-03).

## Repository layout

```
.
├── CLAUDE.md                 instructions for Claude Code sessions
├── CONTRIBUTING.md           workflow, branches, PRs, definition of done
├── package.json              every common command (`npm run dev`, `npm test`, ...)
├── Makefile                  the same commands as make targets (CI uses them)
├── docker-compose.yml        db, migrate, api, web
├── db/
│   ├── Dockerfile            postgres:16 + pgTAP + pg_prove
│   ├── migrate.sh            applies db/migrations in order
│   ├── seed.sh               loads db/seeds
│   ├── migrations/           NNNN_*.sql, never edited once merged
│   ├── seeds/                development data
│   └── tests/                pgTAP tests
├── backend/
│   ├── app/
│   │   ├── main.py           FastAPI app, mounts /api/v1
│   │   ├── config.py         settings from environment
│   │   ├── db.py             connection pool, `Conn` dependency
│   │   ├── session.py        `User` dependency: who is asking (start_request)
│   │   ├── errors.py         database errors -> HTTP responses
│   │   ├── security.py       Argon2id, tokens, password rule
│   │   ├── email.py          SMTP (Mailpit in dev, outbox in tests)
│   │   ├── files.py          upload checks, metadata removal
│   │   └── api/v1/           one module per feature area (routers)
│   └── tests/                pytest
├── frontend/
│   └── src/
│       ├── app/              routes (App Router)
│       ├── components/       shared components
│       ├── lib/              API helpers, types, validation, formatting
│       └── proxy.ts          sends signed-out visitors to /sign-in
├── docs/                     everything a new developer needs (start at README)
└── scripts/                  ER diagram, wireframe rendering, GitHub board setup
```

## Where new code goes

| You are adding… | Put it in… |
|---|---|
| A table, column, constraint | a new `db/migrations/NNNN_*.sql` |
| A function, procedure or trigger | a new migration (`CREATE OR REPLACE` to change it later), plus `db/tests/` |
| A view or analytical query used by reports | a migration (views) or the API module that serves it |
| An endpoint | `backend/app/api/v1/<area>.py`, registered in `api/v1/__init__.py`, plus `backend/tests/` |
| Request/response models | next to the endpoint (Pydantic), until an area grows large enough for its own `schemas.py` |
| A page | `frontend/src/app/<route>/page.tsx` (see [frontend.md](frontend.md)) |
| A shared UI piece | `frontend/src/components/` |

## Decisions log

Short records of choices that are easy to second-guess later. Add new ones at
the bottom with the date.

1. **2026-12-02 · Database-first, no ORM.** See above.
2. **2026-12-02 · Synchronous psycopg in `def` endpoints.** FastAPI runs them
   in a thread pool. Simpler to read and explain than async, and fast enough
   for the demo load. Revisit only with load-test evidence (TH-03).
3. **2026-12-02 · Web proxies the API (`/api/*` rewrite).** One origin for
   the browser: no CORS, first-party cookies.
4. **2026-12-02 · Everything runs in Docker for development.** The only
   requirement on a laptop is Docker. Host installs (`npm ci`,
   a Python venv) are optional, for editor tooling.
5. **2026-12-02 · Database exposed on host port 5433.** Avoids clashing with a
   locally installed PostgreSQL on 5432.
6. **2026-12-02 · The web container builds into `.next-docker`.** Keeps its
   root-owned files away from the host's `.next`.
7. **2026-12-02 · No extra indexes before S3-05.** Needed for honest
   before/after `EXPLAIN ANALYZE` evidence ([database.md](database.md)).
8. **2026-12-02 · The 14 tables first, the rest later.** Attachments,
   notifications, emergency contacts, AI suggestions and auth tokens are added
   by the items that need them ([database.md](database.md#tables-still-to-add)).
9. **2026-12-03 · The API logs in as `clearissue_app`.** A second database
   role without DELETE and under row-level security, so a bug in the API
   cannot cross institutions or erase history.
10. **2026-12-03 · Opaque session tokens, not JWTs.** A session row can be
    revoked at once (sign out everywhere, deactivation, password reset); a
    JWT stays valid until it expires.
11. **2026-12-03 · Commit before the response (`Depends(get_conn,
    scope="function")`).** With FastAPI's default the commit runs after the
    response is sent, and the browser's next request could miss what the
    last one wrote (found in testing: sign-in followed at once by a page
    load).
12. **2026-12-03 · The browser posts forms straight to the API.** Client
    components `fetch('/api/v1/...')` rather than using Next.js server
    actions: the rules and error messages already live behind the API, and
    uploads of up to 50 MB would hit server-action body limits. The Next.js
    proxy skips `/api` for the same reason (proxy buffers bodies up to
    10 MB).
13. **2026-12-03 · Expired review claims are released lazily.** No
    scheduler yet: `release_expired_claims` runs when a reviewer opens the
    queue and before each claim, which is exactly when a stale claim would
    matter. The SLA job of S3-02 can call it too.
14. **2026-12-03 · The responsible user at approval is the department's
    least-busy Management user.** BR-08 needs one from APPROVED on; the SRS
    does not say which. Approval is refused while a department has no active
    Management user, so a complaint never waits with nobody responsible.
15. **2026-12-03 · Any priority may be set at approval.** BR-12 limits
    priority changes once work is under way; at approval the reviewer is
    setting it for the first time.
16. **2026-12-03 · Marking fixed closes the work order.** The order is DONE
    and the complaint AWAITING_VERIFICATION; if the complainant rejects the
    fix (S3-01), Management assigns a new order. Reassigning from
    IN_PROGRESS goes back to ASSIGNED; S3-01's transition table must allow
    both moves.
17. **2026-12-04 · `npm run dev` is the way to start.** A root
    `package.json` wraps Docker Compose (`scripts/compose.mjs`), so the team
    needs only Docker and Node, also on Windows without `make`. The stack
    still runs in Docker (decision 4); the `Makefile` keeps the same targets
    for CI and for those who prefer it.
18. **2026-12-04 · A re-review goes back to the queue.** SRS 4.2 lists
    DISCARDED → UNDER_REVIEW, but UNDER_REVIEW needs a claiming reviewer and
    BR-04 needs a *different* one. So a re-review returns the complaint to
    SUBMITTED, and `claim_complaint` refuses the reviewer who discarded it.
    A rejected fix reopens the same work order, so the same worker carries on.
19. **2026-12-04 · One scheduler process for everything time-driven.** The
    `worker` service (`backend/app/worker.py`) calls `run_timers()` every
    minute: expired claims, auto-close, SLA warnings and escalation, the
    daily log-chain check, and it sends queued notification emails. The
    rules stay in the database; `run_timers` is SECURITY DEFINER and acts as
    the SYSTEM actor.
20. **2026-12-04 · No generic `trg_audit`.** Every routine already writes
    exactly one `action_log` entry with `log_action`, with the details that
    matter for that action. A trigger on every table would log each change
    a second time with less meaning, so S3-03 adds the hash chain and the
    append-only lock but no audit trigger.
21. **2026-12-04 · Notifications come from the action log, by polling.**
    Every event in SRS Table 11 is already a log entry, so a trigger on
    `action_log` (deferred to commit, so it sees the finished change) writes
    the notifications; no routine has to remember to notify. The bell polls
    every 5 seconds instead of keeping a WebSocket open: it meets the
    5-second target, needs no extra server, and is easy to explain. The
    scheduler sends emails every 5 seconds with retries decided in the
    database. Security emails (new sign-in, lockout) are not part of this
    yet; password-reset links already go by email.

22. **2026-12-06 · Rate limits are counted in the database, per client
    address.** `check_rate_limit` (0035) holds the table of limits and a
    fixed-window counter per bucket and address; the API names the bucket
    in a route dependency and commits the count before the request goes on,
    so failed attempts count. Comments are limited per author by a trigger.
    The address is the first `X-Forwarded-For` entry. The Next.js rewrite
    passes that header through but does not add one, so in development every
    browser shares the web container's address. The HTTPS proxy of the
    deployment (FD-01) must set `X-Forwarded-For` to the real client address
    and overwrite any value the client sent.
23. **2026-12-06 · Reports read a definer function that scopes the rows.**
    The Institution Admin has no working scope on complaint rows (0028), so
    `report_base` (SECURITY DEFINER) checks the role and picks the admin's
    institution or the manager's department; the report functions on top
    are plain analytic SQL and return counts only, never complaints.
