# Requirements digest

The full specification is the SRS: [`reference/ClearIssue_SRS.pdf`](reference/ClearIssue_SRS.pdf)
(v1.1, 64 pages). **The SRS is the authority**; this page collects the parts
you need most often while coding, with section numbers so you can check the
source. Requirement IDs (FR-, NFR-, BR-, UC-) are permanent: cite them in
code comments, tests and PRs.

## Problem

Complaints at universities go through paper and email: they get lost,
nobody can track them, and nobody is accountable for delays (SRS 2.1).
ClearIssue logs every complaint, verifies it, gives it a named responsible
person and a deadline, and records every step in a tamper-evident log.
Pilot institution: IUT.

## Roles (SRS 2.4, 6.2.2)

Each user has exactly one role.

| Role | Does |
|---|---|
| COMPLAINANT | Files and tracks complaints; students, faculty, staff. Self-registers with an institutional email. |
| AUTHORITY (Complaint Authority) | Reviews new complaints: approve (and route) or discard with a reason. Moderates the public feed. Some are designated sensitive-case reviewers. |
| MANAGEMENT | Runs one department: assigns workers, verifies fixes, resolves, reopens. |
| WORKER | Carries out work orders: start, add notes and photos, mark fixed. |
| INSTITUTION_ADMIN | Configures one institution: users, departments, categories, SLA, calendar. |
| PLATFORM_OPERATOR | Onboards and suspends institutions. **Cannot see complaint content** (FR-TEN-03). |

Staff accounts exist only by invitation (FR-AUTH-07).

## Complaint lifecycle (SRS 4.1–4.2)

| State | Label | Moved on by | Allowed next states |
|---|---|---|---|
| SUBMITTED | Pending | Complainant, Authority | UNDER_REVIEW, WITHDRAWN |
| UNDER_REVIEW | Pending | Authority | APPROVED, DISCARDED, SUBMITTED (claim released) |
| APPROVED | Pending | Management | ASSIGNED, RESOLVED |
| ASSIGNED | In Progress | Worker, Management | IN_PROGRESS, APPROVED (unassign) |
| IN_PROGRESS | In Progress | Worker, Management | AWAITING_VERIFICATION |
| AWAITING_VERIFICATION | In Progress | Management | RESOLVED, IN_PROGRESS |
| RESOLVED | Resolved | Complainant, Management, timer | CLOSED, APPROVED (reopen) |
| CLOSED | Resolved | none (read-only) | none |
| DISCARDED | Discarded | Complainant (one re-review) | UNDER_REVIEW |
| WITHDRAWN | Withdrawn | none | none |

Flags (not states): escalation level 0–2, "Unassigned: no capacity",
"Awaiting complainant", "Highlighted" (upvote threshold), visibility
(Public/Private) and anonymity.

## Business rules (SRS 4.3)

- **BR-01** A complaint has exactly one institution, category and handling department at a time; changes are logged.
- **BR-02** Only the complainant edits the original content, and only while SUBMITTED. After that, only append-only amendments.
- **BR-03** Discard needs a reason code; the note is mandatory for OTHER.
- **BR-04** One re-review per complaint, within 7 days of the discard, by a different reviewer.
- **BR-05** Reopen within 7 days of resolution, at most 2 times by the complainant.
- **BR-06** Public complaints appear in the feed only after approval. Sensitive categories are never public.
- **BR-07** Anonymous identity is visible only to Authority users in scope, and to an Institution Admin through logged break-glass access.
- **BR-08** Every APPROVED-or-later complaint has exactly one responsible user.
- **BR-09** Auto-close 7 calendar days after RESOLVED if the complainant does nothing.
- **BR-10** Workers update only their own work orders; Management acts only in their own departments.
- **BR-11** Nobody reviews, assigns or resolves a complaint they filed.
- **BR-12** Reviewers, Management or escalation can raise priority; only Management can lower it, with a note.
- **BR-13** AI suggestions never override a person's choice; sensitive complaints are always reviewed by a person.
- **BR-14** Every department with active categories has at least one active emergency contact, one of them primary.

