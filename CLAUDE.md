# ClearIssue: instructions for Claude

ClearIssue is a multi-tenant complaint management system for universities
(pilot: IUT), built by Team BaseData for two courses: CSE 4508 RDBMS (marks
the **database**) and CSE 4510 Software Development (marks product and
process). Teammates work one after another, each with Claude Code; this file
and `docs/` are how context passes between sessions.

## Start of every session

1. Read the newest entry in `docs/progress.md`: current state and what is next.
2. Find the backlog item being worked on in `docs/backlog.md` and read the
   SRS requirements it touches (`docs/requirements.md`; full SRS in
   `docs/reference/ClearIssue_SRS.pdf`).
3. For database work read `docs/database.md` (conventions, which rule is
   enforced where, routine roadmap with owners).
4. If anything in the request is ambiguous or conflicts with the SRS, ask
   before building. The SRS is the authority on behaviour.

## Non-negotiable rules

- **Business rules live in PostgreSQL** (constraints, triggers, functions,
  procedures). The API authenticates, validates shape, calls the database and
  maps errors to HTTP. It never decides what is *allowed*. The UI validates
  only for user feedback. (`docs/architecture.md`)
- **Never edit a migration that is on `main`.** Add a new
  `db/migrations/NNNN_*.sql` with the next number.
- **Every new procedure, function and trigger gets pgTAP tests**; every new
  endpoint gets pytest tests, including a "not allowed" case.
- **No physical deletes** of domain rows: withdraw/deactivate/hide/cancel are
  status updates. `action_log` is append-only.
- **Tenant isolation**: every tenant table has `institution_id`; reference
  parents through composite `(institution_id, <parent>_id)` foreign keys.
- **No `WHEN OTHERS THEN NULL`**, no swallowed errors. Raise clear messages
  with explicit `ERRCODE`s.
- **Parameterised SQL only** in Python (`%s` placeholders), never f-strings.
- **Every new index needs before/after `EXPLAIN ANALYZE` evidence** on the
  bulk data (`npm run seed:bulk`, `npm run explain`), recorded in
  `docs/performance.md`. No index "just in case".
- **Keep it simple and explainable.** Each member is examined in a viva on the
  code credited to them. Build only what the current backlog item needs; no
  speculative tables, columns, options or abstractions.
- Never commit secrets or `.env`. Do not push to `main` directly.

## Commands

Everything runs in Docker; the root `package.json` wraps it so the team only
needs Docker and Node. The `Makefile` has the same targets (CI uses them).

```bash
npm run dev       # start db (localhost:5433), migrations+seeds, api (:8000), web (:3000), foreground
npm start         # the same in the background (npm stop, npm run logs)
npm test          # pgTAP (test:db) + every routine has a test (test:routines) + pytest (test:api)
npm run test:e2e  # Playwright: one complaint through its whole lifecycle (needs npm start)
npm run lint      # ruff + eslint + tsc
npm run format    # ruff format the API
npm run migrate   # apply new migrations
npm run reset-db  # wipe and rebuild the database from migrations + seeds
npm run psql      # psql shell on the dev database
npm run seed:bulk # add 50k complaints for performance work (after reset-db)
npm run explain   # EXPLAIN ANALYZE of the main queries (docs/performance.md)
make er-diagram   # regenerate docs/er-diagram.* after schema changes (needs graphviz)
```

A change is ready when `npm run lint && npm test` pass, and for schema
changes also `npm run reset-db && npm run test:db`.

## Where things are

| Path | What |
|---|---|
| `db/migrations/` | Numbered schema migrations (the 14 tables are 0001–0009) |
| `db/tests/` | pgTAP tests; each file is one rolled-back transaction |
| `db/seeds/` | Dev data (IUT institution, departments, categories, SLA, one account per role) |
| `backend/app/api/v1/` | FastAPI routers, one module per feature area |
| `backend/app/db.py` | Connection pool and the `Conn` dependency |
| `frontend/src/app/` | Next.js App Router routes |
| `frontend/src/app/globals.css` | Design tokens (`@theme`) |
| `docs/` | All project documentation (index in `README.md`) |
| `docs/wireframes/` | Wireframes of the key screens (`wireframes.html` + PNGs) |
| `scripts/` | ER diagram generator, wireframe renderer, GitHub board setup, routine-test check |
| `e2e/` | Playwright end-to-end tests (own `package.json`; `npm run test:e2e`) |

## Conventions (details in `docs/coding-style.md`)

- SQL: UPPER CASE keywords, `snake_case` singular tables, `<table>_id` keys,
  named constraints `ck_/uq_/fk_<table>_<what>`, triggers `trg_*`,
  `timestamptz` in UTC. Cite SRS IDs in comments (`-- BR-03: ...`).
- Python 3.12, ruff, type hints, Pydantic models, sync `def` endpoints with
  `conn: Conn` (commits before the response) and `user: User` (signed-in
  user, request context set in the database). Database errors become HTTP
  responses in `app/errors.py`; raise with an explicit SQLSTATE
  (`docs/database.md`, "Error codes").
- TypeScript strict, server components by default, Tailwind with design
  tokens (no raw hex), files `kebab-case.tsx`.
- **Next.js 16 differs from your training data.** Before using a framework
  API, read `frontend/AGENTS.md` and the docs in
  `frontend/node_modules/next/dist/docs/`. `cacheComponents` is on:
  request-time data must be inside `<Suspense>`.
- Commits: `<type>(<area>): <what> (<backlog ID>)`, e.g.
  `feat(db): add submit_complaint procedure (S1-05)`.

## Skills

Project skills are in `.claude/skills/` and load automatically:

- `frontend-design`: designing a screen. The direction is fixed by
  `docs/ui-guidelines.md` (Notion-like: white canvas, soft tags, Inter,
  subtle motion; top bar with central search, bottom navigation); follow it, do not restyle.
- `vercel-react-best-practices`: writing React/Next.js code.
- `web-design-guidelines`: review changed UI files before every UI PR.

The Karpathy guidelines plugin (`andrej-karpathy-skills`) is enabled in
`.claude/settings.json`: think before coding, simplest solution, surgical
changes, verify against clear success criteria.

## End of every session

1. Run `npm run lint && npm test`.
2. Update docs your change made stale (including this file if a convention
   changed).
3. Add an entry at the top of `docs/progress.md`: date, backlog ID, who,
   what was delivered, what is not done or was decided, what is next.
4. Update the item's status in `docs/backlog.md`.
5. Commit on a feature branch and open a PR (`CONTRIBUTING.md`). Commits go
   under the developer's own name: commit history is graded. Never add AI
   co-author trailers or "generated with" lines to commits or PR text.
