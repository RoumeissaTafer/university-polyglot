-- ============================================================================
-- Component A · 04_procedures.sql — business operations in PL/pgSQL
--
--   proc_enrol(student, offering)       enrol: the CRITICAL operation
--   proc_submit_grade(instructor, ...)  grade: only the section's instructor
--   proc_withdraw(student, enrolment)   drop: frees the seat via the trigger
--
-- THE CONCURRENCY ARGUMENT (the graded point of Component A):
--
--   One section, capacity 40, one seat left, two students clicking "enrol"
--   at the same millisecond in two separate sessions.
--
--   Without protection (READ COMMITTED, no locking):
--     T1 reads seats_taken = 39  -> decides OK
--     T2 reads seats_taken = 39  -> decides OK      (T1 not committed yet)
--     T1 inserts, T2 inserts                      -> 41 students in 40 seats.
--   That anomaly is a WRITE SKEW / lost-update on the derived occupancy:
--   two transactions read overlapping state and each commits a write that
--   invalidates the other's decision. The DB never detects it — no single
--   statement is wrong; only the SEQUENCE is.
--
--   Our fix (belt and braces):
--     1. proc_enrol locks the offering row: SELECT ... FOR UPDATE FIRST.
--        The second transaction BLOCKS on that row lock; when T1 commits,
--        T2 re-reads the committed seats_taken (39+1 = 40) and is rejected
--        with a clean SECTION_FULL error. Anomalies prevented: write skew
--        AND the duplicate-enrolment race (both would-be enrollers of the
--        same section serialize on the same offering row).
--     2. Even a writer that bypasses proc_enrol is still stopped: the
--        trg_adjust_seats trigger bumps seats_taken under the same row
--        lock, and the seats_taken <= capacity CHECK aborts the insert.
--   Alternative we did NOT choose: SERIALIZABLE isolation + retry-on-40001.
--   It works, but it turns every caller into a retry loop and risks
--   serialization failures elsewhere; one explicit row lock on the ONE
--   contended resource (the section) is the surgical solution.
--
--   All three procedures are SECURITY DEFINER with a pinned search_path:
--   application roles get EXECUTE only (see 06_security.sql) — the
--   procedures are the only door through which enrolment data can change,
--   and they always enforce the business rules, whoever calls them.
-- ============================================================================

