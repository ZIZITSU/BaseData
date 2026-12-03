# UI guidelines

The visual direction comes from the team's prototype (SRS 8.1.3): white
canvas, black primary actions, Poppins, soft rounded cards, coloured status
pills. Keep it. The wireframes in [wireframes/](wireframes/README.md) show
the layout of every key screen.

## Design tokens

Defined once in `frontend/src/app/globals.css` (`@theme`) and used through
Tailwind classes such as `bg-ink`, `text-muted`, `border-line`. Do not use
raw hex values in components.

| Token | Value | Use |
|---|---|---|
| `canvas` | `#ffffff` | Page background (always white) |
| `ink` | `#000000` | Headings, primary buttons |
| `body` | `#27272a` | Body text |
| `muted` | `#52525b` | Secondary text, hints |
| `line` | `#e4e4e7` | Borders, dividers |
| `subtle` | `#f4f4f5` | Quiet backgrounds (notices, selected nav) |
| `danger` | `#b91c1c` | Errors, breached SLA, destructive actions |

Font: Poppins (400, 500, 600, 700) through `next/font`.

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

- Complainant and worker screens: **mobile first** (from 360 px), bottom
  navigation (Home, Public, Profile), a persistent "New complaint" button
  (UI-01).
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
- Text contrast at least 4.5:1. The tokens above meet it on white.

Before opening a PR with UI changes, run the `web-design-guidelines` skill
on the changed files and fix what it finds.
