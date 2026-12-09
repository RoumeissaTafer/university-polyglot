# Optional Citus bonus — results

**Status: implemented and measured.** This is the optional distribution bonus
from the professor's PDF (p. 3, checklist pp. 4–5), not part of the core
Component A/B/C requirements.

## Environment

| Item | Value |
|---|---|
| Citus | **14.2.0** |
| PostgreSQL bundled with Citus | **17.10** (the Citus 14.2 image does not yet bundle PG 18) |
| Core Component A | PostgreSQL **18.6**, unchanged |
| Cluster | 1 coordinator (`univ-citus`, host port 5433) + **2 workers** |
| Table | `univ.enrolment`, **162,871 rows** |
| Distribution | `create_distributed_table('univ.enrolment', 'offering_id')` |
| Shards | **8** (4 per worker), replication factor 1 |
| Secondary indexes | **none** on the Citus table; the single-node baseline is forced to a sequential scan |

The Citus profile is isolated behind `--profile citus`; the default marker
flow (`docker compose up -d`) still starts only PostgreSQL 18.

## Method

`run_citus_bonus.sh` / `.ps1` performs the whole experiment:

1. start the `citus` profile (coordinator + two workers);
2. register the workers with `citus_add_node`;
3. create an un-indexed `univ.enrolment` table on the coordinator;
4. copy the real rows from Component A with `pg_dump` / `COPY`;
5. distribute by `offering_id` into 8 shards;
6. run two representative queries five times each on the single-node
   PostgreSQL and on the Citus coordinator;
7. capture `EXPLAIN (ANALYZE, BUFFERS)` for the task counts.

The single-node baseline uses `SET enable_indexscan = off`,
`enable_bitmapscan = off`, `enable_indexonlyscan = off` so it represents
Component C's **before** state (no secondary indexes). That isolates the
effect of distribution from Component C's indexes. The median of the five
warm runs is reported; the first run is cold and is excluded.

The two queries:

- **Q1 — section roster:** `WHERE offering_id = 301 AND status = 'ENROLLED'`.
  `offering_id` is the distribution column, so Citus should prune to one
  shard.
- **Q2 — failing grades:** `WHERE grade < 10`. No distribution-key predicate,
  so Citus must fan out to all 8 shards and aggregate.

## Results

| Query | Single-node PostgreSQL 18 (un-indexed, forced seq scan) | Citus 14.2 / PG 17 (8 shards, 2 workers) | Result |
|---|---:|---:|---|
| **Q1 roster** | **22.563 ms** | **4.380 ms** | **5.15× faster** on Citus |
| **Q2 failing grades** | **32.691 ms** | **30.830 ms** | effectively parity (1.06×, within run-to-run noise) |

The Citus plans confirm the mechanism:

- **Q1:** `Task Count: 1` — the coordinator prunes to one shard on
  `citus-worker-1`; the worker scans about 18k rows and returns 294.
- **Q2:** `Task Count: 8` — one task per shard, spread over both workers;
  the worker scan is fast, but the coordinator must combine eight results.

The first Citus run paid connection/planning warm-up (Q1 ≈ 30.6 ms,
Q2 ≈ 45.1 ms); the medians above are the warm runs. An earlier full run
produced 5.45/35.51 ms for Citus and 22.77/29.43 ms for single-node,
confirming the shape of the result: Q1 is a stable pruning win, Q2 is
effectively parity.

### Honest comparison with Component C's tuned database

Component C's indexes are much cheaper than distribution for this data size:

| Query | Tuned single-node (C) | Citus distributed | Citus vs tuned |
|---|---:|---:|---:|
| Q1 roster | 0.262 ms | 4.380 ms | **16.7× slower** |
| Q2 failing grades | 25.088 ms | 30.830 ms | **1.23× slower** |

This is the important engineering conclusion: **Citus is not a replacement
for a good single-node index at 162k rows.** It wins the per-shard pruning
case against an un-indexed scan, but a 1.8 MB B-tree/GIN set is dramatically
cheaper for this volume. Citus would become attractive with much larger
event tables, write-heavy multi-tenant workloads, or when the working set no
longer fits one node — not here.

## Reproduce

```bash
# start only the optional Citus cluster
docker compose --profile citus up -d

# Linux / macOS / Git Bash
bash component-c/citus/run_citus_bonus.sh

# Windows
powershell -ExecutionPolicy Bypass -File component-c\citus\run_citus_bonus.ps1
```

Raw output is in `component-c/citus/measurements/single_node.txt` and
`distributed.txt`.

### Cleaning up without wiping Component A

`docker compose --profile citus down -v` removes **all** project volumes,
including the PostgreSQL 18 `pgdata`. To remove only the optional cluster:

```bash
docker compose --profile citus stop citus citus-worker-1 citus-worker-2
docker compose --profile citus rm -f citus citus-worker-1 citus-worker-2
docker volume rm university-polyglot_citusdata \
                  university-polyglot_citusworker1 \
                  university-polyglot_citusworker2
```

Or simply `docker compose --profile citus down` (no `-v`) to stop everything
without deleting data.

## Limitations

- The Citus image is **PG 17**, while the core lab is PG 18. This is a
  limitation of the Citus 14.2 distribution, not a change to the core
  project; the bonus profile is additive and optional.
- The Citus table has **no indexes, triggers, RLS or foreign keys**; only
  the distribution behavior is measured. The core A/B/C guarantees remain
  on PostgreSQL 18.
- Two workers and 8 shards are enough to show pruning vs fan-out, but this
  is a lab cluster, not a production Citus topology. Replication factor is 1.
- Run-to-run variation on Q2 is roughly ±10–15%; the report says parity
  rather than claiming a stable distributed win.
- The profile uses `POSTGRES_HOST_AUTH_METHOD=trust` on the isolated Compose
  network for worker registration; it is a lab-only convenience.
