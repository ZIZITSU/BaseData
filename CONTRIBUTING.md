# Contributing

How Team BaseData works on ClearIssue. Read [CLAUDE.md](CLAUDE.md) and
[docs/progress.md](docs/progress.md) before starting any task.

## The loop for one backlog item

1. **Pick the item** from the GitHub Projects board ("ClearIssue") or
   [docs/backlog.md](docs/backlog.md). Move its card to *In progress* and set
   its status in `docs/backlog.md`.
2. **Read** the latest [progress log](docs/progress.md) entry, the SRS
   sections the item cites ([docs/requirements.md](docs/requirements.md) has
   the essentials), and the rows for your item in
   [docs/database.md](docs/database.md) (rules and routine roadmap).
3. **Branch** from an up-to-date `main`:
   `git switch main && git pull && git switch -c s1-02-email-otp`
   (backlog ID, lower case, plus a few words).
4. **Database first.** New migration(s) for tables and routines, with pgTAP
   tests. Then the API endpoint(s) with pytest tests. Then the UI.
5. **Check locally**: `npm run lint && npm test`. For schema changes also
   `npm run reset-db && npm run test:db` (proves a clean rebuild works) and
   `make er-diagram` if tables or keys changed.
6. **Update docs** that your change makes stale, and add a
   [progress log](docs/progress.md) entry.
7. **Open a PR** into `main` using the template; link the issue
   (`Closes #12`). CI must be green.
8. **Review**: one teammate approves. Since development is sequential, the
   reviewer is usually the next person to work on the code: a good reason to
   review carefully.
9. **Merge** with "Create a merge commit" (keeps each person's commits; the
   commit history is part of how individual contribution is judged). Delete
   the branch. Move the card to *Done*.

## Branches and commits

- `main` is always releasable: it builds, migrates from scratch and passes CI.
  Never push to it directly. (Repo admin: enable branch protection on `main`
  with "Require a pull request" and "Require status checks to pass".)
- Commit early and often, **under your own name and GitHub account**. Your
  commits are evidence of your contribution in both courses. Do not add AI
  co-author trailers (`Co-Authored-By: ...`) or "generated with" lines to
  commits or PRs; `.claude/settings.json` turns these off.
- Message format: `<type>(<area>): <what> (<backlog ID>)`, e.g.
  `feat(db): add review_complaint procedure (S2-01)`. Types and areas:
  [docs/coding-style.md](docs/coding-style.md#git).
- Never commit secrets, `.env`, dumps of real data or generated build output.

## Definition of done

An item is done when all of these hold:

- [ ] Every acceptance point of the backlog item works end to end.
- [ ] Rules are enforced in the database (a direct SQL call cannot break them).
- [ ] pgTAP tests for every new procedure, function and trigger; pytest for
      every new endpoint, including at least one "not allowed" case.
- [ ] `npm run lint` and `npm test` pass; CI is green.
- [ ] Migrations are new files; nothing merged was edited.
- [ ] Docs updated (`docs/`, `CLAUDE.md` if conventions changed), progress
      log entry added, backlog status updated.
- [ ] You can explain every line in a viva.

## Migrations

See [docs/database.md](docs/database.md#working-with-migrations). The two
rules that matter most: number them sequentially, and never edit one that is
already on `main`.

## Academic honesty

Both courses allow any tool for learning, but each member is questioned on the
code credited to them, and loses the marks for code they cannot explain
(CSE 4508 handout, 1.5). If an AI assistant writes code for you, read it,
understand it, and be ready to defend it.

## Getting help

Stuck on a design question that the SRS does not answer? Write it down in the
issue, choose the simplest option that satisfies the SRS, note the decision in
[docs/architecture.md](docs/architecture.md#decisions-log), and tell the team.
