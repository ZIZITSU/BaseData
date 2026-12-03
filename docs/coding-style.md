# Coding style

Linters enforce what they can (`npm run lint`, and CI). This page covers the
rest. When in doubt, match the code around you.

## General

- **Small and clear beats clever.** Each member must explain their code in
  the final viva. Write code you can explain line by line.
- **No speculative code.** Build what the backlog item needs, not what a
  later item might need. Later items add their own columns and routines.
- **Comments say why, not what.** Cite the SRS ID when code implements a
  requirement: `-- BR-03: OTHER needs a note.`
- **Names from the domain.** Use the SRS vocabulary: complaint, complainant,
  reviewer, work order, responsible user, escalation. Status values exactly as
  in SRS 4.2.
- **Line length** 100 (Python, SQL), Prettier/ESLint defaults for TypeScript.
- English everywhere in code and docs. UI strings stay in one place per page
  so Bangla can be added later (NFR-LOC-01).

## SQL and PL/pgSQL

- Keywords UPPER CASE, identifiers lower case `snake_case`. Naming rules: see
  [database.md](database.md#conventions).
- One clause per line for anything longer than a line; align columns in
  `CREATE TABLE`.
- Always list columns in `INSERT`. Never `SELECT *` in routines or the API.
- Prefer set-based SQL. Use a cursor or loop only where the logic really is
  row-by-row (`escalate_overdue`), and say why in a comment.
- **Procedures own their transaction story.** A workflow (submit, review,
  assign) completes entirely or leaves no trace (Lab 4 handout). Use
  `SAVEPOINT`/sub-blocks only where partial recovery is a requirement.
- **Exceptions are real.** Validate, then
  `RAISE EXCEPTION 'readable message' USING ERRCODE = '...', HINT = '...'`.
  Never `WHEN OTHERS THEN NULL`; never swallow an error. Catch only specific
  conditions you can handle.
- Use the `SYSTEM` actor for automatic actions (`actor_role = 'SYSTEM'`).
- Every routine has a header comment: what it does, its parameters, the
  rules it enforces (SRS IDs), the errors it raises.
- Every routine and trigger has pgTAP tests in the same PR.

Example shape:

```sql
-- review_complaint: approve or discard a claimed complaint (FR-REV-03/04).
-- Raises 42501 if the reviewer filed the complaint (BR-11).
CREATE OR REPLACE PROCEDURE review_complaint(
  p_complaint_id bigint,
  p_reviewer_id  bigint,
  p_decision     review_outcome,
  p_reason       discard_reason DEFAULT NULL,
  p_note         text DEFAULT NULL
)
LANGUAGE plpgsql AS $$
DECLARE
  v_complaint complaint%ROWTYPE;
BEGIN
  SELECT * INTO v_complaint FROM complaint WHERE complaint_id = p_complaint_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'complaint % not found', p_complaint_id USING ERRCODE = 'P0002';
  END IF;
  ...
END;
$$;
```

## Python (backend)

- Python 3.12, formatted and linted by **ruff** (`npm run format`, `npm run lint:api`).
  Config: `backend/pyproject.toml`.
- Type hints on every function signature. Pydantic models for every request
  and response body.
- Endpoints are `def` (sync), get the connection through `conn: Conn` and
  the signed-in user through `user: User` (`app/db.py`, `app/session.py`;
  never `Depends(get_conn)` directly, see architecture decision 11), and run
  **parameterised** SQL only:
  `conn.execute("CALL review_complaint(%s, %s, %s)", (cid, uid, decision))`.
  Never build SQL with f-strings or `+` (SQL injection).
- No business rules in Python. If you find yourself writing an `if` that
  decides whether something is *allowed*, it belongs in the database.
- Map database errors to HTTP in one place (an exception handler, added in
  S1-03), not in each endpoint.
- Tests with pytest against the real database (`npm run test:api`). Name tests
  after behaviour: `test_discard_without_reason_is_rejected`.
- Never log or return secrets, password hashes or other users' personal data.

## TypeScript and React (frontend)

- Strict TypeScript; no `any`. ESLint (Next.js core-web-vitals config) must
  pass: `npm run lint:web`.
- Server components by default. Add `"use client"` only for interactivity
  (forms, toggles), and keep client components small.
- File names `kebab-case.tsx`; components `PascalCase`; one component per
  file in `src/components/`.
- Style with Tailwind classes that use the design tokens (`bg-ink`,
  `text-muted`), not raw hex values. See [ui-guidelines.md](ui-guidelines.md).
- Follow the Vercel React best-practices skill (`.claude/skills/
  vercel-react-best-practices`) for data fetching and bundle size. The
  complainant app must stay under 300 KB gzipped JavaScript (NFR-COMP-02).
- Next.js 16 has breaking changes from older versions: check
  `frontend/node_modules/next/dist/docs/` before using a framework API.

## Git

Commit messages: `<type>(<area>): <what> (<backlog ID>)`, imperative mood.

```
feat(db): add submit_complaint procedure (S1-05)
fix(api): return 409 for invalid status change (S3-01)
docs: describe calendar format (S3-02)
test(db): cover reopen limits (S3-01)
```

Types: `feat`, `fix`, `test`, `docs`, `refactor`, `chore`, `ci`.
Areas: `db`, `api`, `web`, `infra`, `docs`. Details: [CONTRIBUTING.md](../CONTRIBUTING.md).