CREATE OR REPLACE PROCEDURE univ.proc_enrol(p_student_id  bigint,
                                            p_offering_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = univ, pg_temp
AS $$
DECLARE
    v_student_status text;
    v_offering       univ.course_offering%ROWTYPE;
BEGIN
    -- (1) The student must exist and be ACTIVE. -----------------------------
    SELECT status INTO v_student_status
    FROM univ.student WHERE person_id = p_student_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'STUDENT_NOT_FOUND: %', p_student_id;
    END IF;
    IF v_student_status <> 'ACTIVE' THEN
        RAISE EXCEPTION 'STUDENT_NOT_ACTIVE: status is %', v_student_status
            USING HINT = 'Only ACTIVE students may enrol.';
    END IF;

    -- (2) Lock the section row FIRST. ---------------------------------------
    -- Everything that decides against a shared mutable state must happen
    -- AFTER this lock, or it is vulnerable to read-then-act races.
    SELECT * INTO v_offering
    FROM univ.course_offering
    WHERE offering_id = p_offering_id
    FOR UPDATE;                       -- << the concurrency-critical line

    IF NOT FOUND THEN
        RAISE EXCEPTION 'OFFERING_NOT_FOUND: %', p_offering_id;
    END IF;

    -- (3) No duplicate: same student, same section. --------------------------
    -- (Also backstopped by the UNIQUE (student_id, offering_id) constraint,
    --  and unreachable in a race: concurrent enrollers of the same section
    --  serialize on the row lock taken in step 2.)
    PERFORM 1
    FROM univ.enrolment
    WHERE student_id = p_student_id
      AND offering_id = p_offering_id;

    IF FOUND THEN
        RAISE EXCEPTION 'ALREADY_ENROLLED: student % in offering %',
                        p_student_id, p_offering_id;
    END IF;

    -- (4) Policy: a passed course is never retaken. --------------------------
    -- (A FAILED one may be — that is a normal re-sit.)
    PERFORM 1
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    WHERE e.student_id  = p_student_id
      AND o.course_code = v_offering.course_code
      AND e.status      = 'COMPLETED';

    IF FOUND THEN
        RAISE EXCEPTION 'COURSE_ALREADY_PASSED: %', v_offering.course_code
            USING HINT = 'The student already COMPLETED this course.';
    END IF;

    -- (5) Prerequisites must be satisfied. -----------------------------------
    IF NOT univ.fn_prereqs_met(p_student_id, v_offering.course_code) THEN
        RAISE EXCEPTION 'PREREQ_NOT_MET: %', v_offering.course_code
            USING HINT = 'Missing prerequisite course(s) or minimum grade.';
    END IF;

    -- (6) Capacity — read AFTER the lock, so it reflects everything
    --     committed by concurrent enrolments in this same section. ----------
    IF v_offering.seats_taken >= v_offering.capacity THEN
        RAISE EXCEPTION 'SECTION_FULL: % % % (%/%)',
                        v_offering.course_code, v_offering.term,
                        v_offering.acad_year, v_offering.seats_taken,
                        v_offering.capacity;
    END IF;

    -- (7) Enrol. The trigger bumps seats_taken; the CHECK on the counter is
    --     the physical backstop should anything ever race past us.
    INSERT INTO univ.enrolment (student_id, offering_id)
    VALUES (p_student_id, p_offering_id);
END;
$$;

COMMENT ON PROCEDURE univ.proc_enrol(bigint, bigint) IS
'Transaction-safe enrolment: FOR UPDATE lock on the section prevents seat write-skew';

-- ----------------------------------------------------------------------------
-- Submit a final grade. Business rules enforced here:
--   * grade in the 0..20 domain;
--   * only the section's OWN instructor may grade it;
--   * only a currently ENROLLED row can be finalized;
--   * grade >= 10 -> COMPLETED, below -> FAILED (mirrors the CHECKs).
-- Every change lands in grade_audit via trg_grade_audit.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE univ.proc_submit_grade(p_instructor_id bigint,
                                                    p_enrolment_id  bigint,
                                                    p_grade         numeric)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = univ, pg_temp
AS $$
DECLARE
    v_status        text;
    v_course_code   text;
    v_off_instr     bigint;
BEGIN
    IF p_grade IS NULL OR p_grade < 0 OR p_grade > 20 THEN
        RAISE EXCEPTION 'GRADE_OUT_OF_RANGE: % (expected 0..20)', p_grade;
    END IF;

    SELECT e.status, o.course_code, o.instructor_id
      INTO v_status, v_course_code, v_off_instr
    FROM univ.enrolment e
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    WHERE e.enrolment_id = p_enrolment_id
    FOR UPDATE OF e;                          -- lock the row being finalized

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ENROLMENT_NOT_FOUND: %', p_enrolment_id;
    END IF;

    IF v_off_instr <> p_instructor_id THEN
        RAISE EXCEPTION 'NOT_SECTION_INSTRUCTOR: enrolment % belongs to offering taught by %',
                        p_enrolment_id, v_off_instr;
    END IF;

    IF v_status <> 'ENROLLED' THEN
        RAISE EXCEPTION 'NOT_CURRENTLY_ENROLLED: status is %', v_status;
    END IF;

    UPDATE univ.enrolment
       SET grade        = round(p_grade, 2),
           status       = CASE WHEN p_grade >= 10 THEN 'COMPLETED' ELSE 'FAILED' END,
           completed_on = CURRENT_DATE
     WHERE enrolment_id = p_enrolment_id;
    -- trg_grade_audit records the change; trg_adjust_seats frees the seat.
END;
$$;

COMMENT ON PROCEDURE univ.proc_submit_grade(bigint, bigint, numeric) IS
'Finalize a grade — only by the section instructor; audited by trigger';

-- ----------------------------------------------------------------------------
-- Withdraw (drop) an active enrolment. Only the owning student's row can be
-- dropped, only while ENROLLED. The seat-counter trigger frees the seat and
-- the audit trigger keeps evidence of the change.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE univ.proc_withdraw(p_student_id  bigint,
                                                p_enrolment_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = univ, pg_temp
AS $$
DECLARE
    v_owner   bigint;
    v_status  text;
BEGIN
    SELECT student_id, status INTO v_owner, v_status
    FROM univ.enrolment
    WHERE enrolment_id = p_enrolment_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'ENROLMENT_NOT_FOUND: %', p_enrolment_id;
    END IF;

    IF v_owner <> p_student_id THEN
        RAISE EXCEPTION 'ENROLMENT_BELONGS_TO_OTHER_STUDENT: %', p_enrolment_id;
    END IF;

    IF v_status <> 'ENROLLED' THEN
        RAISE EXCEPTION 'ONLY_ACTIVE_ENROLMENT_CAN_BE_DROPPED: status is %', v_status;
    END IF;

    UPDATE univ.enrolment
       SET status = 'DROPPED'
     WHERE enrolment_id = p_enrolment_id;
END;
$$;

COMMENT ON PROCEDURE univ.proc_withdraw(bigint, bigint) IS
'Drop an active enrolment; seat freed and change audited by triggers';
