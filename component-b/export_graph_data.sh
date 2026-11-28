#!/usr/bin/env bash
# ============================================================================
# Component B — regenerate the Neo4j CSV snapshot from Component A.
#
# Run from anywhere (Git Bash / Linux / macOS):
#   bash component-b/export_graph_data.sh
#
# Requires the PostgreSQL service to be up and seeded:
#   docker compose up -d postgres
#
# It writes component-b/data/*.csv, the exact files load_graph.cypher imports.
# The committed CSVs are a snapshot; re-run this only after changing
# Component A's catalogue/seed, then reload the graph.
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p component-b/data

copy() {
    local file="$1"
    local sql="$2"
    docker compose exec -T postgres psql -U student -d advdb \
        -v ON_ERROR_STOP=1 \
        -c "COPY (${sql}) TO STDOUT WITH (FORMAT csv, HEADER true)" \
        > "component-b/data/${file}"
    printf 'wrote component-b/data/%s\n' "${file}"
}

# The graph slice: every hand-written student (2024xxxx / 90000xxx) plus the
# first 2,000 generated students, with their complete enrolment history.
PICKED="
    SELECT person_id FROM univ.student
    WHERE student_no LIKE '2024%'
       OR student_no LIKE '90000%'
       OR student_no IN (
            SELECT student_no FROM univ.student
            WHERE student_no LIKE '0%'
            ORDER BY student_no
            LIMIT 2000)
"

copy departments.csv "
    SELECT dept_code AS code, dept_name AS name, building
    FROM univ.department ORDER BY dept_code
"

copy programs.csv "
    SELECT program_code AS code, title, level, dept_code AS \"deptCode\"
    FROM univ.program ORDER BY program_code
"

copy courses.csv "
    SELECT course_code AS code, title, credits, study_year AS \"studyYear\",
           dept_code AS \"deptCode\", array_to_string(tags, '|') AS tags
    FROM univ.course ORDER BY course_code
"

copy students.csv "
    WITH picked AS (${PICKED})
    SELECT s.student_no AS \"studentNo\", s.full_name AS name, s.status,
           s.cohort_year AS \"cohortYear\", s.program_code AS \"programCode\"
    FROM univ.student s JOIN picked p ON p.person_id = s.person_id
    ORDER BY s.student_no
"

copy prerequisites.csv "
    SELECT course_code AS \"courseCode\", requires AS \"requiresCode\",
           min_grade AS \"minGrade\"
    FROM univ.prerequisite ORDER BY course_code, requires
"

copy passed.csv "
    WITH picked AS (${PICKED})
    SELECT DISTINCT ON (s.student_no, o.course_code)
           s.student_no AS \"studentNo\", o.course_code AS \"courseCode\",
           e.grade, o.acad_year AS \"year\", o.term
    FROM univ.enrolment e
    JOIN univ.student s ON s.person_id = e.student_id
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    JOIN picked p ON p.person_id = s.person_id
    WHERE e.status = 'COMPLETED'
    ORDER BY s.student_no, o.course_code, e.grade DESC,
             o.acad_year DESC, o.term DESC
"

copy failed.csv "
    WITH picked AS (${PICKED})
    SELECT DISTINCT ON (s.student_no, o.course_code)
           s.student_no AS \"studentNo\", o.course_code AS \"courseCode\",
           e.grade, o.acad_year AS \"year\", o.term
    FROM univ.enrolment e
    JOIN univ.student s ON s.person_id = e.student_id
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    JOIN picked p ON p.person_id = s.person_id
    WHERE e.status = 'FAILED'
    ORDER BY s.student_no, o.course_code, e.grade DESC,
             o.acad_year DESC, o.term DESC
"

copy enrolled.csv "
    WITH picked AS (${PICKED})
    SELECT DISTINCT ON (s.student_no, o.course_code)
           s.student_no AS \"studentNo\", o.course_code AS \"courseCode\",
           o.acad_year AS \"year\", o.term
    FROM univ.enrolment e
    JOIN univ.student s ON s.person_id = e.student_id
    JOIN univ.course_offering o ON o.offering_id = e.offering_id
    JOIN picked p ON p.person_id = s.person_id
    WHERE e.status = 'ENROLLED'
    ORDER BY s.student_no, o.course_code, o.acad_year DESC, o.term DESC
"

printf '\nSnapshot complete. Reload the graph with:\n'
printf '  docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw -f /component-b/load_graph.cypher\n'
