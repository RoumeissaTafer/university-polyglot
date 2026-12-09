-- ============================================================================
-- Optional Citus bonus · single_node.sql
--
-- Baseline: the standard Component-A PostgreSQL 18 database, forced to the
-- un-indexed "before" plan so the comparison isolates distribution rather
-- than Component C's indexes.  (Component C's tuned numbers are also shown
-- in results.md; they are faster than Citus for this dataset.)
--
-- Five warm runs per query; the median is reported.  The EXPLAIN at the end
-- records the sequential plan.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

SET enable_indexscan = off;
SET enable_bitmapscan = off;
SET enable_indexonlyscan = off;

\timing on

\echo ''
\echo '=== Single-node PostgreSQL 18 — Q1 roster (offering 301) ==============='
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';

\echo ''
\echo '=== Single-node PostgreSQL 18 — Q2 failing grades ======================'
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;

\echo ''
\echo '--- Q1 plan (forced sequential scan) ----------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';

\echo '--- Q2 plan (forced sequential scan) ----------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM univ.enrolment WHERE grade < 10;

RESET enable_indexscan;
RESET enable_bitmapscan;
RESET enable_indexonlyscan;
