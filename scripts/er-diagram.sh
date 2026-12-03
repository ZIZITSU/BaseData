#!/usr/bin/env bash
# Regenerates docs/er-diagram.{dot,svg,png} from the running dev database.
# Run after any migration that changes tables or keys:  make er-diagram
# Needs: the stack running (make up), python3, and Graphviz (`dot`).
set -euo pipefail
cd "$(dirname "$0")/.."

read -r -d '' QUERY <<'SQL' || true
WITH tables AS (
  SELECT c.oid, c.relname
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'schema_migrations'
),
pk_cols AS (
  SELECT con.conrelid, unnest(con.conkey) AS attnum
  FROM pg_constraint con WHERE con.contype = 'p'
),
fk_cols AS (
  SELECT DISTINCT con.conrelid, unnest(con.conkey) AS attnum
  FROM pg_constraint con WHERE con.contype = 'f'
)
SELECT json_build_object(
  'tables', (
    SELECT json_agg(json_build_object(
      'name', t.relname,
      'columns', (
        SELECT json_agg(json_build_object(
          'name', a.attname,
          'type', format_type(a.atttypid, a.atttypmod),
          'not_null', a.attnotnull,
          'pk', EXISTS (SELECT 1 FROM pk_cols p WHERE p.conrelid = t.oid AND p.attnum = a.attnum),
          'fk', EXISTS (SELECT 1 FROM fk_cols f WHERE f.conrelid = t.oid AND f.attnum = a.attnum)
        ) ORDER BY a.attnum)
        FROM pg_attribute a
        WHERE a.attrelid = t.oid AND a.attnum > 0 AND NOT a.attisdropped
      )
    ) ORDER BY t.oid)
    FROM tables t
  ),
  'fks', (
    SELECT json_agg(json_build_object(
      'name', con.conname,
      'table', t.relname,
      'ref_table', r.relname,
      -- The parent is mandatory only if every FK column is NOT NULL.
      'not_null', NOT EXISTS (
        SELECT 1 FROM pg_attribute a
        WHERE a.attrelid = con.conrelid AND a.attnum = ANY (con.conkey) AND NOT a.attnotnull
      )
    ) ORDER BY t.oid, con.conname)
    FROM pg_constraint con
    JOIN tables t ON t.oid = con.conrelid
    JOIN pg_class r ON r.oid = con.confrelid
    WHERE con.contype = 'f'
  )
);
SQL

docker compose exec -T db psql -X -tA -c "$QUERY" \
  | python3 scripts/er_diagram.py > docs/er-diagram.dot
dot -Tsvg docs/er-diagram.dot -o docs/er-diagram.svg
dot -Tpng -Gdpi=110 docs/er-diagram.dot -o docs/er-diagram.png
echo "wrote docs/er-diagram.dot, .svg and .png"
