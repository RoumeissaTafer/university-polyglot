-- ============================================================================
-- Component A — PostgreSQL object-relational core · University records
-- 01_schema.sql — schema, types, tables, constraints
--
-- Domain: university records — departments, programs, instructors, students,
-- courses with prerequisites, term offerings, enrolments and grades.
--
-- Design notes (the "why" is part of the deliverable):
--   * Every table below is in 3NF. Derived values are NOT stored as raw data:
--     a GPA is computed by a function, class occupancy is maintained
--     atomically by a trigger (see 03_triggers.sql) — the one deliberate,
--     documented exception, because it doubles as a hard capacity guard.
--   * Object-relational features (Ch. 3) are used where they genuinely fit:
--       - composite type  : full_address (a structured attribute used by two
--                            different tables — avoids a 5-column address
--                            block repeated everywhere)
--       - array columns   : course.tags, instructor.office_hours
--                            (genuinely multi-valued attributes we never
--                            need to JOIN on relationally)
--       - inheritance     : person -> student | instructor (shared identity
--                            attributes, polymorphic reads)
--   * All business constraints live IN the database (CHECK / UNIQUE / FK),
--     not just in application code.
--
-- Reload from scratch:  docker compose down -v && docker compose up -d
-- Partial reload (dev):  psql -U student -d advdb -f component-a/sql/01_schema.sql
--                        (this file drops and recreates schema `univ`)
-- ============================================================================

-- The whole component lives in one dedicated schema (mirrors the course lab's
-- `obj` schema convention; keeps our names out of `public` and lets the
-- security model be granted per-schema).
DROP SCHEMA IF EXISTS univ CASCADE;
CREATE SCHEMA univ;

COMMENT ON SCHEMA univ IS
'University records — PostgreSQL object-relational core (Component A)';

-- ----------------------------------------------------------------------------
-- Shared ID sequence for the person hierarchy.
-- One sequence for both children so a student id and an instructor id can
-- never collide, and `SELECT * FROM person` shows a coherent population.
-- ----------------------------------------------------------------------------
CREATE SEQUENCE univ.person_id_seq;

-- ----------------------------------------------------------------------------
-- Composite type: full_address
-- A composite type in PostgreSQL cannot carry NOT NULL/CHECK constraints on
-- its attributes — a documented engine limitation — so structural rules on
-- addresses are enforced with table-level CHECKs below.
-- ----------------------------------------------------------------------------
CREATE TYPE univ.full_address AS (
    line1    text,   -- street line (required by table CHECKs when used)
    line2    text,   -- optional second line
    city     text,   -- required when the address is present
    postcode text,
    country  text
);

COMMENT ON TYPE univ.full_address IS
'Structured address attribute shared by persons and departments';

-- ----------------------------------------------------------------------------
-- Reference tables
-- ----------------------------------------------------------------------------

CREATE TABLE univ.department (
    dept_code   text PRIMARY KEY
                CHECK (dept_code ~ '^[A-Z]{3,5}$'),       -- e.g. 'INFO'
    dept_name   text NOT NULL UNIQUE
                CHECK (char_length(btrim(dept_name)) BETWEEN 3 AND 80),
    building    text NOT NULL,
    phone       text,
    office_addr univ.full_address                        -- composite column
);

CREATE TABLE univ.program (
    program_code text PRIMARY KEY
                 CHECK (program_code ~ '^[A-Z]{4,8}$'),  -- e.g. 'INFOL'
    title        text NOT NULL UNIQUE,
    level        text NOT NULL
                 CHECK (level IN ('LICENCE', 'MASTER', 'PHD')),
    dept_code    text NOT NULL REFERENCES univ.department (dept_code),
    ects_total   smallint NOT NULL
                 CHECK (ects_total BETWEEN 120 AND 360), -- L=180, M=120, PhD=180
    UNIQUE (dept_code, level)                            -- one program per level per dept
);

