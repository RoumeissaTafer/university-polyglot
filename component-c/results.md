# Component C — performance & tuning results

**Measured on the standard lab:** PostgreSQL 18.6 (`postgres:18`), Docker,
database `advdb`, schema `univ`. The numbers below come from a clean
`docker compose --profile graph down -v && docker compose up -d` rebuild
followed by `before.sql`, `indexes.sql`, `after.sql` and the two
`write_cost.sql` runs. Raw psql output is stored next to this file in
`measurements/`.

**Data volume at measurement time**

| Table | Rows |
|---|---:|
| `univ.enrolment` (main event table) | 162,871 |
| `univ.course_offering` | 1,212 |
| `univ.student` | 5,047 |
| `univ.course` | 120 |

The event table is comfortably inside the brief's 100,000–1,000,000 target
and is large enough that the un-tuned queries are visible in `EXPLAIN
(ANALYZE, BUFFERS)`.

---

## 1. The three representative queries

| # | Business question | Workload | Predicate |
|---|---|---|---|
| **Q1** | Who is enrolled in this section? | Student portal / instructor roster | `offering_id = ? AND status = 'ENROLLED'` |
| **Q2** | Which students failed a course in the most recent completed term (SPRING 2026)? | Registrar reporting | `grade < 10` joined to `term/acad_year` |
| **Q3** | Which catalogue courses are tagged `databases`? | Catalogue search | `tags @> ARRAY['databases']` |

Q1's section is selected dynamically as the busiest section with ENROLLED
rows, so the measurement survives a random rebuild. In this run PostgreSQL
chose `offering_id = 301` with 294 current enrolments. Q2 returned 7,321
failing rows; Q3 returned 2 courses.

Each query was executed twice (warm-up, then measured); the table reports
the second execution. Raw output: `measurements/before.txt` and
`measurements/after.txt`.

---

## 2. Before/after table

| # | Before plan (selected node) | Before (ms) | After plan (selected node) | After (ms) | Change |
|---|---|---:|---|---:|---:|
| Q1 | `Seq Scan on enrolment`, 1,587 buffers, 162,577 rows removed by filter | **20.337** | `Index Scan using idx_enrolment_offering_status`, 10 buffers | **0.262** | **77.6× faster** |
| Q2 | `Hash Join` + `Seq Scan on enrolment` (28,889 failing rows scanned from 162,871) | **48.161** | `Hash Join` + `Bitmap Heap Scan` via `idx_enrolment_failed_grade` | **25.088** | **1.92× faster** |
| Q3 | `Seq Scan on course` (2 of 120 rows) | **0.166** | `Seq Scan on course` (planner keeps seq scan); forced GIN path: `Bitmap Index Scan on idx_course_tags_gin` | **0.071** (default) / **0.084** (forced GIN) | no measurable change at 120 rows — see §4 |

The after plans are the default plans chosen by the planner; the forced
GIN line only proves the index is valid and shows what the index path costs.

---

## 3. Indexes added

`indexes.sql` creates exactly three indexes, deliberately kept out of the
initdb path so a clean rebuild still produces the un-tuned baseline.

| Index | Definition | Purpose | Size |
|---|---|---|---:|
| `idx_enrolment_offering_status` | `btree (offering_id, status)` | Q1 roster; the leading column is the selective one, `status` filters in the index | 1,176 kB |
| `idx_enrolment_failed_grade` | `btree (grade) WHERE grade < 10` | Q2 registrar report; partial, so it stores only the 28,889 failing rows | 648 kB |
| `idx_course_tags_gin` | `gin (tags)` | Q3 array containment; the required GIN index | 16 kB |

Total new index storage: **1,840 kB (≈ 1.8 MB)** on a 23 MB event table.

Why these are the right indexes:

- Q1's predicate does not lead with `student_id`, so the existing
  `UNIQUE (student_id, offering_id)` index cannot serve it. The composite
  B-tree is ordered for the actual equality predicate.
- Q2 only ever asks for failing grades. A partial index is smaller than a
  full `grade` index, cheaper to maintain, and contains exactly the rows
  the report needs.
- Q3 uses the array containment operator `@>`, which a B-tree cannot
  answer. GIN is the correct access method.

---

## 4. The honest GIN result

The mandatory GIN index exists and is valid, but on the 120-row `course`
catalogue PostgreSQL correctly keeps a sequential scan: nine heap pages are
cheaper than a GIN bitmap for two matching rows. The default after-plan is
therefore still `Seq Scan` and the measured time is sub-millisecond in both
states (0.166 ms before, 0.071 ms after — the difference is cache noise, not
an index effect).

