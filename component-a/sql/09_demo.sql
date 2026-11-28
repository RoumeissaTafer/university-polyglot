-- ============================================================================
-- Component A · 09_demo.sql — guided tour + self-check
--
-- Runs automatically on first boot (see it in `docker compose logs postgres`)
-- and can be re-run any time:
--   docker compose exec postgres psql -U student -d advdb \
--       -f /docker-entrypoint-initdb.d/09_demo.sql
--
-- Structure:
--   (0) the object-relational structure        (read-only)
--   (1) the functions                          (read-only)
--   (2..4) the business operations             (one transaction, ROLLED BACK)
--   (5) the materialized view                  (autocommit)
--   (6) the security model, RLS included       (read-only, autocommit)
--
-- Self-checking: every "must fail" case is a DO block that CATCHES the
-- expected exception and re-raises if the engine did NOT refuse (so a
-- broken rule aborts the whole rebuild instead of passing silently).
-- The mutating part runs inside BEGIN ... ROLLBACK: the demo can be re-run
-- forever and the database stays pristine.
-- ============================================================================

\echo ''
\echo '=============================================================='
\echo ' Component A demo — University records (schema: univ)'
\echo '=============================================================='

SET search_path TO univ;
SET app.actor = 'registry-clerk (demo session)';

\echo ''
\echo '--- (0) Object-relational structure ---------------------------'

-- table inheritance: reading the PARENT returns rows stored in both children
\echo 'person (parent) — students and instructors in one polymorphic read:'
SELECT person_id, full_name, email FROM person ORDER BY person_id LIMIT 6;
\echo 'rows stored in the parent itself (expected 0 — children hold the data):'
SELECT count(*) AS rows_in_parent_only FROM ONLY person;

\echo 'composite type full_address — one structured column, dot-accessed:'
SELECT full_name, (home_addr).line1 AS street, (home_addr).city, (home_addr).country
FROM person WHERE home_addr IS NOT NULL ORDER BY person_id LIMIT 4;

\echo 'array column course.tags — unnest turns one cell into rows:'
SELECT course_code, unnest(tags) AS tag
FROM course WHERE course_code LIKE 'INFO2%' ORDER BY course_code, tag;

\echo 'array column instructor.office_hours:'
SELECT staff_no, full_name, office_hours FROM instructor ORDER BY person_id LIMIT 3;

\echo 'prerequisite graph is still a DAG (guarded by trigger):'
SELECT fn_prereq_acyclic() AS prereq_graph_is_a_dag;

\echo ''
\echo '--- (1) Functions doing real work ------------------------------'

\echo 'fn_gpa — credit-weighted average, derived on the fly (Amine, hand data):'
SELECT fn_gpa((SELECT person_id FROM student WHERE student_no = '202400001')) AS amine_gpa;

\echo 'fn_transcript — a whole formatted transcript (Lina, GRADUATED):'
SELECT * FROM fn_transcript((SELECT person_id FROM student WHERE student_no = '202400004'));

\echo 'fn_prereqs_met — admission validation for three different students:'
SELECT fn_prereqs_met((SELECT person_id FROM student WHERE student_no = '202400001'),
                      'INFO2001') AS amine_ready_for_bda,
       fn_prereqs_met((SELECT person_id FROM student WHERE student_no = '202400001'),
                      'INFO3001') AS amine_ready_for_advanced,
       fn_prereqs_met((SELECT person_id FROM student WHERE student_no = '202400002'),
                      'INFO2001') AS yasmine_ready_for_bda;

\echo 'the DAG guard trigger refuses a cycle (INFO1001 -> INFO3001):'
DO $$
BEGIN
    BEGIN
        INSERT INTO univ.prerequisite (course_code, requires, min_grade)
        VALUES ('INFO1001', 'INFO3001', 10);
        RAISE EXCEPTION 'demo self-check: the cycle must have been refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%PREREQ_CYCLE_DETECTED%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
END $$;

-- ===========================================================================
\echo ''
\echo '--- (2..4) Business operations (single transaction, rolled back) ---'

BEGIN;

\echo ''
\echo 'proc_enrol — the transaction-safe enrolment (Amine -> INFO2001):'
DO $$
DECLARE
    v_amine    bigint;
    v_offering bigint;
    v_taken    smallint;
BEGIN
    SELECT person_id INTO v_amine FROM univ.student WHERE student_no = '202400001';
    SELECT offering_id INTO v_offering FROM univ.course_offering
     WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026 AND section_no = 1;

    CALL univ.proc_enrol(v_amine, v_offering);

    SELECT seats_taken INTO v_taken FROM univ.course_offering
     WHERE offering_id = v_offering;
    RAISE NOTICE 'enrolled — section occupancy is now %/40', v_taken;
