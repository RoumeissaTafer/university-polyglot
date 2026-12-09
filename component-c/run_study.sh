#!/usr/bin/env bash
# ============================================================================
# Component C — reproducible before/after runner (Linux / macOS / Git Bash)
#
#   bash component-c/run_study.sh
#
# Prerequisite: a FRESH database, i.e. `docker compose down -v && up -d`,
# with the demo finished and no Component-C index present.  The script
# refuses to run if indexes.sql has already been applied, because a second
# "before" would silently become an "after".
# ============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/component-c/measurements"
mkdir -p "$OUT"

echo "[C] checking that the un-tuned baseline still exists..."
EXISTING=$(docker compose -f "$ROOT/docker-compose.yml" exec -T postgres \
  psql -U student -d advdb -tAc \
  "SELECT count(*) FROM pg_indexes WHERE schemaname='univ' AND indexname LIKE 'idx_%';")
if [ "$EXISTING" != "0" ]; then
  echo "[C] Component-C indexes already exist ($EXISTING)."
  echo "    Reset first: docker compose down -v && docker compose up -d"
  exit 1
fi

echo "[C] capturing BEFORE plans -> component-c/measurements/before.txt"
docker compose -f "$ROOT/docker-compose.yml" exec -T postgres \
  psql -U student -d advdb -f /component-c-pg/before.sql \
  | tee "$OUT/before.txt"

echo "[C] measuring write cost before indexes -> write_before.txt"
docker compose -f "$ROOT/docker-compose.yml" exec -T postgres \
  psql -U student -d advdb -f /component-c-pg/write_cost.sql \
  | tee "$OUT/write_before.txt"

echo "[C] creating indexes..."
docker compose -f "$ROOT/docker-compose.yml" exec -T postgres \
  psql -U student -d advdb -f /component-c-pg/indexes.sql \
  | tee "$OUT/indexes.txt"

echo "[C] capturing AFTER plans -> component-c/measurements/after.txt"
docker compose -f "$ROOT/docker-compose.yml" exec -T postgres \
  psql -U student -d advdb -f /component-c-pg/after.sql \
  | tee "$OUT/after.txt"

echo "[C] measuring write cost after indexes -> write_after.txt"
docker compose -f "$ROOT/docker-compose.yml" exec -T postgres \
  psql -U student -d advdb -f /component-c-pg/write_cost.sql \
  | tee "$OUT/write_after.txt"

echo "[C] done. Summarise the measured runs in component-c/results.md."