Discard reason codes (SRS 4.5): DUPLICATE, INSUFFICIENT_DETAIL,
OUT_OF_SCOPE, NOT_A_COMPLAINT, ABUSIVE_OR_FALSE, ALREADY_RESOLVED, OTHER.

## SLA and escalation (SRS 4.4)

Defaults (configurable per category and priority):

| Priority | Review SLA | Resolution SLA |
|---|---|---|
| Urgent | 2 h (calendar) | 24 h (calendar) |
| High | 8 business hours | 3 business days |
| Medium | 16 business hours | 7 business days |
| Low | 24 business hours | 14 business days |

Urgent priority and sensitive categories use calendar hours; everything else
uses the institution's working calendar.

| Level | Trigger | Action |
|---|---|---|
| Warning | 75% of SLA time used | Notify responsible user and Management; amber badge |
| Level 1 | 100% (breach) | Raise priority one level (max Urgent); red badge; notify Management and reviewer |
| Level 2 | 150%, or unassigned > 4 business hours after Level 1 | Notify the senior contact; show on admin dashboard |

Escalation never reassigns automatically (FR-SLA-06).

## Input rules (SRS 8.1.4)

| Field | Rule |
|---|---|
| Username | 3–30 chars, `a-z 0-9 _ .`, unique in institution |
| Full name | 2–100 chars; letters, spaces, hyphen, apostrophe (we also allow "." for "Md."); starts with a letter |
| Email | valid; domain must be one of the institution's domains |
| Password | 8–128 chars, at least one letter and one digit, not a common password |
| OTP | 6 digits, valid 10 min, max 5 attempts, resend after 60 s (max 5/h) |
| Complaint title | 10–100 chars |
| Description | 30–5,000 chars |
| Location | optional, ≤ 150 chars |
| Attachments | ≤ 5; images JPG/PNG/WEBP/HEIC ≤ 10 MB; video MP4/MOV ≤ 50 MB and ≤ 2 min; PDF ≤ 10 MB |
| Voice message | ≤ 1, ≤ 3 min, ≤ 10 MB; M4A/MP3/OGG/WEBM/WAV |
| Preferred slots | 0–3, in the future, within 14 days, 30 min – 4 h each |
| Status note | ≤ 500 chars; required to reject a fix, reopen or lower priority |
| Message / comment | 1–2,000 chars (public comments ≤ 1,000); editable for 5 min |
| Bio | ≤ 200 chars; avatar ≤ 2 MB |

## Privacy essentials (SRS 3.13)

- Private complaints: visible only to the complainant, Authority in scope,
  Management of the handling department, and the assigned worker.
- Anonymous: hidden from the public, Management and Workers ("Complainant" /
  "Anonymous" shown instead).
- Strip EXIF/GPS from images before storing (FR-PRV-03).
- Reports show counts below 5 for sensitive categories as "<5" (FR-RPT-10).

## Security essentials (SRS 9.4)

- Argon2id password hashes; secrets never in code (`.env`, never committed).
- Secure, HttpOnly, SameSite session cookies; staff sessions expire after 30
  min idle.
- Every request authorised on the server; failures return 403 and are logged.
- Tenant isolation in the application **and** by row-level security.
- Rate limits on sign-in, OTP, sign-up, complaint filing and comments.

## Other reference documents

In [`reference/`](reference/):

| File | What |
|---|---|
| `ClearIssue_SRS.pdf` | Full requirements (CSE 4408) |
| `ClearIssue_SWE_Proposal.pdf` | CSE 4510 proposal: scope, 8-week plan, tools, team |
| `TeamBaseData_RDBMS_Outline.pdf` | CSE 4508 proposal: 14-table outline, routine roadmap, roles |
| `CSE4508_Project_Requirements.pdf` | What the RDBMS course marks (minimum routines, queries, report) |