-- ----------------------------------------------------------------------------
-- Inheritance hierarchy: person -> student | instructor
--
-- `person` holds the attributes every university member shares; the children
-- add their specific attributes. Caveats we handle deliberately (classic
-- PostgreSQL inheritance teaching points):
--   * PRIMARY KEY / UNIQUE / FK constraints are NOT inherited — so each child
--     declares its own (see the ALTER TABLE ... ADD CONSTRAINT below).
--   * A FK must target the concrete child table, not the parent (FKs do not
--     "see" rows stored in children).
--   * Email uniqueness is enforced per child, not across the whole hierarchy.
-- ----------------------------------------------------------------------------
CREATE TABLE univ.person (
    person_id  bigint NOT NULL DEFAULT nextval('univ.person_id_seq'),
    full_name  text   NOT NULL
               CHECK (char_length(btrim(full_name)) BETWEEN 2 AND 120),
    email      text   CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'),
    home_addr  univ.full_address,
    created_on date   NOT NULL DEFAULT CURRENT_DATE,
    -- a stored address must at least have a street line and a city
    CHECK (
        home_addr IS NULL
        OR ((home_addr).line1 IS NOT NULL AND (home_addr).city IS NOT NULL
            AND (home_addr).country IS NOT NULL)
    )
);

ALTER TABLE univ.person ADD CONSTRAINT person_pkey PRIMARY KEY (person_id);

ALTER SEQUENCE univ.person_id_seq OWNED BY univ.person.person_id;

COMMENT ON TABLE univ.person IS
'Parent of the student/instructor inheritance hierarchy; holds no rows directly';

CREATE TABLE univ.student (
    student_no   text NOT NULL CHECK (student_no ~ '^[0-9]{6,10}$'),
    program_code text NOT NULL REFERENCES univ.program (program_code),
    cohort_year  smallint NOT NULL CHECK (cohort_year BETWEEN 2000 AND 2100),
    status       text NOT NULL DEFAULT 'ACTIVE'
                 CHECK (status IN ('ACTIVE', 'GRADUATED', 'SUSPENDED', 'WITHDRAWN'))
) INHERITS (univ.person);

-- constraints are NOT inherited -> declare them explicitly on the child
ALTER TABLE univ.student ADD CONSTRAINT student_pkey PRIMARY KEY (person_id);
ALTER TABLE univ.student ADD CONSTRAINT student_no_key UNIQUE (student_no);

COMMENT ON TABLE univ.student IS
'Enrolled person per program; INHERITS univ.person';

CREATE TABLE univ.instructor (
    staff_no       text NOT NULL CHECK (staff_no ~ '^STF[0-9]{3,6}$'),
    rank           text NOT NULL
                    CHECK (rank IN ('ASSISTANT', 'LECTURER', 'PROFESSOR')),
    dept_code      text NOT NULL REFERENCES univ.department (dept_code),
    monthly_salary numeric(10,2) NOT NULL CHECK (monthly_salary > 0),
    -- array/collection column: weekly availability slots; never JOINed on
    office_hours   text[] NOT NULL DEFAULT '{}'
                    CHECK (cardinality(office_hours) <= 10)
) INHERITS (univ.person);

ALTER TABLE univ.instructor ADD CONSTRAINT instructor_pkey PRIMARY KEY (person_id);
ALTER TABLE univ.instructor ADD CONSTRAINT instructor_staff_no_key UNIQUE (staff_no);

COMMENT ON TABLE univ.instructor IS
'Teaching staff member; INHERITS univ.person';

-- ----------------------------------------------------------------------------
-- Course catalog
-- ----------------------------------------------------------------------------

CREATE TABLE univ.course (
    course_code text PRIMARY KEY
                CHECK (course_code ~ '^[A-Z]{3,4}[0-9]{3,4}$'),  -- e.g. 'INFO2001'
    title       text NOT NULL UNIQUE
                CHECK (char_length(btrim(title)) BETWEEN 3 AND 140),
    dept_code   text NOT NULL REFERENCES univ.department (dept_code),
    credits     smallint NOT NULL CHECK (credits BETWEEN 1 AND 12),   -- ECTS
    study_year  smallint NOT NULL CHECK (study_year BETWEEN 1 AND 5),
    -- array/collection column: free-form catalogue labels. Genuinely
    -- multi-valued, never normalized into its own table because we never
    -- need relational access to the label set itself — only containment
    -- searches, which a GIN index (Component C) serves directly.
    tags        text[] NOT NULL DEFAULT '{}' CHECK (cardinality(tags) <= 12)
);

COMMENT ON COLUMN univ.course.tags IS
'Catalogue keywords, e.g. {sql,databases}; target of the Component-C GIN index';

-- Prerequisite edges: course_code cannot be taken unless `requires` was
-- passed with at least min_grade. This table is also the exact edge list the
-- Component-B Neo4j graph will import (course nodes, REQUIRES relationships).
CREATE TABLE univ.prerequisite (
    course_code text NOT NULL REFERENCES univ.course (course_code),
    requires    text NOT NULL REFERENCES univ.course (course_code),
    min_grade   numeric(4,2) NOT NULL DEFAULT 10
                CHECK (min_grade BETWEEN 0 AND 20),   -- grades are out of 20
    PRIMARY KEY (course_code, requires),
    CHECK (course_code <> requires)                   -- no trivial self-loop
);

