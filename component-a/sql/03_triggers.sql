-- ============================================================================
-- Component A · 03_triggers.sql — trigger-maintained invariants
--
--   trg_adjust_seats     derived value: univ.course_offering.seats_taken
--   trg_grade_audit      auditing: immutable ledger of grade/status changes
--   trg_assert_prereq_dag validation: prerequisite graph must stay acyclic
--
-- Why triggers and not application code? Because the invariant must hold no
-- matter WHO writes: the reference seed, the bulk volume seed, the SECURITY
-- DEFINER procedures, or a DBA with a psql session. Application-side logic
-- is optional in a well-designed database; engine-side invariants are not.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- 1. Seat counter — the derived value behind the concurrency-safe enrolment.
--
--    seats_taken on course_offering counts enrolments in status ENROLLED.
--    The trigger maintains it on INSERT / UPDATE / DELETE, so the CHECK
--    constraint seats_taken <= capacity is enforced by the ENGINE on every
--    write path. Under concurrent enrolment (READ COMMITTED), the second
--    writer's UPDATE of the same offering row blocks on the first writer's
--    row lock, re-reads the committed counter, and its own CHECK then fails
--    -> oversubscription is physically impossible, even for a write that
--    bypassed proc_enrol.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_adjust_seats()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status = 'ENROLLED' THEN
            UPDATE univ.course_offering
               SET seats_taken = seats_taken + 1
             WHERE offering_id = NEW.offering_id;
        END IF;
    ELSIF TG_OP = 'DELETE' THEN
        IF OLD.status = 'ENROLLED' THEN
            UPDATE univ.course_offering
               SET seats_taken = seats_taken - 1
             WHERE offering_id = OLD.offering_id;
        END IF;
    ELSE  -- UPDATE: only move the counter when the seat occupancy changed
        IF OLD.status = 'ENROLLED' AND NEW.status <> 'ENROLLED' THEN
            UPDATE univ.course_offering
               SET seats_taken = seats_taken - 1
             WHERE offering_id = NEW.offering_id;
        ELSIF OLD.status <> 'ENROLLED' AND NEW.status = 'ENROLLED' THEN
            UPDATE univ.course_offering
               SET seats_taken = seats_taken + 1
             WHERE offering_id = NEW.offering_id;
        END IF;
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$;

CREATE TRIGGER trg_adjust_seats
AFTER INSERT OR UPDATE OR DELETE ON univ.enrolment
FOR EACH ROW EXECUTE FUNCTION univ.fn_adjust_seats();

-- ----------------------------------------------------------------------------
-- 2. Grade audit — who changed which grade, from what, to what, when.
--    Fires on any UPDATE that targets grade or status; the IS DISTINCT FROM
--    guard skips updates that mention the columns but change nothing.
--    `changed_by` prefers the application actor context (app.actor), falling
--    back to the session user — so the ledger names a person, not just a
--    database connection.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_grade_audit()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.grade  IS DISTINCT FROM NEW.grade
    OR OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO univ.grade_audit
            (enrolment_id, old_grade, new_grade, old_status, new_status, changed_by)
        VALUES
            (OLD.enrolment_id, OLD.grade, NEW.grade, OLD.status, NEW.status,
             coalesce(NULLIF(current_setting('app.actor', true), ''), session_user));
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_grade_audit
AFTER UPDATE OF grade, status ON univ.enrolment
FOR EACH ROW EXECUTE FUNCTION univ.fn_grade_audit();

-- ----------------------------------------------------------------------------
-- 3. Prerequisite DAG guard. The prerequisite table is meant to become the
--    Neo4j course graph (Component B); a cycle would corrupt every path
--    query and make "prerequisites satisfied" undecidable. This trigger
--    refuses any write that closes a cycle. Statement-level is enough (the
--    check is over the whole edge set) and cheaper than per-row.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION univ.fn_assert_prereq_dag()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT univ.fn_prereq_acyclic() THEN
        RAISE EXCEPTION 'PREREQ_CYCLE_DETECTED: the prerequisite graph would contain a cycle'
            USING HINT = 'Course prerequisite edges must stay acyclic (they feed the Neo4j component).';
    END IF;
    RETURN NULL;  -- return value ignored for statement-level AFTER triggers
END;
$$;

CREATE TRIGGER trg_assert_prereq_dag
AFTER INSERT OR UPDATE ON univ.prerequisite
FOR EACH STATEMENT EXECUTE FUNCTION univ.fn_assert_prereq_dag();