`after.sql` also runs the query once with `enable_seqscan = off` inside a
rolled-back transaction. That produces a `Bitmap Index Scan on
idx_course_tags_gin` in 0.084 ms, proving the index is usable and showing
its fixed cost. The index is the right choice for the access pattern and
will be selected as the catalogue grows; at the current size, the planner's
sequential scan is the correct decision. No performance claim is invented
for this query.

---

## 5. Write-cost trade-off (the required discussion)

Method: `write_cost.sql` inserts five independent 5,000-row batches into a
scratch offering, with all triggers disabled in-transaction and each batch
rolled back. This isolates heap + index maintenance from the seat-counter
and FK triggers, which are identical in both runs. The GIN index is on
`course` and is not touched by these inserts, so the delta is caused by the
two new B-trees on `enrolment`.

| State | Run times (ms) | Median (ms) |
|---|---|---:|
| Before indexes | 69.466, 51.879, 52.365, 42.341, 51.601 | **51.879** |
| After indexes | 74.241, 81.068, 69.272, 77.989, 66.147 | **74.241** |

Cost of the two enrolment indexes: **+22.362 ms per 5,000 rows**, i.e.
**+4.47 µs per enrolment**, about **+43 %** on this isolated batch. Storage
cost is **1.8 MB**.

This is a real trade-off, not a free win: every `INSERT`, `UPDATE` and
`DELETE` on `enrolment` now maintains two extra B-trees. We accept it
because Q1 is a hot portal/roster path (77× faster) and Q2 is a repeated
registrar report. The application also has a much larger fixed write cost
from the seat-counter trigger and the FK checks (roughly 0.19 ms per row in
the real enrolment path), so the index overhead is a small fraction of the
end-to-end enrolment cost. A system with a much heavier write/read ratio
would keep only the Q1 index and answer Q2 with a periodic report.

---

## 6. Reproduce

From a clean state (no Component-C index):

```bash
docker compose --profile graph down -v
docker compose up -d postgres
# wait for "Demo finished" in the log

# Linux / macOS / Git Bash
bash component-c/run_study.sh

# Windows
powershell -ExecutionPolicy Bypass -File component-c\run_study.ps1
```

Or manually:

```bash
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/before.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/write_cost.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/indexes.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/after.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/write_cost.sql
```

After the study the database is tuned; `docker compose down -v && up -d`
returns to the un-tuned state required for a fresh demonstration.

---

## 7. Optional Citus bonus (measured)

The optional bonus is implemented under `component-c/citus/`. It copies the
same 162,871-row `univ.enrolment` table into a Citus 14.2 cluster
(coordinator + 2 workers, 8 shards, distributed by `offering_id`) and
compares two queries on an un-indexed single-node baseline forced to a
sequential scan:

| Query | Single-node (un-indexed) | Citus distributed | Result |
|---|---:|---:|---|
| Q1 roster (`offering_id = 301`) | 22.563 ms | **4.380 ms** | **5.15× faster** (Task Count 1) |
| Q2 failing grades (`grade < 10`) | 32.691 ms | 30.830 ms | parity (Task Count 8) |

The pruned query wins; the cross-shard query pays coordinator/network
overhead and is only at parity. Against **Component C's tuned** single node
(Q1 0.262 ms, Q2 25.088 ms), Citus is slower — a 1.8 MB index set is much
cheaper than distribution at this size. Citus would become attractive with a
much larger event table or a multi-tenant/write-heavy workload. Full details,
plans and the PG17 caveat: **`citus/results.md`**.

---

## 8. Limitations

- Numbers come from one clean rebuild. `random()` changes the generated
  enrolments slightly each rebuild, so timings move by a few percent; the
  plan shapes and the order of magnitude are stable.
- Q2 still reads 28,889 failing rows and returns 7,321 of them. A
  nested-loop plan over the 240 SPRING 2026 sections can be faster
  (≈ 9 ms when forced), but it needs a second overlapping partial index;
  we kept the simpler three-index set and report the default planner
  result honestly.
- The dataset is 162,871 events, the low end of the brief's target. It is
  large enough that the un-indexed scans are measurable, but the absolute
  times are tens of milliseconds rather than hundreds. Scaling the volume
  seed by 10 would make the same plans slower without changing the lesson.
- The Citus bonus runs PostgreSQL 17 (the Citus 14.2 bundle), not the core
  PostgreSQL 18; it is an isolated optional profile. Its table has no
  indexes, triggers, RLS or FKs. Q2 is reported as parity, not a stable win.
