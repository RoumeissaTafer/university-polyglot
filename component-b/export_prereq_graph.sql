-- ============================================================================
-- OPTIONAL HELPER for Component B — export the prerequisite graph.
--
-- Component B must model the SAME domain natively in Neo4j (course nodes,
-- REQUIRES relationships with min_grade as edge property). Run this as the
-- Neo4j builder when you want an exact snapshot of the relational edge list:
--
--   docker compose exec postgres psql -U student -d advdb \
--       -f /component-b/export_prereq_graph.sql
--
-- (the compose file mounts ./component-b into the neo4j container at
--  /component-b), or from the host:
--
--   docker compose exec -T postgres psql -U student -d advdb -A -t \
--       -c "SELECT ..." > component-b/prereq_edges.csv
--
-- Implemented Cypher model (see load_graph.cypher in this folder):
--   (:Course {code, title, credits, studyYear, tags})
--   (:Student {studentNo, name, status, cohortYear})
--   [:REQUIRES {minGrade}]        <- from univ.prerequisite (this export)
--   [:PASSED {grade, year, term}] <- from a COMPLETED enrolment
--   [:FAILED {grade, year, term}] <- from a FAILED enrolment
--   [:ENROLLED_IN {year, term}]   <- from a current enrolment
--
-- The access pattern that makes the graph a genuinely better fit:
--   "Which courses must Amine pass, in what order, before Bases de Données
--    Avancées?" — a variable-length path traversal (transitive closure of
--   REQUIRES), which is one MATCH..* hop in Cypher but a recursive CTE in
--   SQL, and semantically awkward to normalize (the edge table IS the
--   graph; joins through it are an impedance mismatch).
-- ============================================================================

\echo 'Course nodes (copy into LOAD CSV / a Cypher seed):'
SELECT course_code AS code, title, dept_code AS dept, credits, study_year
FROM univ.course ORDER BY course_code;

\echo 'Prerequisite edges — the exact Neo4j REQUIRES import list:'
SELECT course_code, requires, min_grade
FROM univ.prerequisite ORDER BY course_code, requires;

\echo 'DAG sanity (must be true):'
SELECT univ.fn_prereq_acyclic() AS prerequisite_graph_is_acyclic;

\echo 'Node/edge volume available for the import:'
SELECT (SELECT count(*) FROM univ.course)       AS course_nodes,
       (SELECT count(*) FROM univ.prerequisite)  AS requires_edges,
       (SELECT count(*) FROM univ.student)       AS student_nodes,
       (SELECT count(*) FROM univ.enrolment)     AS enrolment_edges;
