# Progress log

Developers work on this project one after another, so this file is the
hand-over. **Read the latest entries before you start. Add an entry when you
finish a piece of work** (newest at the top), in the same PR as the work.

Each entry: date, backlog ID, who, what was delivered, what is *not* done or
was decided, and what the next person should know.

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
