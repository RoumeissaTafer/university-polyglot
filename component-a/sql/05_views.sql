-- ============================================================================
-- Component A · 05_views.sql — one view, one materialized view (+ refresh)
--
-- The three read models and their security reasoning:
--
--   v_section_summary    regular view (runs with the VIEW OWNER's rights):
--                        public catalog data (titles, rooms, instructors,
--                        seat counts). No personal data -> bypassing RLS
--                        here is safe and saves a join of grants.
--
--   v_my_enrolments      security_invoker view (runs with the CALLER's
--                        rights, PostgreSQL 15+): the student-facing portal
--                        view. It MUST NOT bypass row-level security, so
--                        app_read sees exactly its own rows.
--
--   mv_course_stats     materialized view: per-course aggregates that are
--                        expensive to compute over ~170k enrolments and
--                        stale-enough-to-cache. Refreshed via
--                        proc_refresh_course_stats (CONCURRENTLY: readers
--                        never blocked, requires the unique index below).
-- ============================================================================

CREATE OR REPLACE VIEW univ.v_section_summary AS
SELECT o.offering_id,
       o.course_code,
       c.title                     AS course_title,
       o.term,
       o.acad_year,
       o.section_no,
       i.full_name                 AS instructor,
       i.office_hours,             -- array column surfaced to the catalog UI
       o.room,
       o.capacity,
       o.seats_taken,
       o.capacity - o.seats_taken  AS seats_free
FROM univ.course_offering o
JOIN univ.course c         ON c.course_code = o.course_code
JOIN univ.instructor i     ON i.person_id = o.instructor_id;

COMMENT ON VIEW univ.v_section_summary IS
'Catalog view: who teaches what, where, and how many seats are left';

CREATE OR REPLACE VIEW univ.v_my_enrolments
WITH (security_invoker = true) AS
SELECT e.enrolment_id,
       e.student_id,
       c.course_code,
       c.title                AS course_title,
       o.term,
       o.acad_year,
       e.status,
       e.grade,
       e.registered_on,
       e.completed_on
FROM univ.enrolment e
JOIN univ.course_offering o ON o.offering_id = e.offering_id
JOIN univ.course c          ON c.course_code = o.course_code
WHERE e.student_id = univ.fn_current_student_id();

COMMENT ON VIEW univ.v_my_enrolments IS
'Student portal view; invoker-security so RLS policies apply (self rows only)';

CREATE MATERIALIZED VIEW univ.mv_course_stats AS
SELECT c.course_code,
       c.title,
       d.dept_name,
       count(e.enrolment_id)                                    AS enrolments_total,
       count(*) FILTER (WHERE e.status = 'ENROLLED')            AS enrolments_active,
       round(avg(e.grade), 2)                                   AS avg_grade,
       round(100.0 * count(*) FILTER (WHERE e.status = 'COMPLETED')
             / NULLIF(count(e.grade), 0), 1)                    AS pass_rate_pct
FROM univ.course c
JOIN univ.department d   ON d.dept_code = c.dept_code
LEFT JOIN univ.course_offering o ON o.course_code = c.course_code
LEFT JOIN univ.enrolment e      ON e.offering_id = o.offering_id
GROUP BY c.course_code, c.title, d.dept_name
WITH NO DATA;   -- populated by the first refresh in 08_seed_volume.sql

-- CONCURRENTLY refresh needs a unique index to diff old vs new rows
CREATE UNIQUE INDEX ux_mv_course_stats ON univ.mv_course_stats (course_code);

COMMENT ON MATERIALIZED VIEW univ.mv_course_stats IS
'Per-course aggregates over all enrolments; refresh with proc_refresh_course_stats';

-- Refresh procedure: SECURITY DEFINER so the trusted backend (app_write) can
-- refresh without owning the matview. CONCURRENTLY never blocks readers —
-- note REFRESH is a utility statement, hence the EXECUTE dynamic call.
CREATE OR REPLACE PROCEDURE univ.proc_refresh_course_stats()
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = univ, pg_temp
AS $$
BEGIN
    EXECUTE 'REFRESH MATERIALIZED VIEW CONCURRENTLY univ.mv_course_stats';
END;
$$;

COMMENT ON PROCEDURE univ.proc_refresh_course_stats() IS
'Non-blocking refresh of mv_course_stats (CONCURRENTLY)';
