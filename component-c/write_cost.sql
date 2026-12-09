-- ============================================================================
-- Component C · write_cost.sql — the index trade-off experiment
--
-- Run this twice:
--   1. on the fresh, un-tuned database   -> write_before.txt
--   2. after indexes.sql                 -> write_after.txt
--
-- Method: five independent 5,000-row batches.  Every batch inserts into a
-- scratch offering and is rolled back, so the database is unchanged.  ALL
-- triggers are disabled inside the transaction so the measurement isolates
-- heap + index maintenance from the seat-counter and FK triggers (which are
-- identical in both runs).  The median of the five runs is reported in
-- results.md; the first row also pays cold-cache cost, the remaining four
-- are warm.
--
-- The GIN index is on univ.course, which these INSERTs do not touch; the
-- measured delta therefore comes from the two new B-trees on enrolment.
--
--   docker compose exec -T postgres psql -U student -d advdb \
--       -f /component-c-pg/write_cost.sql
-- ============================================================================

\set ON_ERROR_STOP on
\timing on

\echo ''
\echo '=== write-cost run 1/5 ==='
BEGIN;
ALTER TABLE univ.enrolment DISABLE TRIGGER ALL;
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
VALUES ('INFO1001', 'FALL', 2026, 20,
        (SELECT min(person_id) FROM univ.instructor), 'Bench', 500)
RETURNING offering_id AS bench_offering
\gset
INSERT INTO univ.enrolment (student_id, offering_id)
SELECT person_id, :bench_offering
FROM univ.student
WHERE status = 'ACTIVE'
ORDER BY person_id
LIMIT 5000;
ROLLBACK;

\echo '=== write-cost run 2/5 ==='
BEGIN;
ALTER TABLE univ.enrolment DISABLE TRIGGER ALL;
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
VALUES ('INFO1001', 'FALL', 2026, 20,
        (SELECT min(person_id) FROM univ.instructor), 'Bench', 500)
RETURNING offering_id AS bench_offering
\gset
INSERT INTO univ.enrolment (student_id, offering_id)
SELECT person_id, :bench_offering
FROM univ.student
WHERE status = 'ACTIVE'
ORDER BY person_id
LIMIT 5000;
ROLLBACK;

\echo '=== write-cost run 3/5 ==='
BEGIN;
ALTER TABLE univ.enrolment DISABLE TRIGGER ALL;
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
VALUES ('INFO1001', 'FALL', 2026, 20,
        (SELECT min(person_id) FROM univ.instructor), 'Bench', 500)
RETURNING offering_id AS bench_offering
\gset
INSERT INTO univ.enrolment (student_id, offering_id)
SELECT person_id, :bench_offering
FROM univ.student
WHERE status = 'ACTIVE'
ORDER BY person_id
LIMIT 5000;
ROLLBACK;

\echo '=== write-cost run 4/5 ==='
BEGIN;
ALTER TABLE univ.enrolment DISABLE TRIGGER ALL;
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
VALUES ('INFO1001', 'FALL', 2026, 20,
        (SELECT min(person_id) FROM univ.instructor), 'Bench', 500)
RETURNING offering_id AS bench_offering
\gset
INSERT INTO univ.enrolment (student_id, offering_id)
SELECT person_id, :bench_offering
FROM univ.student
WHERE status = 'ACTIVE'
ORDER BY person_id
LIMIT 5000;
ROLLBACK;

\echo '=== write-cost run 5/5 ==='
BEGIN;
ALTER TABLE univ.enrolment DISABLE TRIGGER ALL;
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
VALUES ('INFO1001', 'FALL', 2026, 20,
        (SELECT min(person_id) FROM univ.instructor), 'Bench', 500)
RETURNING offering_id AS bench_offering
\gset
INSERT INTO univ.enrolment (student_id, offering_id)
SELECT person_id, :bench_offering
FROM univ.student
WHERE status = 'ACTIVE'
ORDER BY person_id
LIMIT 5000;
ROLLBACK;

\echo ''
\echo 'Write-cost capture complete — median of the five INSERT timings is the value to report.'