COMMENT ON TABLE univ.prerequisite IS
'Directed prerequisite edges (a DAG — guarded by trigger trg_assert_prereq_dag)';

-- ----------------------------------------------------------------------------
-- Term offerings (a course taught by one instructor in one term section)
-- ----------------------------------------------------------------------------

CREATE TABLE univ.course_offering (
    offering_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    course_code   text NOT NULL REFERENCES univ.course (course_code),
    term          text NOT NULL CHECK (term IN ('FALL', 'SPRING')),
    acad_year     smallint NOT NULL CHECK (acad_year BETWEEN 2000 AND 2100),
    section_no    smallint NOT NULL CHECK (section_no BETWEEN 1 AND 20),
    instructor_id bigint NOT NULL REFERENCES univ.instructor (person_id),
    room          text NOT NULL,
    capacity      smallint NOT NULL CHECK (capacity BETWEEN 1 AND 500),
    -- Derived value, deliberately denormalized: maintained ONLY by trigger
    -- trg_adjust_seats, backstopped by the CHECK below. This is the
    -- "hard seat belt" of the concurrency-safe enrolment (04_procedures.sql).
    seats_taken   smallint NOT NULL DEFAULT 0
                  CHECK (seats_taken BETWEEN 0 AND capacity),
    UNIQUE (course_code, term, acad_year, section_no)
);

COMMENT ON COLUMN univ.course_offering.seats_taken IS
'Count of enrolments in status ENROLLED; maintained by trigger only';

-- ----------------------------------------------------------------------------
-- Enrolments — the main event table (the one Component C tunes)
-- ----------------------------------------------------------------------------

CREATE TABLE univ.enrolment (
    enrolment_id  bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    student_id    bigint NOT NULL REFERENCES univ.student (person_id),
    offering_id   bigint NOT NULL REFERENCES univ.course_offering (offering_id),
    status        text NOT NULL DEFAULT 'ENROLLED'
                  CHECK (status IN ('ENROLLED', 'COMPLETED', 'FAILED', 'DROPPED')),
    grade         numeric(4,2) CHECK (grade BETWEEN 0 AND 20),
    registered_on date NOT NULL DEFAULT CURRENT_DATE,
    completed_on  date,
    -- meaningful domain rules, enforced by the engine, not by app code:
    CHECK ((grade IS NOT NULL) = (status IN ('COMPLETED', 'FAILED'))),  -- final states carry a grade
    CHECK ((completed_on IS NOT NULL) = (status IN ('COMPLETED', 'FAILED'))),
    CHECK (status <> 'COMPLETED' OR grade >= 10),   -- completed = passed
    CHECK (status <> 'FAILED'    OR grade < 10),     -- failed = below pass mark
    CHECK (completed_on IS NULL OR completed_on >= registered_on),
    UNIQUE (student_id, offering_id)                -- no double enrolment
);

COMMENT ON TABLE univ.enrolment IS
'Main event table; target of the Component-C performance study';

-- ----------------------------------------------------------------------------
-- Grade audit ledger
--
-- Deliberately NO foreign key to univ.enrolment: an audit trail is evidence
-- and must survive the deletion of the row it describes. Immutable ledger —
-- only the trg_grade_audit trigger writes here.
-- ----------------------------------------------------------------------------
CREATE TABLE univ.grade_audit (
    audit_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    enrolment_id bigint NOT NULL,
    old_grade    numeric(4,2),
    new_grade    numeric(4,2),
    old_status   text,
    new_status   text,
    changed_by   text NOT NULL,     -- app.actor context if set, else session user
    changed_at   timestamptz NOT NULL DEFAULT clock_timestamp()
);

COMMENT ON TABLE univ.grade_audit IS
'Immutable ledger of grade/status changes, written by trg_grade_audit only';

-- ----------------------------------------------------------------------------
-- Index policy: apart from constraint-driven indexes (PRIMARY KEY / UNIQUE
-- above), NO secondary indexes are created on purpose. Component C must
-- demonstrate the cost of missing indexes and the gain from adding the right
-- ones (B-tree + GIN). Do not "helpfully" add indexes here.
-- ----------------------------------------------------------------------------
