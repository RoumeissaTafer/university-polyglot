-- ============================================================================
-- Component C · indexes.sql — the tuned state
--
-- Run AFTER before.sql has been captured.  This file is deliberately kept
-- OUT of /docker-entrypoint-initdb.d: a clean `down -v && up -d` must still
-- produce the un-tuned database, otherwise the "before" measurement no
-- longer exists for the marker.
--
--   docker compose exec -T postgres psql -U student -d advdb \
--       -f /component-c-pg/indexes.sql
--
-- Three indexes, one per workload:
--   Q1 roster            -> B-tree (offering_id, status)
--   Q2 failing grades    -> partial B-tree (grade) WHERE grade < 10
--   Q3 catalogue tags    -> GIN (tags)                     [the required GIN]
-- ============================================================================

\set ON_ERROR_STOP on

-- Q1: the equality predicate is offering_id + status.  Column order matters:
-- offering_id is selective, status is the second key so the roster can be
-- answered by an index scan without visiting the heap for non-enrolled rows.
CREATE INDEX IF NOT EXISTS idx_enrolment_offering_status
    ON univ.enrolment (offering_id, status);

COMMENT ON INDEX univ.idx_enrolment_offering_status IS
'Component C / Q1: section roster (offering_id, status)';

-- Q2: only failing grades are queried (grade < 10).  A partial index is
-- smaller and cheaper to maintain than indexing all 163k grades, and it
-- contains exactly the rows the registrar query needs.
CREATE INDEX IF NOT EXISTS idx_enrolment_failed_grade
    ON univ.enrolment (grade)
    WHERE grade < 10;

COMMENT ON INDEX univ.idx_enrolment_failed_grade IS
'Component C / Q2: partial B-tree for failing-grade reports';

-- Q3: array containment (`tags @> ARRAY[...]`) is the operator class GIN
-- supports; a B-tree cannot answer it.  Required GIN index of the brief.
CREATE INDEX IF NOT EXISTS idx_course_tags_gin
    ON univ.course USING GIN (tags);

COMMENT ON INDEX univ.idx_course_tags_gin IS
'Component C / Q3: GIN index for catalogue tag containment';

-- Fresh statistics are part of the tuning: without ANALYZE the planner may
-- keep using the pre-index estimates.
ANALYZE univ.enrolment;
ANALYZE univ.course;

\echo ''
\echo 'Indexes created:'
SELECT indexrelname AS indexname,
       pg_size_pretty(pg_relation_size(indexrelid)) AS size
FROM pg_stat_user_indexes
WHERE schemaname = 'univ'
  AND indexrelname LIKE 'idx_%'
ORDER BY indexrelname;

\echo 'Now run after.sql to capture the tuned plans and timings.'
