# Product backlog and sprint plan

Source: `ClearIssue_Product_Backlog.xlsx` (team drive). This file is the copy
the code works from; `scripts/github/setup-board.sh` turns it into GitHub
issues. When the spreadsheet changes, update this file in the same PR.

Status values: `Todo`, `In progress`, `Done`. Keep them current; the
[progress log](progress.md) records what each finished item delivered.

## Sprints

| Sprint | Goal | Weeks | Dates |
|---|---|---|---|
| Sprint 0 | Requirements and ER design, project setup | 1–2 | 20 Nov – 3 Dec 2026 |
| Sprint 1 | Accounts and access, complaint filing | 1–2 | 20 Nov – 3 Dec 2026 |
| Sprint 2 | Review, routing and work assignment | 3–4 | 4 Dec – 17 Dec 2026 |
| Sprint 3 | Lifecycle, SLA deadlines, audit log, notifications | 5–6 | 18 Dec – 31 Dec 2026 |
| Sprint 4 | Public feed, reports, emergency contacts, AI intake | 7–8 | 1 Jan – 14 Jan 2027 |
| Testing & Hardening | Testing and hardening | 9–10 | 15 Jan – 28 Jan 2027 |
| Final Demo | Final demo and report | 11–12 | 29 Jan – 11 Feb 2027 |

## Items

| ID | Item | Owner | Priority | Sprint | Status |
|---|---|---|---|---|---|
| S0-01 | Set up the GitHub repo and Projects board, a CI pipeline (lint, pytest, pgTAP on GitHub Actions), and the FastAPI + Next.js + PostgreSQL 16 project in docker-compose | Mueej Al Basit | High | Sprint 0 | Done |
| S0-02 | Finalise the ER diagram, write the 14-table schema as numbered SQL migrations, and draw wireframes for the key screens | Eshad Bin Reza | High | Sprint 0 | Done |
| S1-01 | Institution admin: create an institution with its email domains; manage departments and categories (sensitive flag, default department); invite staff with one role, department and skills; deactivate users | Eshad Bin Reza | High | Sprint 1 | Done |
| S1-02 | Sign-up with an institutional email and privacy-policy consent, 6-digit email OTP, sign-in with lockout after 5 failures, password reset link, sign out of all devices | Mueej Al Basit | High | Sprint 1 | Done |
| S1-03 | Security base: server-side role checks on every request (403s logged), row-level security for tenant isolation, Argon2id passwords, secure session cookies | Mueej Al Basit | High | Sprint 1 | Done |
| S1-04 | New Complaint form: title, category with examples, description, location, visibility, anonymity; client and server validation; up to 5 attachments (GPS data removed); voice message up to 3 minutes | Zahin Ahmed | High | Sprint 1 | Done |
| S1-05 | submit_complaint: save as SUBMITTED with a readable ID and a hashed, emailed receipt; sensitive categories forced Private; edit (kept as revisions) or withdraw before review; private "My complaints" dashboard | Mahir Labib | High | Sprint 1 | Done |
| S2-01 | Review queue (oldest first, SLA time left): claim and lock (released after 4 working hours), approve with fixes to category, department and priority, or discard with a reason code | Zahin Ahmed | High | Sprint 2 | Done |
| S2-02 | Sensitive complaints go only to designated reviewers; reviewer can make a public complaint private; complainant can add amendments after review starts | Abrar Faiyaz | High | Sprint 2 | Done |
| S2-03 | Route approved complaints to the department; suggest the least-loaded worker (worker_load, suggest_worker); assign_work_order to assign, reassign or unassign; "no capacity" flag; one responsible user at all times | Mahir Labib | High | Sprint 2 | Done |
| S2-04 | Management dashboard (stat bar, complaint table, quick actions) and worker task list (start, add notes and photos, mark fixed) | Eshad Bin Reza | High | Sprint 2 | Done |
| S2-05 | Private complaint thread for the complainant, reviewer, Management and worker (editable for 5 minutes, shows "Complainant" when anonymous) | Abrar Faiyaz | High | Sprint 2 | Done |
| S3-01 | Complaint lifecycle: state-machine guard (trg_status_guard, can_transition), Update Status dialog, accept or reject a fix, confirm or reopen within 7 days (reopen_complaint), auto-close after 7 days | Zahin Ahmed | High | Sprint 3 | Done |
| S3-02 | SLA engine: SLA hours per category and priority with a working calendar, compute_due_at, warning at 75% (sla_used_pct), escalate_overdue on breach | Mahir Labib | High | Sprint 3 | Done |
| S3-03 | Append-only, SHA-256 hash-chained action log (trg_audit, trg_log_locked, trg_log_hash), daily verify_log_chain with alerts, and a complaint timeline built from the log | Abrar Faiyaz | High | Sprint 3 | Done |
| S3-04 | In-app notifications (bell, unread count) and email for every event in the notification table, plus live dashboard updates within 5 seconds | Eshad Bin Reza | High | Sprint 3 | Done |
| S3-05 | Hide private complaints from everyone out of scope and anonymous complainants from Management, workers and the public; index audit queries to return within 3 s | Mueej Al Basit | High | Sprint 3 | Done |
| S4-01 | Public feed of approved, non-sensitive complaints with timelines; "me too" upvotes (trg_upvote_count), threaded comments and abuse reports; filter, sort (hot, new, top) and search; moderation by the Authority; forum-style feed UI | Mueej Al Basit | High | Sprint 4 | Done |
| S4-02 | Reports R1 (status) and R3 (backlog ageing) built on analytics queries and views (RANK, LAG, ROLLUP, top 10 hotspots), counts under 5 hidden for sensitive categories; profile page with counters | Abrar Faiyaz | Medium | Sprint 4 | Done |
| S4-03 | Emergency contacts: admins and Management manage department and institution-wide numbers; members see the on-duty contact first and call with one tap | Eshad Bin Reza | High | Sprint 4 | Done |
| S4-04 | AI intake: transcribe voice messages (English and Bangla), suggest category, department, priority and text with confidence scores pre-filled in the form, flag sensitive and emergency cases | Zahin Ahmed | High | Sprint 4 | Todo |
| S4-05 | AI safeguards: store every suggestion and its outcome, strip personal data before sending, manual fallback after 30 s, show suggestions to reviewers, let Management send back misrouted complaints | Mahir Labib | High | Sprint 4 | Todo |
| TH-01 | Database and API tests: pgTAP for every procedure, function and trigger; pytest with a role-by-resource access matrix and tenant-isolation checks | Abrar Faiyaz | High | Testing & Hardening | Done |
| TH-02 | End-to-end and user testing: Playwright for the full complaint lifecycle, a usability test with 10 users (filing within 3 min), responsive and accessibility checks | Zahin Ahmed | High | Testing & Hardening | In progress |
| TH-03 | Performance and security: tune indexes with EXPLAIN ANALYZE on 50k seeded rows, OWASP Top 10 scan, rate limits on sign-in, OTP, sign-up and complaint filing | Mahir Labib | High | Testing & Hardening | In progress |
| FD-01 | Deploy the demo build to the cloud VM (HTTPS, backups), fix the last bugs, write the final report and present the final demo | All members | High | Final Demo | Todo |

Later releases (after the course): Release 2 holds the SRS "Should"
requirements, Release 3 the "Could" requirements (SRS 11.4).