END $$;

SELECT course_code, term, acad_year, instructor, capacity, seats_taken, seats_free
FROM v_section_summary
WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026;

\echo ''
\echo 'the same procedure REFUSES everything it should refuse:'

DO $$
DECLARE v_student bigint; v_offering bigint;
BEGIN
    SELECT person_id INTO v_student FROM univ.student WHERE student_no = '202400002'; -- Yasmine
    SELECT offering_id INTO v_offering FROM univ.course_offering
     WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026 AND section_no = 1;
    BEGIN
        CALL univ.proc_enrol(v_student, v_offering);
        RAISE EXCEPTION 'demo self-check: Yasmine must be refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%PREREQ_NOT_MET%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
END $$;

DO $$
DECLARE v_student bigint; v_offering bigint;
BEGIN
    SELECT person_id INTO v_student FROM univ.student WHERE student_no = '202400004'; -- Lina, GRADUATED
    SELECT offering_id INTO v_offering FROM univ.course_offering
     WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026 AND section_no = 1;
    BEGIN
        CALL univ.proc_enrol(v_student, v_offering);
        RAISE EXCEPTION 'demo self-check: a GRADUATED student must be refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%STUDENT_NOT_ACTIVE%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
END $$;

DO $$
DECLARE v_student bigint; v_offering bigint;
BEGIN
    SELECT person_id INTO v_student FROM univ.student WHERE student_no = '202400006'; -- Nadir
    SELECT offering_id INTO v_offering FROM univ.course_offering
     WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026 AND section_no = 1;
    BEGIN
        CALL univ.proc_enrol(v_student, v_offering);
        RAISE EXCEPTION 'demo self-check: retaking a passed course must be refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%COURSE_ALREADY_PASSED%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
END $$;

DO $$
DECLARE v_student bigint; v_offering bigint;
BEGIN
    SELECT person_id INTO v_student FROM univ.student WHERE student_no = '202400003'; -- Karim
    SELECT offering_id INTO v_offering FROM univ.course_offering
     WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026 AND section_no = 1;
    BEGIN
        CALL univ.proc_enrol(v_student, v_offering);
        RAISE EXCEPTION 'demo self-check: a duplicate enrolment must be refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%ALREADY_ENROLLED%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
END $$;

\echo 'SECTION_FULL — a one-seat lab section, two concurrent-wannabes:'
DO $$
DECLARE
    v_off        bigint;
    v_s1         bigint;
    v_s2         bigint;
    v_instructor bigint;
BEGIN
    SELECT person_id INTO v_instructor FROM univ.instructor WHERE staff_no = 'STF00003';
    INSERT INTO univ.course_offering
        (course_code, term, acad_year, section_no, instructor_id, room, capacity)
    VALUES ('MATH1001', 'FALL', 2026, 6, v_instructor, 'Demo Lab', 1)
    RETURNING offering_id INTO v_off;

    SELECT person_id INTO v_s1 FROM univ.student WHERE student_no = '90000001';
    SELECT person_id INTO v_s2 FROM univ.student WHERE student_no = '90000002';

    CALL univ.proc_enrol(v_s1, v_off);   -- takes the only seat

    BEGIN
        CALL univ.proc_enrol(v_s2, v_off);
        RAISE EXCEPTION 'demo self-check: the second enroller must be refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%SECTION_FULL%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
    RAISE NOTICE 'the FOR UPDATE lock serializes both attempts; run'
                 ' tests/concurrency_test.sh for the true parallel proof';
END $$;
SELECT course_code, acad_year, section_no, room, capacity, seats_taken
FROM v_section_summary
WHERE course_code = 'MATH1001' AND term = 'FALL' AND acad_year = 2026 AND section_no = 6;

\echo ''
\echo 'proc_submit_grade — grading rights belong to the section instructor:'
DO $$
DECLARE
    v_amine     bigint;
    v_amina     bigint;
    v_bencheikh bigint;
    v_enrolment bigint;
BEGIN
    SELECT person_id INTO v_amine     FROM univ.student    WHERE student_no = '202400001';
    SELECT person_id INTO v_amina     FROM univ.instructor WHERE staff_no  = 'STF00002';
    SELECT person_id INTO v_bencheikh FROM univ.instructor WHERE staff_no  = 'STF00001';
    SELECT e.enrolment_id INTO v_enrolment
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    WHERE e.student_id = v_amine AND o.course_code = 'INFO2001'
      AND o.term = 'FALL' AND o.acad_year = 2026 AND o.section_no = 1;

    BEGIN  -- a colleague who does not teach this section cannot grade it
        CALL univ.proc_submit_grade(v_bencheikh, v_enrolment, 15.00);
        RAISE EXCEPTION 'demo self-check: the wrong instructor must be refused';
    EXCEPTION WHEN OTHERS THEN
        IF SQLERRM NOT LIKE '%NOT_SECTION_INSTRUCTOR%' THEN RAISE; END IF;
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;

    CALL univ.proc_submit_grade(v_amina, v_enrolment, 16.25);
    RAISE NOTICE 'Amina recorded 16.25 — status is now COMPLETED, seat freed';
