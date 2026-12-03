## What and why

<!-- One or two sentences. Link the backlog issue: "Closes #12" -->

Backlog item: <!-- e.g. S1-02 -->

## How it was tested

<!-- Commands run and what they showed. New behaviour needs a new test. -->

## Checklist

- [ ] CI is green (lint, pgTAP, pytest, web build)
- [ ] Schema changes are in a **new** numbered migration; no merged migration was edited
- [ ] Every new procedure, function or trigger has a pgTAP test
- [ ] Business rules are in the database, not only in the API or the UI
- [ ] Docs updated where behaviour or structure changed (`docs/`, `CLAUDE.md`)
- [ ] `docs/progress.md` has an entry for this work
