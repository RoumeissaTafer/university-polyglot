# Optional Citus bonus — distributed `univ.enrolment`

> **Optional bonus, implemented and measured.** The professor's PDF offers
> extra credit for distributing one hot table with Citus and comparing a
> query single-node vs distributed (PDF p. 3; checklist pp. 4–5). This
> directory is the complete, reproducible bonus; the core A/B/C project is
> unchanged.

## What it demonstrates

- A **Citus 14.2** coordinator + **two workers** behind the isolated
  `--profile citus` Compose profile.
- The real **162,871-row** `univ.enrolment` table copied from Component A.
- `create_distributed_table('univ.enrolment', 'offering_id')` with **8 shards**.
- A **per-shard pruning** query (Q1, filtered on the distribution column) and
  a **cross-shard** query (Q2, `grade < 10`).
- `EXPLAIN (ANALYZE, BUFFERS)` task counts and warm-run timings, compared
  with the single-node PostgreSQL 18 baseline.

Measured result: Q1 **22.563 → 4.380 ms (5.15× faster)**; Q2 is **effectively
parity** (32.691 vs 30.830 ms) because the fan-out/coordinator overhead
offsets the parallel scan. Against Component C's **tuned** single node
(0.262 ms / 25.088 ms), Citus is slower — the honest conclusion is that a
1.8 MB index set beats distribution at this data size. Full numbers and
analysis: **`results.md`**.

## Why PostgreSQL 17 inside Citus?

Citus 14.2 ships with PostgreSQL **17.10**, not 18. The core project remains
on `postgres:18`; the bonus is an additive, optional profile. This is stated
openly in `results.md` and in the root README. No core engine was changed.

## Architecture

```
                  host port 5433
                       │
              ┌────────▼────────┐
              │  univ-citus     │  coordinator
              │  Citus 14.2     │  metadata + query routing
              └───┬─────────┬───┘
                  │         │
       ┌──────────▼──┐  ┌───▼──────────┐
       │ worker-1    │  │ worker-2     │
       │ 4 shards    │  │ 4 shards     │
       └─────────────┘  └──────────────┘
```

The default PostgreSQL 18 service is untouched; the Citus profile has its own
volumes and host port.

## Files

| File | Purpose |
|---|---|
| `setup.sql` | create extension, register the two workers, create the un-indexed table + sequence |
| `distribute.sql` | `create_distributed_table(..., shard_count => 8)`, truncate local copy, `ANALYZE` |
| `single_node.sql` | five warm runs + forced-seq-scan plans on PostgreSQL 18 |
| `distributed.sql` | five warm runs + Citus task-count plans |
| `run_citus_bonus.sh` | one-command Linux/macOS/Git Bash runner |
| `run_citus_bonus.ps1` | one-command Windows runner |
| `results.md` | measured table, interpretation, limitations |
| `measurements/` | raw psql output from the verified run |

## Run

```bash
# 1. start the optional cluster (does not start on the default marker flow)
docker compose --profile citus up -d

# 2. run the whole experiment
bash component-c/citus/run_citus_bonus.sh                 # Linux/macOS/Git Bash
powershell -ExecutionPolicy Bypass -File component-c\citus\run_citus_bonus.ps1   # Windows
```

The runner:

1. waits for the coordinator and workers;
2. registers both workers;
3. recreates the un-indexed `univ.enrolment` table;
4. copies the real rows from Component A with `pg_dump`/`COPY`;
5. distributes by `offering_id` into 8 shards;
6. captures the single-node and distributed timings/plans into
   `measurements/`.

### Cleanup without wiping Component A

`docker compose --profile citus down -v` removes **all** project volumes,
including PostgreSQL 18's `pgdata`. To remove only the Citus cluster:

```bash
docker compose --profile citus stop citus citus-worker-1 citus-worker-2
docker compose --profile citus rm -f citus citus-worker-1 citus-worker-2
docker volume rm university-polyglot_citusdata \
                  university-polyglot_citusworker1 \
                  university-polyglot_citusworker2
```

Or `docker compose --profile citus down` (no `-v`) to stop everything while
keeping data.

## Why this is a legitimate bonus, not a replacement

The Citus table is a **measurement copy** of one hot table. It has no
triggers, RLS, foreign keys or audit — those guarantees stay on Component A.
The bonus exists to answer the professor's question: what does distribution
buy for this workload? The answer, with numbers, is in `results.md`.
