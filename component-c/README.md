# Component C — performance & tuning study

> **Status: complete and measured** on PostgreSQL 18.6 / the standard Docker
> lab. `results.md` contains the before/after table, the plans and the
> write-cost trade-off. Raw psql evidence is in `measurements/`.

Component C tunes the same PostgreSQL database built by Component A. It does
**not** change the schema, business logic, security model or data model; it
measures the un-tuned database, adds indexes outside the rebuild path, and
re-measures the identical workload.

---

## 1. What the brief requires, and where it is met

| Brief requirement (Component C, PDF pp. 2, 4–5) | Where it is met |
|---|---|
| Load a realistic volume into the main PostgreSQL tables (main event table ~100k–1M rows) | Component A's `08_seed_volume.sql` produces **162,871 enrolments** on the verified build; table counts are printed by `before.sql` |
| Pick three representative queries | Q1 section roster, Q2 failing grades in SPRING 2026, Q3 catalogue tag search (`before.sql`) |
| Capture `EXPLAIN (ANALYZE, BUFFERS)` before tuning | `before.sql` → `measurements/before.txt` |
| Add the right indexes, including a GIN index for an array/JSONB column | `indexes.sql`: composite B-tree, partial B-tree, **GIN on `course.tags`** |
| Re-measure and report before/after plans and timings in a small table | `after.sql` → `measurements/after.txt`; table in `results.md` §2 |
| Discuss one index trade-off (write cost, storage) | `write_cost.sql` (median of five 5,000-row batches) and `results.md` §5: +4.47 µs/enrolment, 1.8 MB |
| Optional: Citus distribution | **implemented and measured** — `citus/` profile + `citus/results.md` (pruning wins vs un-indexed; tuned single-node still wins at 162k rows) |

---

## 2. Design decisions

1. **The un-tuned state is real.** `indexes.sql` is deliberately **not**
   mounted under `/docker-entrypoint-initdb.d`. A clean
   `docker compose down -v && up -d` rebuilds the database with only
   constraint-driven indexes. That is the state the marker should measure.
   The Compose file mounts this directory at `/component-c-pg` only so
   `psql -f` can read the scripts.
2. **The data volume is inherited from A.** There is no second, unrelated
   seed. Component C measures the real `univ.enrolment` table produced by
   Component A's `generate_series` seed. If the volume is changed, the
   before/after numbers in `results.md` must be re-captured.
3. **Three indexes, one per workload.** The Q1 roster gets
   `(offering_id, status)`; Q2 gets a partial `(grade) WHERE grade < 10`;
   Q3 gets GIN on `tags`. No index is added "just in case".
4. **Honest GIN reporting.** The catalogue is only 120 rows, so the planner
   correctly prefers a sequential scan even after GIN exists. `after.sql`
   records the default plan and a forced GIN plan; `results.md` explains
   both instead of claiming a speed-up that did not happen.
5. **Write cost is measured, not asserted.** The benchmark disables all
   triggers in-transaction so the delta is attributable to index
   maintenance, and uses five runs + median to avoid cache noise. Batches
   are rolled back.

---

## 3. Files

| File | Purpose |
|---|---|
| `before.sql` | table counts, index-absence check, Q1–Q3 twice each (warm-up + measured) |
| `indexes.sql` | the three indexes + `ANALYZE`; safe to re-run (`IF NOT EXISTS`) |
| `after.sql` | same workload after tuning, plus index sizes and the forced-GIN proof |
| `write_cost.sql` | five 5,000-row insert batches, all triggers off, rolled back; median reported |
| `run_study.sh` | one-command runner for Linux / macOS / Git Bash; refuses an already-tuned DB |
| `run_study.ps1` | Windows twin |
| `results.md` | **the deliverable table**: before/after plans, timings, GIN discussion, trade-off |
| `measurements/` | raw psql output from the verified clean run |

---

## 4. Results at a glance

Verified clean build: **162,871 enrolments**, 1,212 sections, 5,047
students, 120 courses.

| Query | Before | After | Result |
|---|---:|---:|---|
| Q1 roster | 20.337 ms, Seq Scan | 0.262 ms, Index Scan | **77.6× faster** |
| Q2 failing grades | 48.161 ms, Seq Scan | 25.088 ms, Bitmap Heap Scan | **1.92× faster** |
| Q3 tags | 0.166 ms, Seq Scan | 0.071 ms, still Seq Scan; forced GIN 0.084 ms | no measurable change at 120 rows |

Write cost: median **51.879 ms → 74.241 ms** per 5,000 inserts
(**+4.47 µs/enrolment**, about +43 % on the isolated batch). Storage:
**1.8 MB** for the three indexes. Full argument in `results.md`.

---

## 5. How to run

The study needs the un-tuned database. Do a clean rebuild first:

```bash
docker compose --profile graph down -v
docker compose up -d postgres
docker compose logs -f postgres        # wait for "Demo finished"
```

Then either:

```bash
# Linux / macOS / Git Bash
bash component-c/run_study.sh

# Windows PowerShell
powershell -ExecutionPolicy Bypass -File component-c\run_study.ps1
```

or manually:

```bash
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/before.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/write_cost.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/indexes.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/after.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/write_cost.sql
```

The runner refuses to start if an `idx_%` index already exists, because a
second "before" would silently be an "after".

After measuring, the database stays tuned. To return to the marker's
un-tuned state, `docker compose down -v && docker compose up -d`.

---

## 6. Limitations

- Timings move a few percent between rebuilds because `08_seed_volume.sql`
  uses `random()`. The plan shapes and the 77×/1.9× story are stable.
- Q2 returns 7,321 rows from 28,889 failing candidates; an alternative
  nested-loop plan with a second overlapping partial index reached ~9 ms
  in a controlled test, but it was not retained (simpler three-index set).
  The default planner result is reported, not the forced one.
- The main event table is 162,871 rows, at the lower end of the brief's
  range. It is large enough for a visible un-indexed scan, but absolute
  times are tens of milliseconds, not hundreds.
- Citus is optional; it **was** attempted and measured. The Citus 14.2 image
  bundles PostgreSQL 17 (not 18), and the distributed table has no indexes,
  triggers, RLS or FKs. It is an isolated bonus, not part of the core
  PostgreSQL 18 system. See `citus/results.md`.

---

## 7. Optional Citus bonus (measured)

The bonus uses the same 162,871-row `univ.enrolment` table, copied to a
Citus 14.2 cluster (coordinator + 2 workers, 8 shards, distributed by
`offering_id`). On an un-indexed single-node baseline forced to a sequential
scan:

| Query | Single-node (un-indexed) | Citus distributed | Result |
|---|---:|---:|---|
| Q1 roster (`offering_id = 301`) | 22.563 ms | **4.380 ms** | **5.15× faster** (Task Count 1) |
| Q2 failing grades (`grade < 10`) | 32.691 ms | 30.830 ms | parity (Task Count 8) |

Component C's tuned single node is still much faster: **0.262 ms** for Q1
and **25.088 ms** for Q2. The honest conclusion is that distribution does
not replace indexes at this data size; it wins the pruning case against an
un-indexed scan and pays coordinator/network overhead on cross-shard work.
Full method, plans and limitations: **`citus/results.md`**; runner:
`citus/run_citus_bonus.sh` / `.ps1`.
