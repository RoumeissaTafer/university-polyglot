// ============================================================================
// Component B — Neo4j prerequisite graph · load_graph.cypher
//
// Native graph model (not a copy of the SQL tables):
//
//   (:Department {code, name, building})
//   (:Program    {code, title, level})       -[:OWNED_BY]-> (:Department)
//   (:Course     {code, title, credits, studyYear, tags})
//                                            -[:BELONGS_TO]-> (:Department)
//   (:Course)-[:REQUIRES {minGrade}]->(:Course)          <- the DAG
//   (:Student    {studentNo, name, status, cohortYear})
//                                            -[:STUDIES_IN]-> (:Program)
//   (:Student)-[:PASSED    {grade, year, term}]->(:Course)
//   (:Student)-[:FAILED    {grade, year, term}]->(:Course)
//   (:Student)-[:ENROLLED_IN {year, term}]->(:Course)
//
// The CSVs in component-b/data are a snapshot exported from Component A
// (see export_graph_data.sh for the exact extraction queries). Course and
// prerequisite rows are the complete A catalogue (120 + 112); the student
// slice is the 47 hand-written students plus 2,000 generated ones, with all
// of their enrolment history (~62k relationship rows).
//
// Run from the host (Neo4j container, Component B profile):
//   docker compose --profile graph up -d
//   docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
//       -f /component-b/load_graph.cypher
//
// Re-running is safe: the script wipes the graph first (dedicated instance).
// ============================================================================

// ---------------------------------------------------------------------------
// 0. Clean slate — this Neo4j instance is dedicated to Component B.
// ---------------------------------------------------------------------------
MATCH (n) DETACH DELETE n;

// ---------------------------------------------------------------------------
// 1. Uniqueness constraints (also create the backing indexes used by MERGE)
// ---------------------------------------------------------------------------
CREATE CONSTRAINT department_code IF NOT EXISTS
FOR (d:Department) REQUIRE d.code IS UNIQUE;

CREATE CONSTRAINT program_code IF NOT EXISTS
FOR (p:Program) REQUIRE p.code IS UNIQUE;

CREATE CONSTRAINT course_code IF NOT EXISTS
FOR (c:Course) REQUIRE c.code IS UNIQUE;

CREATE CONSTRAINT student_no IF NOT EXISTS
FOR (s:Student) REQUIRE s.studentNo IS UNIQUE;

// ---------------------------------------------------------------------------
// 2. Reference nodes
// ---------------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///departments.csv' AS row
MERGE (d:Department {code: row.code})
SET d.name = row.name,
    d.building = row.building;

LOAD CSV WITH HEADERS FROM 'file:///programs.csv' AS row
MERGE (p:Program {code: row.code})
SET p.title = row.title,
    p.level = row.level
WITH p, row
MATCH (d:Department {code: row.deptCode})
MERGE (p)-[:OWNED_BY]->(d);

LOAD CSV WITH HEADERS FROM 'file:///courses.csv' AS row
MERGE (c:Course {code: row.code})
SET c.title = row.title,
    c.credits = toInteger(row.credits),
    c.studyYear = toInteger(row.studyYear),
    c.tags = split(row.tags, '|')
WITH c, row
MATCH (d:Department {code: row.deptCode})
MERGE (c)-[:BELONGS_TO]->(d);

// ---------------------------------------------------------------------------
// 3. The prerequisite DAG — one edge per univ.prerequisite row
// ---------------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///prerequisites.csv' AS row
MATCH (c:Course {code: row.courseCode})
MATCH (pre:Course {code: row.requiresCode})
MERGE (c)-[r:REQUIRES]->(pre)
SET r.minGrade = toFloat(row.minGrade);

// ---------------------------------------------------------------------------
// 4. Student entities and their program membership
// ---------------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///students.csv' AS row
MERGE (s:Student {studentNo: row.studentNo})
SET s.name = row.name,
    s.status = row.status,
    s.cohortYear = toInteger(row.cohortYear)
WITH s, row
MATCH (p:Program {code: row.programCode})
MERGE (s)-[:STUDIES_IN]->(p);

// ---------------------------------------------------------------------------
// 5. Student history as first-class relationships
//    PASSED/FAILED collapse repeated attempts to the best attempt per course;
//    ENROLLED_IN is the current (FALL 2026) registration.
// ---------------------------------------------------------------------------
LOAD CSV WITH HEADERS FROM 'file:///passed.csv' AS row
MATCH (s:Student {studentNo: row.studentNo})
MATCH (c:Course {code: row.courseCode})
MERGE (s)-[r:PASSED]->(c)
SET r.grade = toFloat(row.grade),
    r.year = toInteger(row.year),
    r.term = row.term;

LOAD CSV WITH HEADERS FROM 'file:///failed.csv' AS row
MATCH (s:Student {studentNo: row.studentNo})
MATCH (c:Course {code: row.courseCode})
MERGE (s)-[r:FAILED]->(c)
SET r.grade = toFloat(row.grade),
    r.year = toInteger(row.year),
    r.term = row.term;

LOAD CSV WITH HEADERS FROM 'file:///enrolled.csv' AS row
MATCH (s:Student {studentNo: row.studentNo})
MATCH (c:Course {code: row.courseCode})
MERGE (s)-[r:ENROLLED_IN]->(c)
SET r.year = toInteger(row.year),
    r.term = row.term;

// ---------------------------------------------------------------------------
// 6. Load report — what the graph now contains
// ---------------------------------------------------------------------------
CALL { MATCH (n:Department) RETURN count(n) AS departments }
CALL { MATCH (n:Program)    RETURN count(n) AS programs }
CALL { MATCH (n:Course)     RETURN count(n) AS courses }
CALL { MATCH (n:Student)    RETURN count(n) AS students }
CALL { MATCH ()-[r:REQUIRES]->()    RETURN count(r) AS requiresEdges }
CALL { MATCH ()-[r:PASSED]->()      RETURN count(r) AS passedEdges }
CALL { MATCH ()-[r:FAILED]->()      RETURN count(r) AS failedEdges }
CALL { MATCH ()-[r:ENROLLED_IN]->() RETURN count(r) AS enrolledEdges }
RETURN departments, programs, courses, students,
       requiresEdges, passedEdges, failedEdges, enrolledEdges;

