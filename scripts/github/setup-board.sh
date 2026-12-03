#!/usr/bin/env bash
# One-time setup of GitHub tracking from docs/backlog.md:
#   - labels for areas and priorities
#   - one milestone per sprint, due on the sprint's last day
#   - one issue per backlog item (title "S1-02: ..."), with sprint milestone
#   - a GitHub Projects board named "ClearIssue" containing every issue
#
# Needs the GitHub CLI, signed in with the project scope:
#   gh auth login
#   gh auth refresh -s project
# Run from the repository root:  scripts/github/setup-board.sh
# Safe to re-run: existing labels, milestones and issues are skipped.
set -euo pipefail

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
OWNER="${REPO%%/*}"
BACKLOG="docs/backlog.md"

echo "Setting up $REPO"

# --- Labels -----------------------------------------------------------------
label() { gh label create "$1" --color "$2" --description "$3" --force >/dev/null; }
label "area:db"      "336791" "Schema, migrations, PL/pgSQL, pgTAP"
label "area:api"     "009688" "FastAPI backend"
label "area:web"     "000000" "Next.js frontend"
label "area:infra"   "6b7280" "Docker, CI, deployment"
label "area:docs"    "0ea5e9" "Documentation"
label "priority:high"   "b91c1c" "Must have"
label "priority:medium" "d97706" "Should have"
label "priority:low"    "65a30d" "Could have"
label "backlog-item" "7c3aed" "An item from docs/backlog.md"
label "bug"          "d73a4a" "Something is not working"

# --- Milestones (title and due date from the sprint table) -------------------
milestone() {
  local title="$1" due="$2"
  # Read the list first: piping into grep -q under pipefail can kill gh early.
  local existing
  existing=$(gh api "repos/$REPO/milestones?state=all&per_page=100" -q '.[].title')
  if ! grep -qxF "$title" <<<"$existing"; then
    gh api "repos/$REPO/milestones" -f title="$title" -f due_on="${due}T23:59:59Z" >/dev/null
    echo "milestone: $title"
  fi
}
milestone "Sprint 0"            "2026-12-03"
milestone "Sprint 1"            "2026-12-03"
milestone "Sprint 2"            "2026-12-17"
milestone "Sprint 3"            "2026-12-31"
milestone "Sprint 4"            "2027-01-14"
milestone "Testing & Hardening" "2027-01-28"
milestone "Final Demo"          "2027-02-11"

# --- Project board -----------------------------------------------------------
PROJECT_NUMBER="$(gh project list --owner "$OWNER" --format json -q '.projects[] | select(.title == "ClearIssue") | .number')"
if [[ -z "$PROJECT_NUMBER" ]]; then
  PROJECT_NUMBER="$(gh project create --owner "$OWNER" --title "ClearIssue" --format json -q .number)"
  gh project link "$PROJECT_NUMBER" --owner "$OWNER" --repo "$REPO" >/dev/null
  echo "project: ClearIssue (#$PROJECT_NUMBER)"
fi

# --- Issues, one per backlog row: | ID | Item | Owner | Priority | Sprint | Status |
EXISTING="$(gh issue list --state all --limit 500 --json title -q '.[].title')"
grep -E '^\| (S[0-9]|TH|FD)-[0-9]{2} \|' "$BACKLOG" | while IFS='|' read -r _ id item owner priority sprint status _; do
  id="$(xargs <<<"$id")"; item="$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<<"$item")"
  owner="$(xargs <<<"$owner")"; priority="$(xargs <<<"$priority")"
  sprint="$(xargs <<<"$sprint")"; status="$(xargs <<<"$status")"

  if grep -q "^$id:" <<<"$EXISTING"; then
    continue
  fi

  priority_label="priority:$(tr '[:upper:]' '[:lower:]' <<<"$priority")"
  body="$(printf '%s\n\n**Owner:** %s\n**Sprint:** %s\n\nSee docs/backlog.md and the SRS sections it cites. Definition of done: CONTRIBUTING.md.' \
    "$item" "$owner" "$sprint")"
  # Short title: the ID plus the item text up to its first colon or 70 chars.
  short="$(cut -d: -f1 <<<"$item" | cut -c1-70)"

  url="$(gh issue create --title "$id: $short" --body "$body" \
    --label backlog-item --label "$priority_label" --milestone "$sprint")"
  gh project item-add "$PROJECT_NUMBER" --owner "$OWNER" --url "$url" >/dev/null
  if [[ "$status" == "Done" ]]; then
    gh issue close "$url" --comment "Completed in $sprint (see docs/progress.md)." >/dev/null
  fi
  echo "issue: $id -> $url"
done

echo "Done. Assign each issue to its owner's GitHub account on the board."
