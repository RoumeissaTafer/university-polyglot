-- ============================================================================
-- Optional Citus bonus · distributed.sql
--
-- Same two queries on the Citus coordinator.  Q1 prunes to one shard because
-- offering_id is the distribution column; Q2 fans out to all 8 shards.
-- Five warm runs per query; the median is reported.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

\timing on

\echo ''
\echo '=== Citus 14.2 / PostgreSQL 17 — Q1 roster (offering 301) =============='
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
\echo '=== Citus 14.2 / PostgreSQL 17 — Q2 failing grades ====================='
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
SELECT count(*) FROM univ.enrolment WHERE grade < 10;

\echo ''
\echo '--- Q1 plan (Task Count should be 1) ----------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM univ.enrolment
WHERE offering_id = 301 AND status = 'ENROLLED';

\echo '--- Q2 plan (Task Count should be 8) ----------------------------------'
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM univ.enrolment WHERE grade < 10;
