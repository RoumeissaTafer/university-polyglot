-- ============================================================================
-- Component A · 02_functions.sql — PL/pgSQL functions doing real work
--
--   fn_current_student_id()  security helper: which student is "me" this session
--   fn_gpa(student)          derived value: credit-weighted average grade
--   fn_prereqs_met(s, c)     validation: may this student enrol in course c?
--   fn_transcript(student)   set-returning: full formatted transcript
--   fn_prereq_acyclic()      validation: is the prerequisite graph still a DAG?
--
-- Security posture: these are SECURITY INVOKER functions (default): they run
-- with the CALLER'S privileges, so row-level security policies apply to
-- whoever calls them. Only the write procedures in 04 are SECURITY DEFINER.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Session identity for row-level security.
-- The application sets a custom GUC per request:
--     SET app.student_id = '42';
-- Unset (or blank) means "no student context" -> NULL -> default-deny policies.
-- `missing_ok => true` (the 2nd argument) returns NULL instead of erroring.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_current_student_id()
RETURNS bigint
LANGUAGE sql STABLE
AS $$
    SELECT NULLIF(current_setting('app.student_id', true), '')::bigint;
$$;

COMMENT ON FUNCTION univ.fn_current_student_id() IS
'Reads the per-request student context (app.student_id); NULL when unset';

-- ----------------------------------------------------------------------------
-- GPA — the textbook "derived value": never stored, always computed.
-- Credit-weighted mean of every graded enrolment (grades are on a 0-20
-- scale, Algerian university convention: 10 = pass).
-- Returns NULL for students with no graded course yet.
--
-- SECURITY INVOKER note: called as app_read with a student context, the
-- inner SELECT is filtered by RLS, so one student can only ever compute
-- their own GPA — the function cannot be abused to read others'.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_gpa(p_student_id bigint)
RETURNS numeric(4,2)
LANGUAGE sql STABLE
AS $$
    SELECT round(sum(c.credits * e.grade) / NULLIF(sum(c.credits), 0), 2)
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    JOIN univ.course c         ON c.course_code = o.course_code
    WHERE e.student_id = p_student_id
      AND e.grade IS NOT NULL;
$$;

COMMENT ON FUNCTION univ.fn_gpa(bigint) IS
'Credit-weighted GPA on the 0-20 scale; derived, never stored';

-- ----------------------------------------------------------------------------
-- Prerequisite validation: can student p meet ALL entry requirements of
-- course p_course_code? True when the course has no prerequisites at all,
-- or every required course was passed with at least its min_grade.
-- Used by proc_enrol; also callable standalone.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_prereqs_met(p_student_id bigint,
                                               p_course_code text)
RETURNS boolean
LANGUAGE sql STABLE
AS $$
    SELECT NOT EXISTS (
        SELECT 1
        FROM univ.prerequisite p
        WHERE p.course_code = $2
          AND NOT EXISTS (
              SELECT 1
              FROM univ.enrolment e
              JOIN univ.course_offering o ON o.offering_id = e.offering_id
              WHERE e.student_id = $1
                AND o.course_code = p.requires
                AND e.grade IS NOT NULL
                AND e.grade >= p.min_grade
          )
    );
$$;

COMMENT ON FUNCTION univ.fn_prereqs_met(bigint, text) IS
'True iff every prerequisite of the course was passed at its required grade';

-- ----------------------------------------------------------------------------
-- Transcript: set-returning function (a query parameterized by student).
-- The natural companion of the student-facing view — anything the UI needs,
-- in registration order.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_transcript(p_student_id bigint)
RETURNS TABLE (course_code text,
               course_title text,
               term text,
               acad_year smallint,
               credits smallint,
               status text,
               grade numeric(4,2),
               completed_on date)
LANGUAGE sql STABLE
AS $$
    SELECT c.course_code, c.title, o.term, o.acad_year, c.credits,
           e.status, e.grade, e.completed_on
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    JOIN univ.course c         ON c.course_code = o.course_code
    WHERE e.student_id = p_student_id
    ORDER BY o.acad_year, o.term, c.course_code;
$$;

COMMENT ON FUNCTION univ.fn_transcript(bigint) IS
'Ordered transcript rows for one student';

-- ----------------------------------------------------------------------------
-- DAG guard for the prerequisite graph.
-- A cycle through edge (A requires B) exists iff B can reach A by following
-- prerequisite edges — checked with a recursive CTE over the edge table.
-- The trigger trg_assert_prereq_dag (03_triggers.sql) calls this on every
-- write to univ.prerequisite, so the graph is ALWAYS acyclic — which is
-- also the precondition for Component B to mirror it into Neo4j.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_prereq_acyclic()
RETURNS boolean
LANGUAGE sql STABLE
AS $$
    SELECT NOT EXISTS (
        WITH RECURSIVE reach(origin, node) AS (
            SELECT course_code, requires FROM univ.prerequisite
            UNION                                   -- UNION (not ALL): the closure is finite
            SELECT r.origin, p.requires
            FROM reach r
            JOIN univ.prerequisite p ON p.course_code = r.node
        )
        SELECT 1
        FROM univ.prerequisite pr
        WHERE EXISTS (
            SELECT 1
            FROM reach r
            WHERE r.origin = pr.requires      -- edge (A -> B): does B reach A?
              AND r.node = pr.course_code
        )
    );
$$;

COMMENT ON FUNCTION univ.fn_prereq_acyclic() IS
'True iff the prerequisite graph has no cycle (keeps it Neo4j-importable)';
