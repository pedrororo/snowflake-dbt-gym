#!/usr/bin/env bash
# Lesson D06: Slim CI. Build "prod" and keep its manifest, change one model the way a pull request
# would, then build only what changed and everything downstream of it. Unchanged parents are read
# from prod (--defer), so CI doesn't rebuild the whole project.
set -euo pipefail
cd "$(dirname "$0")/.."
DBT=.venv/bin/dbt
PY=.venv/bin/python
MODEL=models/staging/stg_fx_rates.sql

echo ">>> 1. Build prod and keep its manifest (in real CI it comes from the last prod run)"
$DBT build --target prod -q
mkdir -p state/prod
cp target/manifest.json state/prod/manifest.json

echo ">>> 2. A pull request changes $MODEL"
cp "$MODEL" state/stg_fx_rates.sql.bak
trap 'cp state/stg_fx_rates.sql.bak "$MODEL" && rm -f state/stg_fx_rates.sql.bak' EXIT
printf '\n-- lesson D06: a harmless change\n' >> "$MODEL"

echo ">>> 3. What CI would build: state:modified+ (the changed model and everything downstream)"
$DBT -q ls --select state:modified+ --exclude tag:trap --state state/prod --resource-type model --output name | sort

echo ">>> 4. Build only those in the ci schemas; unchanged parents come from prod (--defer)"
$PY scripts/q.py --write "drop schema if exists ci_staging cascade" "drop schema if exists ci_intermediate cascade" \
  "drop schema if exists ci_marts cascade" "drop schema if exists ci_snapshots cascade"
$DBT build --select state:modified+ --exclude tag:trap --defer --state state/prod --target ci -q
$PY scripts/q.py "select table_schema, table_name from information_schema.tables where table_schema like 'ci_%' order by 1, 2"
echo ">>> CI built only the tables above; mart_mmm_weekly read dim_campaign and fct_orders from prod."
