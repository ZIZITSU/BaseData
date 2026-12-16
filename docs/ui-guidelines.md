# UI guidelines

The visual direction is a calm, document-like look in the spirit of Notion
(changed in December 2026 from the team's first prototype, SRS 8.1.3): a
white canvas, warm dark text, hairline borders,
soft coloured tags, 6–8 px corners, Inter, and small, quick animations. No
gradients, no heavy shadows. The public feed keeps its forum structure: an
upvote column on each post, Hot / New / Top tabs, a list of categories, and
threaded comments. The wireframes in [wireframes/](wireframes/README.md)
show the layout of every key screen from the first prototype; the feed and
the frame around the screens now follow this page instead.

## Design tokens

Defined once in `frontend/src/app/globals.css` (`@theme`) and used through
Tailwind classes such as `bg-brand`, `text-muted`, `border-line`. Do not use
raw hex values in components. Shared control styles (`primaryButton`,
`secondaryButton`, `inputClass`, `card`, `actionButton`, `navItem`,
`textLink`) are in `frontend/src/lib/ui.ts`.

| Token | Value | Use |
|---|---|---|
| `page`, `canvas` | `#ffffff` | Page, cards, inputs, the top bar |
| `ink`, `body` | `#37352f` | Headings and body text |
| `muted` | `#6b6a66` | Secondary text, hints, inactive navigation (5.4:1 on white) |
| `line` | `#e9e9e7` | Hairline borders and dividers |
| `subtle` | `#f1f1ef` | Hover and selected backgrounds, category tags |
| `brand` | `#1a6dc2` | The primary button, focus rings (5.2:1) |
| `upvote` | `#d9730d` | The upvote arrow (icon only) |
| `upvote-fg` | `#ad5b06` | Upvote count and "Trending" as text |
| `danger` | `#b91c1c` | Errors, breached SLA, destructive actions |

Font: Inter through `next/font`.

## Shapes and motion

- Cards: `rounded-lg`, a `line` border, white; on the feed a card darkens
  its border and lifts with a soft shadow on hover. Inputs and buttons:
  `rounded-md`.
- Buttons: the main action filled `brand`; the rest white with a `line`
  border; destructive filled `danger`. Links are `ink` text with a soft
  underline.
- Status and category: small rounded tags (`rounded-md`, soft background,
  darker text), never pills.
- Motion is short and calm (150–260 ms, ease-out): controls ease their
  colours and press in slightly; feed cards rise in one after another;
  menus, dialogs and the reply form rise in; the upvote arrow pops once
  when pressed. Tokens `animate-fade-in`, `animate-rise`, `animate-pop`.
  **Every animation is behind `motion-safe:`**, so the system "reduce
  motion" setting turns it off; only colours, opacity and transform are
  animated.

## The public feed

- **Post card** (`components/feed-card.tsx`): upvote column on the left
  ("me too", FR-PUB-04; there is no downvote), then the category tag,
  `Posted by … · 3h ago`, the title and status tag, two lines of the
  description, the photo, and an action bar (comments, department,
  report). The whole card links to the complaint; the controls on it stay
  clickable.
- **Just the posts**: no page heading or description. Above the posts, the
  tabs Hot (default; upvotes weighed down by age), New, Top (most
  upvoted), and a **Filter** menu on the right with the categories and
  statuses. Active filters show as small removable tags. Every sort and
  filter is a link, so a filtered feed can be shared.
- **Upvotes only go up**: one per member, never on your own complaint, and
  once given it cannot be taken back (the button stays filled and
  disabled; the database refuses a second one). There is no downvote.
- **Comments**: threaded; a reply indents under its parent with a thin
  thread line, up to 6 levels. The complainant's comments carry an "OP"
  tag.

## Status tags (UI-02)

Status is **always** a coloured tag **with its text label**, never colour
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

- The **top bar** is always visible (sticky) on every screen: the logo on
  the left, the **search in the centre**, and on the right "New complaint"
  (complainants, from 640 px), the bell and the profile. Staff consoles
  show the console name next to the logo and their links and sign-out on
  the right.
- Complainant and worker screens: **mobile first** (from 360 px), the
  **bottom navigation** (Home, Public, Emergency, Profile) fixed at the
  bottom on every screen size and above the content (UI-01), and on a
  phone a persistent "New complaint" button on Home. The page keeps enough
  bottom padding (and Home a spacer) that nothing is ever hidden under
  them. Pages are one centred 42rem column; a page with a `[data-wide]`
  element (a feed complaint, which has a side panel) may be 64rem wide.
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
  `subtle`.

Before opening a PR with UI changes, run the `web-design-guidelines` skill
on the changed files and fix what it finds.