END $$;

SELECT course_code, term, acad_year, capacity, seats_taken, seats_free
FROM v_section_summary
WHERE course_code = 'INFO2001' AND term = 'FALL' AND acad_year = 2026;

\echo ''
\echo 'proc_withdraw — Yasmine drops INFO1002 (seat freed, audit written):'
DO $$
DECLARE
    v_yasmine   bigint;
    v_enrolment bigint;
BEGIN
    SELECT person_id INTO v_yasmine FROM univ.student WHERE student_no = '202400002';
    SELECT e.enrolment_id INTO v_enrolment
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    WHERE e.student_id = v_yasmine AND o.course_code = 'INFO1002'
      AND o.term = 'FALL' AND o.acad_year = 2026 AND o.section_no = 1;

    CALL univ.proc_withdraw(v_yasmine, v_enrolment);
END $$;

\echo ''
\echo 'an ops correction done with plain SQL (no app.actor set) — the audit'
\echo 'trigger still catches it and names the session user:'
SET app.actor = '';
UPDATE univ.enrolment SET grade = 17.00
WHERE enrolment_id = (
    SELECT e.enrolment_id
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    WHERE e.student_id = (SELECT person_id FROM univ.student WHERE student_no = '202400001')
      AND o.course_code = 'INFO1001' AND o.term = 'SPRING' AND o.acad_year = 2025
);

SELECT enrolment_id, old_grade, new_grade, old_status, new_status, changed_by
FROM univ.grade_audit ORDER BY audit_id DESC LIMIT 8;

ROLLBACK;
\echo 'transaction rolled back — the demo left the database pristine.'

-- ===========================================================================
\echo ''
\echo '--- (5) Materialized view (autocommit) -------------------------'

CALL univ.proc_refresh_course_stats();

SELECT course_code, title, dept_name, enrolments_total, enrolments_active,
       avg_grade, pass_rate_pct
FROM univ.mv_course_stats
WHERE course_code IN ('INFO1001', 'INFO2001', 'INFO3001')
ORDER BY course_code;

SELECT count(*) AS courses_cached_in_matview FROM univ.mv_course_stats;

-- ===========================================================================
\echo ''
\echo '--- (6) Security model — roles, grants, row-level security ------'

SELECT person_id AS amine_id FROM univ.student WHERE student_no = '202400001' \gset
SELECT person_id AS nadir_id FROM univ.student WHERE student_no = '202400006' \gset

SET ROLE app_read;
\echo 'as app_read with NO student context (default deny — zero rows):'
SELECT count(*) AS students_visible   FROM univ.student;
SELECT count(*) AS enrolments_visible FROM univ.enrolment;

\echo 'the application sets the per-request context:'
SET app.student_id = :'amine_id';
SELECT count(*) AS students_visible_now FROM univ.student;
SELECT course_code, term, acad_year, status, grade FROM v_my_enrolments;
SELECT fn_gpa(:'amine_id') AS my_gpa;
SELECT fn_gpa(:'nadir_id') AS other_students_gpa;   -- NULL: RLS filters the read

\echo 'and a portal role can never write, whatever it tries:'
DO $$
BEGIN
    BEGIN
        EXECUTE 'INSERT INTO univ.enrolment (student_id, offering_id) VALUES (1, 1)';
        RAISE EXCEPTION 'demo self-check: app_read must never write';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE 'OK — refused: %', SQLERRM;
    END;
END $$;

SET app.student_id = '';
RESET ROLE;

\echo 'the trusted backend app_write reads for any student:'
SET ROLE app_write;
SELECT fn_prereqs_met((SELECT person_id FROM univ.student WHERE student_no = '202400002'),
                      'INFO2001') AS backend_check_yasmine;
RESET ROLE;

\echo 'the operations role univ_admin sees everything (BYPASSRLS):'
SET ROLE univ_admin;
SELECT count(*) AS enrolments_admin_sees FROM univ.enrolment;
RESET ROLE;

\echo ''
\echo '=============================================================='
\echo ' Demo finished. Concurrency proof: tests/concurrency_test.sh'
\echo '=============================================================='
