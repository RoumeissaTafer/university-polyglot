#!/usr/bin/env bash
# ============================================================================
# Optional Citus bonus — one-command runner (Linux / macOS / Git Bash)
#
#   bash component-c/citus/run_citus_bonus.sh
#
# Starts the isolated Citus profile (coordinator + 2 workers), registers the
# workers, copies the real 162,871-row enrolment table from Component A,
# distributes it by offering_id, and captures the single-node vs distributed
# timings.  It does not touch the default PostgreSQL data.
# ============================================================================
set -euo pipefail

# Git Bash would rewrite container paths such as /citus-bonus/setup.sql into
# Windows paths; keep them literal when the script runs under MSYS.
export MSYS_NO_PATHCONV=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if command -v cygpath >/dev/null 2>&1; then
  COMPOSE_FILE="$(cygpath -w "$ROOT/docker-compose.yml")"
else
  COMPOSE_FILE="$ROOT/docker-compose.yml"
fi
COMPOSE=(docker compose -f "$COMPOSE_FILE")
OUT="$ROOT/component-c/citus/measurements"
mkdir -p "$OUT"

echo "[Citus] starting the profiled cluster..."
"${COMPOSE[@]}" --profile citus up -d

echo "[Citus] waiting for the coordinator..."
for _ in $(seq 1 60); do
  if "${COMPOSE[@]}" exec -T citus pg_isready -U postgres -d advdb >/dev/null 2>&1; then
    break
  fi
  sleep 3
done

echo "[Citus] registering workers and creating the un-indexed table..."
"${COMPOSE[@]}" exec -T citus psql -U postgres -d advdb -f /citus-bonus/setup.sql

echo "[Citus] loading the real Component-A enrolment rows..."
"${COMPOSE[@]}" exec -T postgres pg_dump -U student -d advdb \
  --data-only --table=univ.enrolment --no-owner --no-privileges \
  | "${COMPOSE[@]}" exec -T citus psql -U postgres -d advdb

echo "[Citus] distributing univ.enrolment by offering_id (8 shards)..."
"${COMPOSE[@]}" exec -T citus psql -U postgres -d advdb -f /citus-bonus/distribute.sql

echo "[Citus] capturing single-node baseline..."
"${COMPOSE[@]}" exec -T postgres psql -U student -d advdb \
  -f /component-c-pg/citus/single_node.sql \
  | tee "$OUT/single_node.txt"

echo "[Citus] capturing distributed timings..."
"${COMPOSE[@]}" exec -T citus psql -U postgres -d advdb \
  -f /citus-bonus/distributed.sql \
  | tee "$OUT/distributed.txt"

echo "[Citus] done. Summarise the medians in component-c/citus/results.md."
