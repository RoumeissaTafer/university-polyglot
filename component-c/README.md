# Component C — performance & tuning study (HANDOFF — to be built)

> **Status: scaffold only.** The data volume is already loaded by Component A
> (file `08_seed_volume.sql` runs on every clean rebuild); this file tells
> the tuner exactly what state they inherit and what to measure.

## What the brief requires (Component C, from the capstone PDF)

- Load a realistic volume into the main tables — **done, see below**.
- Pick **three representative queries**; capture `EXPLAIN (ANALYZE, BUFFERS)`
  plans **before** tuning.
- Add the right indexes (B-tree, **plus a GIN index** for an array or JSONB
  column), re-measure, and report **before/after plans and timings** in a
  small table.
- Discuss **one trade-off** your indexes introduce (write cost, storage).
- Optional bonus: distribute a hot table with Citus and compare.

## What you inherit (already in place)

After `docker compose down -v && docker compose up -d`:

| Table            | ~Rows    | Notes                                        |
|------------------|----------|----------------------------------------------|
| `univ.enrolment` | ~165,000 | **the main event table** — tune this one    |
| `univ.course_offering` | ~1,212 | sections 3+ generated, 1-2 hand             |
| `univ.student`   | ~5,047   | 12 hand + 35 demo-fillers + 5,000 generated |
| `univ.course`    | 120      | 15 hand + 105 generated                     |
| `univ.prerequisite` | ~118  | hand DAG + generated per-dept ladders       |

Verify with:

```bash
docker compose exec postgres psql -U student -d advdb -c \
  "SELECT relname, n_live_tup FROM pg_stat_user_tables WHERE schemaname='univ' ORDER BY n_live_tup DESC"
```

## Deliberate design decisions that make your "before" honest

1. **No secondary indexes exist on `univ.enrolment`** — only the PRIMARY KEY
   on `enrolment_id` and the UNIQUE `(student_id, offering_id)` constraint.
   File `01_schema.sql` ends with a comment saying exactly this. **Do not
   "fix" it in the schema**: your before/after is the whole point.
   - Note the UNIQUE `(student_id, offering_id)` btree **does** serve
     `student_id`-leading lookups (leftmost prefix) — pick queries whose
     predicates do *not* start with `student_id` if you want a dramatic
     before, or acknowledge it explicitly.
2. `ANALYZE` is run right after the bulk load — plans you capture are
   stable, not the product of stale statistics.
3. The seat-counter trigger is re-enabled after the bulk load, so any
   INSERT/DELETE you run in your write-cost experiment pays the real
   trigger cost — which is exactly what your trade-off discussion should
   measure.

## Three candidate queries (all realistic, all currently slow)

```sql
-- Q1: section roster lookup (filter does NOT lead with student_id)
EXPLAIN (ANALYZE, BUFFERS)
SELECT e.enrolment_id, e.student_id, e.status, e.grade
FROM univ.enrolment e
WHERE e.offering_id = 999        -- pick a real offering_id
  AND e.status = 'ENROLLED';

-- Q2: every failing grade in the most recent COMPLETED term, per section
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.course_code, e.grade, e.student_id
FROM univ.enrolment e
JOIN univ.course_offering o ON o.offering_id = e.offering_id
WHERE e.grade < 10
  AND o.term = 'SPRING' AND o.acad_year = 2026;   -- past term: grades exist

-- Q3: courses by catalogue tags (the GIN one — array column)
EXPLAIN (ANALYZE, BUFFERS)
SELECT course_code, title, tags
FROM univ.course
WHERE tags @> ARRAY['databases'];
```

Matching index fixes to try:

```sql
-- after Q1's before-capture:
CREATE INDEX ... ON univ.enrolment (offering_id, status);

-- after Q2's before-capture:
CREATE INDEX ... ON univ.enrolment (grade);          -- or partial: WHERE grade < 10

-- after Q3's before-capture (the required GIN):
CREATE INDEX ... ON univ.course USING GIN (tags);
```

Capture plans with `EXPLAIN (ANALYZE, BUFFERS)` into `before.md` /
`after.md`; time with `\timing on` (run each query 2-3 times, keep the
second run — the first pays I/O warming).

## Write-cost trade-off experiment (the required discussion)

```sql
\timing on
INSERT INTO univ.enrolment (student_id, offering_id)
VALUES ( /* a real student_id */, /* a real offering_id */ );  -- x100 loop
```
Compare with/without your new indexes: each enrolment now maintains
`offering_id` + `status` btree entries (+GIN is on `course`, which INSERTs
don't touch — say so). Report delta per insert, plus `pg_relation_size` of
each new index (`SELECT pg_size_pretty(pg_relation_size('univ.<idx>'))`).

## File layout to create here

```
component-c/
  README.md        <- this file
  study.sql        <- the 3 queries + EXPLAIN captures (annotated)
  indexes.sql      <- the indexes you add (kept OUT of the initdb path on
                      purpose: a fresh rebuild must stay index-free until
                      the study has run, or the "before" is gone)
  results.md      <- the before/after table + trade-off discussion
```

**Important:** do not mount `component-c/` into `/docker-entrypoint-initdb.d`
and do not add these indexes to `01_schema.sql` — a marker's clean rebuild
must still produce the un-tuned "before" state.

## Optional Citus bonus

The brief allows starting the lab's Citus profile (see the course lab
compose). If you attempt it: distribute `univ.enrolment` by `student_id`,
re-run Q1/Q2, and compare plan + timing single-node vs distributed — expect
the paper's classic result: cross-shard scans pay network overhead while
per-shard pruning queries win. Keep the numbers honest either way.
