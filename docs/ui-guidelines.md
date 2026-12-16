# UI guidelines

The visual direction is a forum-style feed (changed in December 2026 from
the team's first prototype, SRS 8.1.3): a light grey page with white cards
on it, a white top bar with search, blue pill buttons, IBM Plex Sans, and
coloured status pills. The public feed reads like a discussion forum: an
upvote column on each post, Hot / New / Top tabs, a sidebar of categories,
and threaded comments. The wireframes in [wireframes/](wireframes/README.md)
show the layout of every key screen from the first prototype; the feed and
the frame around the screens now follow this page instead.

## Design tokens

Defined once in `frontend/src/app/globals.css` (`@theme`) and used through
Tailwind classes such as `bg-brand`, `text-muted`, `border-line`. Do not use
raw hex values in components. Shared control styles (`primaryButton`,
`secondaryButton`, `inputClass`, `card`, `actionButton`) are in
`frontend/src/lib/ui.ts`.

| Token | Value | Use |
|---|---|---|
| `page` | `#dae0e6` | Page background (grey; content sits on white cards) |
| `canvas` | `#ffffff` | Cards, sheets, inputs, the top bar |
| `ink` | `#1c1c1c` | Headings |
| `body` | `#1c1c1c` | Body text |
| `muted` | `#4a5f66` | Secondary text, hints (5.1:1 even on the grey page) |
| `line` | `#ccd4d9` | Borders, dividers |
| `subtle` | `#f6f7f8` | Quiet backgrounds (notices, the upvote column, selected items) |
| `brand` | `#005fa8` | Primary buttons, links, focus rings |
| `upvote` | `#ff4500` | The upvote arrow and the logo (icons only) |
| `upvote-fg` | `#c23400` | Upvote count and "Trending" as text |
| `danger` | `#b91c1c` | Errors, breached SLA, destructive actions |

Font: IBM Plex Sans (400, 500, 600, 700) through `next/font`.

## Shapes

- Cards and inputs: `rounded-md` (small radius), a `line` border, white.
- Buttons: pills (`rounded-full`). Primary filled `brand`, secondary
  outlined `brand`, destructive filled `danger`.
- Complainant screens put each block in a card on the grey page; a staff
  console sits on one white sheet (`ConsoleShell`).

## The public feed

- **Post card** (`components/feed-card.tsx`): upvote column on the left
  ("me too", FR-PUB-04; there is no downvote), then `c/Category • Posted by
  … • 3h ago`, the title and status pill, the description (3 lines), the
  photo, and an action bar (comments, department, report). The whole card
  links to the complaint; the controls on it stay clickable.
- **Sort tabs**: Hot (default; upvotes weighed down by age), New, Top (most
  upvoted). Every sort and filter is a link, so a filtered feed can be
  shared.
- **Sidebar** (desktop): about the feed, "New complaint" for complainants,
  categories and statuses as filters. On a phone they are in the "Filter"
  menu next to the tabs, with the search box.
- **Comments**: threaded; a reply indents under its parent with a thread
  line, up to 6 levels. The complainant's comments carry an "OP" badge.

## Status pills (UI-02)

Status is **always** a coloured pill **with its text label**, never colour
alone. Internal states map to display labels (SRS 4.2):

| Internal status | Label | Tokens |
|---|---|---|
| SUBMITTED, UNDER_REVIEW, APPROVED | Pending | `pending-bg` / `pending-fg` (yellow) |
| ASSIGNED, IN_PROGRESS, AWAITING_VERIFICATION | In Progress | `progress-bg` / `progress-fg` (blue) |
| RESOLVED, CLOSED | Resolved | `resolved-bg` / `resolved-fg` (green) |
| DISCARDED | Discarded | `closed-bg` / `closed-fg` (grey) |
| WITHDRAWN | Withdrawn | `closed-bg` / `closed-fg` (grey) |

Staff screens may show the precise internal state (e.g. "Awaiting
verification") in the same colour family. Privacy uses a separate grey
"Private" badge; anonymity an "Anonymous" badge.

SLA time left: normal text; amber (`pending-fg`) at 75% used; red
(`danger`) when breached (SRS 4.4).

## Layout

- Every signed-in screen has the white top bar: logo, search over the
  public feed (hidden on phones), notifications, and for complainants
  "New complaint" and their profile.
- Complainant and worker screens: **mobile first** (from 360 px), bottom
  navigation (Home, Public, Emergency, Profile), a persistent "New
  complaint" button on Home (UI-01). From 1024 px the same links move to a
  left column. Pages are one 42rem column; a page with a `[data-wide]`
  element (the feed and a feed complaint, which have a sidebar) uses the
  full width.
- Staff consoles: **desktop first**, fully usable at 1280 px.
- Every list has an empty state that says what to do next, and a loading
  state (UI-05).
- Destructive or irreversible actions (withdraw, discard, resolve, close)
  confirm in an in-page dialog, never a browser `alert` (UI-04).

## Forms

- Required fields marked with a red asterisk. Errors inline under the field,
  in plain language, using the messages in SRS 8.1.4. Keep what the user
  typed (UI-03).
- Right input types and `autocomplete` (`email`, `username`,
  `new-password`, `one-time-code`); no spellcheck on emails and codes.
- Buttons say what they do: "Submit complaint", "Approve and route",
  "Update status", not "OK" or "Submit".

## Accessibility (NFR-USE-03, WCAG 2.1 AA)

- Visible keyboard focus on everything interactive.
- Real `<button>`, `<a>`, `<label>`, `<table>` elements.
- Icon-only buttons have `aria-label`; live updates (new notifications,
  form errors) are announced (`role="status"` / `aria-live="polite"`).
- Text contrast at least 4.5:1. The text tokens above meet it on white,
  `subtle` and the grey page.

Before opening a PR with UI changes, run the `web-design-guidelines` skill
on the changed files and fix what it finds.
