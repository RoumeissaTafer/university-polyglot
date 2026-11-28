-- ============================================================================
-- Component A · 06_security.sql — roles, privileges, row-level security
--
-- Three NOLOGIN application roles (demo access is via SET ROLE; a real
-- deployment would give them LOGIN passwords and connect as them):
--
--   univ_admin   operations: full DML/DDL on the schema, BYPASSRLS
--   app_write    trusted backend: reads everything, WRITES ONLY through the
--                SECURITY DEFINER procedures — no direct table DML at all,
--                so every enrolment/grade/drop passes the business rules.
--   app_read     student-facing API: read-only, and on the two personal
--                tables (student, enrolment) it sees ONLY rows that match
--                the per-request context `SET app.student_id = '<id>'`
--                (row-level security). No context -> zero rows: default deny.
--
-- Design principles:
--   * least privilege: every role holds exactly what its workload needs;
--   * default deny: PUBLIC gets nothing (CREATE on public schema, database
--     CONNECT, and EXECUTE on functions are all revoked first);
--   * the database does not trust the application: personal rows are
--     filtered by RLS policies, not by WHERE clauses in app SQL.
-- ============================================================================

-- Roles (guarded so the file can be re-run on an already-bootstrapped cluster)
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'univ_admin') THEN
        EXECUTE 'CREATE ROLE univ_admin NOLOGIN';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_write') THEN
        EXECUTE 'CREATE ROLE app_write NOLOGIN';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_read') THEN
        EXECUTE 'CREATE ROLE app_read NOLOGIN';
    END IF;
END
$$;

COMMENT ON ROLE univ_admin IS 'University DB operations role: full control, bypasses RLS';
COMMENT ON ROLE app_write   IS 'Trusted application backend: reads + EXECUTE on procedures only';
COMMENT ON ROLE app_read     IS 'Student-facing role: read-only, RLS-filtered to own rows';

-- ----------------------------------------------------------------------------
-- Default-deny cleanup
-- ----------------------------------------------------------------------------
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON DATABASE advdb FROM PUBLIC;          -- must match POSTGRES_DB
GRANT CONNECT ON DATABASE advdb TO univ_admin, app_write, app_read;

GRANT USAGE ON SCHEMA univ TO univ_admin, app_write, app_read;
-- (no CREATE on schema univ for anyone but the owner — new schemas grant
--  nothing to PUBLIC by default, so there is nothing extra to revoke)

-- Functions are executable by PUBLIC by default — revoke, then re-grant
-- per role. This is what makes the procedures the ONLY write door.
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA univ FROM PUBLIC;

-- ----------------------------------------------------------------------------
-- univ_admin: full control (operations, migrations, audits)
-- ----------------------------------------------------------------------------
GRANT ALL PRIVILEGES ON ALL TABLES    IN SCHEMA univ TO univ_admin;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA univ TO univ_admin;
GRANT EXECUTE      ON ALL FUNCTIONS IN SCHEMA univ TO univ_admin;  -- includes procedures
ALTER ROLE univ_admin BYPASSRLS;

-- ----------------------------------------------------------------------------
-- app_write: the trusted backend. Reads everything it needs; writes nothing
-- directly — enrol/grade/withdraw/refresh go through the procedures.
-- ----------------------------------------------------------------------------
GRANT SELECT ON univ.department, univ.program, univ.course,
                univ.prerequisite, univ.course_offering,
                univ.instructor, univ.student, univ.enrolment TO app_write;

GRANT EXECUTE ON FUNCTION univ.fn_gpa(bigint),
                       univ.fn_prereqs_met(bigint, text),
                       univ.fn_transcript(bigint)
                       TO app_write;

GRANT EXECUTE ON PROCEDURE univ.proc_enrol(bigint, bigint),
                       univ.proc_submit_grade(bigint, bigint, numeric),
                       univ.proc_withdraw(bigint, bigint),
                       univ.proc_refresh_course_stats()
                       TO app_write;

-- ----------------------------------------------------------------------------
-- app_read: the student portal. Catalog tables fully visible; personal
-- tables granted but RLS-filtered (see policies below); views visible.
-- ----------------------------------------------------------------------------
GRANT SELECT ON univ.department, univ.program, univ.course,
                univ.prerequisite, univ.course_offering,
                univ.instructor TO app_read;

-- personal tables: the GRANT alone is not enough — RLS policies below
-- decide WHICH rows are visible
GRANT SELECT ON univ.student, univ.enrolment TO app_read;

GRANT SELECT ON univ.v_section_summary,
                univ.v_my_enrolments,
                univ.mv_course_stats TO app_read;

GRANT EXECUTE ON FUNCTION univ.fn_gpa(bigint),
                       univ.fn_transcript(bigint),
                       univ.fn_current_student_id()
                       TO app_read;

-- NOTE: app_read gets no EXECUTE on fn_prereqs_met: it reads other students'
-- enrolments internally, and the portal has no business exposing it.

-- ----------------------------------------------------------------------------
-- Row-level security on the personal tables.
-- The table owner (and superusers) bypass RLS unless FORCE — deliberate: the
-- owner is the trusted engine room (seed scripts, SECURITY DEFINER
-- procedures, view v_section_summary). Everyone else is policy-filtered.
-- ----------------------------------------------------------------------------
ALTER TABLE univ.student   ENABLE ROW LEVEL SECURITY;
ALTER TABLE univ.enrolment ENABLE ROW LEVEL SECURITY;

-- policies are dropped first so this file can be re-run safely
DROP POLICY IF EXISTS pol_student_self   ON univ.student;
DROP POLICY IF EXISTS pol_enrolment_self ON univ.enrolment;
DROP POLICY IF EXISTS pol_student_backend   ON univ.student;
DROP POLICY IF EXISTS pol_enrolment_backend ON univ.enrolment;

-- app_read sees a student row only when it IS that student (session context)
CREATE POLICY pol_student_self ON univ.student
    FOR SELECT TO app_read
    USING (person_id = univ.fn_current_student_id());

CREATE POLICY pol_enrolment_self ON univ.enrolment
    FOR SELECT TO app_read
    USING (student_id = univ.fn_current_student_id());

-- app_write is the trusted backend: it services ALL students, so it may see
-- and (if ever granted direct DML, which we deliberately do not do) touch
-- every row. fn_gpa called by app_write therefore works for any student.
CREATE POLICY pol_student_backend ON univ.student
    TO app_write
    USING (true) WITH CHECK (true);

CREATE POLICY pol_enrolment_backend ON univ.enrolment
    TO app_write
    USING (true) WITH CHECK (true);

COMMENT ON POLICY pol_student_self   ON univ.student   IS 'app_read: own row only (app.student_id context)';
COMMENT ON POLICY pol_enrolment_self ON univ.enrolment IS 'app_read: own enrolments only';
