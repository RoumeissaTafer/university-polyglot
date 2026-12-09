-- ============================================================================
-- tests/verify_project.sql — a compact evidence sheet for the defense
--
-- Run after a clean rebuild (and optionally after the Component-C study):
--   docker compose exec -T postgres psql -U student -d advdb \
--       -f /tests/verify_project.sql
--
-- Every SELECT is labelled; the expected value is in the comment.  This is
-- not a substitute for 09_demo.sql (which self-checks the business rules) or
-- the concurrency tests; it is the "show me the objects" checklist.
-- ============================================================================

\set ON_ERROR_STOP on
\pset pager off

\echo ''
\echo '=== 1. Object counts (PDF p. 2 checklist) =============================='
SELECT count(*) AS tables_in_univ
FROM information_schema.tables
WHERE table_schema = 'univ' AND table_type = 'BASE TABLE';       -- 10

SELECT count(*) AS user_functions
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'univ' AND p.prokind = 'f'
  AND p.prorettype <> 'trigger'::regtype;                         -- 5 business functions

SELECT count(*) AS user_procedures
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'univ' AND p.prokind = 'p';                     -- 4 (3 business + refresh)

SELECT count(*) AS user_triggers
FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'univ' AND NOT t.tgisinternal;                  -- 3
\echo 'Expected: 10 tables / 5 functions / 4 procedures / 3 triggers'

\echo ''
\echo '=== 2. Object-relational features ====================================='
SELECT typname AS composite_type FROM pg_type t
JOIN pg_namespace n ON n.oid = t.typnamespace
JOIN pg_class c ON c.oid = t.typrelid
WHERE n.nspname = 'univ' AND t.typtype = 'c' AND c.relkind = 'c';  -- full_address

SELECT table_name, column_name, data_type
FROM information_schema.columns
WHERE table_schema = 'univ' AND data_type = 'ARRAY'
ORDER BY table_name, column_name;                                 -- course.tags, instructor.office_hours

SELECT parent.relname AS parent, child.relname AS child
FROM pg_inherits i
JOIN pg_class parent ON parent.oid = i.inhparent
JOIN pg_class child  ON child.oid  = i.inhrelid
JOIN pg_namespace n ON n.oid = parent.relnamespace
WHERE n.nspname = 'univ'
ORDER BY child.relname;                                            -- person -> student, instructor

\echo ''
\echo '=== 3. Constraints and views ========================================='
SELECT contype, count(*) AS n
FROM pg_constraint c
JOIN pg_class t ON t.oid = c.conrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE n.nspname = 'univ'
GROUP BY contype
ORDER BY contype;                                                  -- p, f, c, u

SELECT table_name, table_type
FROM information_schema.tables
WHERE table_schema = 'univ' AND table_type = 'VIEW'
ORDER BY table_name;                                               -- v_section_summary, v_my_enrolments

SELECT matviewname FROM pg_matviews WHERE schemaname = 'univ';    -- mv_course_stats

\echo ''
\echo '=== 4. Security model ================================================'
SELECT rolname, rolbypassrls
FROM pg_roles
WHERE rolname IN ('univ_admin', 'app_write', 'app_read')
ORDER BY rolname;

SELECT tablename, rowsecurity AS rls_enabled
FROM pg_tables
WHERE schemaname = 'univ' AND rowsecurity
ORDER BY tablename;                                                -- student, enrolment

SELECT tablename, policyname
FROM pg_policies
WHERE schemaname = 'univ'
ORDER BY tablename, policyname;                                    -- 4 policies

\echo ''
\echo '--- RLS in action: no context -> 0 rows; student 6 -> own rows only ---'
SET ROLE app_read;
SELECT count(*) AS enrolment_rows_without_context FROM univ.enrolment;
SET app.student_id = '6';
SELECT count(*) AS enrolment_rows_for_student_6 FROM univ.enrolment;
RESET app.student_id;
RESET ROLE;

\echo ''
\echo '=== 5. Volume and integrity =========================================='
SELECT 'enrolment' AS table_name, count(*) FROM univ.enrolment
UNION ALL SELECT 'student', count(*) FROM univ.student
UNION ALL SELECT 'course_offering', count(*) FROM univ.course_offering
UNION ALL SELECT 'course', count(*) FROM univ.course
UNION ALL SELECT 'prerequisite', count(*) FROM univ.prerequisite
ORDER BY table_name;

SELECT count(*) AS seat_invariant_violations
FROM univ.course_offering
WHERE seats_taken > capacity;                                      -- 0

SELECT count(*) AS grade_audit_rows FROM univ.grade_audit;
SELECT count(*) AS materialized_course_rows FROM univ.mv_course_stats;

\echo ''
\echo '=== 6. Component-C baseline =========================================='
SELECT indexname
FROM pg_indexes
WHERE schemaname = 'univ' AND indexname LIKE 'idx_%'
ORDER BY indexname;
\echo '(empty on a clean rebuild; three indexes after component-c/indexes.sql)'

\echo ''
\echo 'Verification sheet complete.'
