#!/usr/bin/env bash
# Renders docs/wireframes/wireframes.html to PNGs (mobile.png, staff.png) with
# headless Firefox, so the wireframes can be viewed on GitHub.
# Run after editing the HTML:  scripts/render-wireframes.sh
set -euo pipefail
cd "$(dirname "$0")/../docs/wireframes"

profile="$(mktemp -d)"
trap 'rm -rf "$profile"' EXIT

render() { # view width height
  firefox --headless --no-remote --profile "$profile" \
    --window-size "$2,$3" --screenshot "$PWD/$1.png" "file://$PWD/wireframes.html?view=$1" >/dev/null 2>&1
  echo "wrote docs/wireframes/$1.png"
}
render mobile 1700 1880
render staff 1260 2600
