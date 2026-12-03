#!/usr/bin/env bash
# Loads every db/seeds/*.sql file in filename order. Seeds are development
# data only and are written to be safe to run more than once.
set -euo pipefail

SEEDS_DIR="${SEEDS_DIR:-$(dirname "$0")/seeds}"

for file in "$SEEDS_DIR"/*.sql; do
  echo "seeding $(basename "$file")"
  psql -X -q -v ON_ERROR_STOP=1 -f "$file"
done
