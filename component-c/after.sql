-- ============================================================================
-- Component C · after.sql — re-measure the tuned database
--
-- Run AFTER indexes.sql.  It is the same workload as before.sql, so the
-- plans and timings are directly comparable.  Each query is executed twice
-- (warm-up then measured); results.md reports the second execution.
--
--   docker compose exec -T postgres psql -U student -d advdb \
--       -f /component-c-pg/after.sql
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo ''
\echo '============================================================'
\echo ' Component C — AFTER tuning (B-tree + partial B-tree + GIN)'
\echo '============================================================'

-- ----------------------------------------------------------------------------
-- 0. The indexes that now exist, and what they cost in storage.
-- ----------------------------------------------------------------------------
\echo ''
\echo '--- New indexes and storage -------------------------------------------'
SELECT indexrelname AS indexname,
       pg_size_pretty(pg_relation_size(indexrelid)) AS size
FROM pg_stat_user_indexes
WHERE schemaname = 'univ'
  AND indexrelname LIKE 'idx_%'
ORDER BY indexrelname;

-- The same section chosen by before.sql (the busiest ENROLLED section) is
-- chosen again; the query text is identical, so plans are comparable.
SELECT o.offering_id AS q1_offering
FROM univ.course_offering o
JOIN univ.enrolment e ON e.offering_id = o.offering_id
WHERE e.status = 'ENROLLED'
GROUP BY o.offering_id
ORDER BY count(*) DESC, o.offering_id
LIMIT 1
\gset

-- ----------------------------------------------------------------------------
-- Q1 · Section roster — expected: Index Scan using
--      idx_enrolment_offering_status.
-- ----------------------------------------------------------------------------
\echo ''
\echo '--- Q1 roster for offering' :q1_offering '— warm-up ---------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT e.enrolment_id, e.student_id, e.status, e.grade
FROM univ.enrolment e
WHERE e.offering_id = :q1_offering
  AND e.status = 'ENROLLED';

\echo '--- Q1 roster — measured run ------------------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT e.enrolment_id, e.student_id, e.status, e.grade
FROM univ.enrolment e
WHERE e.offering_id = :q1_offering
  AND e.status = 'ENROLLED';

-- ----------------------------------------------------------------------------
-- Q2 · Failing grades in SPRING 2026 — expected: Bitmap Heap Scan on the
--      partial index, instead of a full sequential scan.
-- ----------------------------------------------------------------------------
\echo ''
\echo '--- Q2 failing grades, SPRING 2026 — warm-up --------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.course_code, e.grade, e.student_id
FROM univ.enrolment e
JOIN univ.course_offering o ON o.offering_id = e.offering_id
WHERE e.grade < 10
  AND o.term = 'SPRING'
  AND o.acad_year = 2026;

\echo '--- Q2 failing grades — measured run ----------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.course_code, e.grade, e.student_id
FROM univ.enrolment e
JOIN univ.course_offering o ON o.offering_id = e.offering_id
WHERE e.grade < 10
  AND o.term = 'SPRING'
  AND o.acad_year = 2026;

-- ----------------------------------------------------------------------------
-- Q3 · Catalogue tag search — the GIN index.
--
-- On 120 courses PostgreSQL is expected to keep the sequential scan: nine
-- heap pages are cheaper than a GIN bitmap for two matching rows.  The first
-- plan below is the default, honest result (possibly still Seq Scan).  The
-- second disables seq scans to prove that the GIN index is valid and to show
-- the cost of the index path.  results.md explains this planner decision.
-- ----------------------------------------------------------------------------
\echo ''
\echo '--- Q3 catalogue tag search — warm-up --------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT course_code, title, tags
FROM univ.course
WHERE tags @> ARRAY['databases'];

\echo '--- Q3 catalogue tag search — measured (default planner) -------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT course_code, title, tags
FROM univ.course
WHERE tags @> ARRAY['databases'];

\echo '--- Q3 catalogue tag search — forced GIN path (index validity) -------'
BEGIN;
SET LOCAL enable_seqscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT course_code, title, tags
FROM univ.course
WHERE tags @> ARRAY['databases'];
ROLLBACK;

-- ----------------------------------------------------------------------------
-- The write-cost trade-off is measured by the separate write_cost.sql script
-- (five repeated 5,000-row batches, median reported in results.md).
-- ----------------------------------------------------------------------------

\echo ''
\echo 'AFTER capture complete — record the numbers in results.md.'
