-- ============================================================================
-- Component C · before.sql — capture the un-tuned baseline
--
-- Run this on a FRESH database (after `docker compose down -v && up -d`),
-- BEFORE running indexes.sql.  It only reads, plus one benchmark that is
-- rolled back, so it is safe to run more than once as long as no Component-C
-- index exists yet.
--
--   docker compose exec -T postgres psql -U student -d advdb \
--       -f /component-c-pg/before.sql
--
-- (The repository mounts component-c at /component-c-pg in the helper
--  scripts; from the host use the local path with `docker cp` or `-f`.)
--
-- The three representative queries are the ones used in results.md:
--   Q1  section roster (portal / instructor workload)
--   Q2  failing grades in the most recent completed term (registrar)
--   Q3  catalogue search by tag (array containment)
--
-- Each query is executed twice: the first execution warms the cache, the
-- second is the one reported in results.md.  The plan text for both is kept
-- in the raw output so the measurement is auditable.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off
\timing on

\echo ''
\echo '============================================================'
\echo ' Component C — BEFORE tuning (no secondary indexes)'
\echo '============================================================'

-- ----------------------------------------------------------------------------
-- 0. Volume evidence: the study is meaningless on a toy table.
--    The brief asks for a main event table in the 100k–1M range.
-- ----------------------------------------------------------------------------
\echo ''
\echo '--- Table volume -------------------------------------------------------'
SELECT 'enrolment'       AS table_name, count(*) AS rows FROM univ.enrolment
UNION ALL
SELECT 'course_offering', count(*) FROM univ.course_offering
UNION ALL
SELECT 'student',         count(*) FROM univ.student
UNION ALL
SELECT 'course',          count(*) FROM univ.course
ORDER BY table_name;

-- Prove that no Component-C index exists yet (the "before" is honest).
SELECT indexname
FROM pg_indexes
WHERE schemaname = 'univ'
  AND tablename IN ('enrolment', 'course')
  AND indexname LIKE 'idx_%'
ORDER BY indexname;

-- ----------------------------------------------------------------------------
-- Q1 · Section roster
--
-- Business question: "Who is currently enrolled in this section?"
-- The busiest ENROLLED section is selected dynamically so the query stays
-- meaningful after a random rebuild.  The predicate does not lead with
-- student_id, so the UNIQUE (student_id, offering_id) index cannot help.
-- ----------------------------------------------------------------------------
SELECT o.offering_id AS q1_offering
FROM univ.course_offering o
JOIN univ.enrolment e ON e.offering_id = o.offering_id
WHERE e.status = 'ENROLLED'
GROUP BY o.offering_id
ORDER BY count(*) DESC, o.offering_id
LIMIT 1
\gset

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
-- Q2 · Failing grades in the most recent completed term
--
-- Business question: "Which students failed a course in SPRING 2026?"
-- The term filter is on course_offering; the grade filter is on the 163k-row
-- event table.  No index supports `grade < 10`, so this is a full scan.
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
-- Q3 · Catalogue search by tag
--
-- Business question: "Which courses are tagged `databases`?"
-- Containment on a text[] column; the correct index is GIN, added in
-- indexes.sql.  On a 120-row catalogue PostgreSQL may still prefer one
-- sequential page — see results.md for the honest interpretation.
-- ----------------------------------------------------------------------------
\echo ''
\echo '--- Q3 catalogue tag search — warm-up --------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT course_code, title, tags
FROM univ.course
WHERE tags @> ARRAY['databases'];

\echo '--- Q3 catalogue tag search — measured run ---------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT course_code, title, tags
FROM univ.course
WHERE tags @> ARRAY['databases'];

-- ----------------------------------------------------------------------------
-- The write-cost trade-off is measured by the separate write_cost.sql script
-- (five repeated 5,000-row batches, median reported in results.md).
-- ----------------------------------------------------------------------------

\echo ''
\echo 'BEFORE capture complete — now run indexes.sql, then after.sql.'
