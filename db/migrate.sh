#!/usr/bin/env bash
# Applies every db/migrations/NNNN_*.sql file that has not been applied yet,
# in filename order. Each file runs in its own transaction: it applies fully
# or not at all. Applied files are recorded in public.schema_migrations.
#
# Usage (normally through `make migrate`):
#   PGHOST=... PGUSER=... PGPASSWORD=... PGDATABASE=... db/migrate.sh
set -euo pipefail

MIGRATIONS_DIR="${MIGRATIONS_DIR:-$(dirname "$0")/migrations}"
PSQL=(psql -X -q -v ON_ERROR_STOP=1)

"${PSQL[@]}" -c "SET client_min_messages = warning; CREATE TABLE IF NOT EXISTS public.schema_migrations (
  version    text        PRIMARY KEY,
  applied_at timestamptz NOT NULL DEFAULT now()
);"

applied=0
for file in "$MIGRATIONS_DIR"/[0-9][0-9][0-9][0-9]_*.sql; do
  version="$(basename "$file" .sql)"
  if [[ -n "$("${PSQL[@]}" -tA -c "SELECT 1 FROM public.schema_migrations WHERE version = '$version'")" ]]; then
    continue
  fi
  echo "applying $version"
  # --single-transaction wraps the file and the bookkeeping insert together.
  "${PSQL[@]}" --single-transaction \
    -f "$file" \
    -c "INSERT INTO public.schema_migrations (version) VALUES ('$version')"
  applied=$((applied + 1))
done

echo "migrations up to date ($applied applied now)"

# The API's database login (role created by 0012_access_control). Its
# password comes from the environment, so it is never written in a migration.
if [[ -n "${APP_DB_PASSWORD:-}" ]]; then
  "${PSQL[@]}" -v app_password="$APP_DB_PASSWORD" <<'SQL'
SET client_min_messages = warning;
ALTER ROLE clearissue_app LOGIN PASSWORD :'app_password';
SQL
fi
