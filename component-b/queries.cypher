// ============================================================================
// Component B — Neo4j prerequisite graph · queries.cypher
//
// Seven required "meaningful queries" (plus a DAG integrity check) over the
// same University-records domain as Component A. Each query is preceded by
// the real question it answers and the graph idea it demonstrates.
//
// Run:
//   docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
//       -f /component-b/queries.cypher
// ============================================================================


// ---------------------------------------------------------------------------
// Q0 · DAG integrity check (sanity, not one of the seven)
// Question: does any course transitively require itself?
// Expected: 0 cycles — the prerequisite graph is a DAG.
// ---------------------------------------------------------------------------
MATCH p = (c:Course)-[:REQUIRES*1..]->(c)
RETURN count(p) AS cycles;


// ---------------------------------------------------------------------------
// Q1 · Transitive prerequisites of a target course  [variable-length path]
// Question: "What must a student pass before Bases de Données Avancées
//            (INFO3001), and in what order?"
// The * traversal walks the DAG backwards; depth = longest path from the
// target, so deepest foundations come first. This is the query the brief's
// "path/traversal" line asks for.
// ---------------------------------------------------------------------------
MATCH p = (target:Course {code: 'INFO3001'})-[:REQUIRES*1..]->(pre:Course)
RETURN pre.code AS course,
       pre.title AS title,
       max(length(p)) AS depthFromTarget
ORDER BY depthFromTarget DESC, course;


// ---------------------------------------------------------------------------
// Q2 · Reverse reachability — the impact of one foundation course
// Question: "If MATH1001 (Analyse I) is not passed, which courses become
//            unreachable?"
// Follows REQUIRES in reverse (downstream courses -> MATH1001). `hops` is
// the shortest distance; `paths` counts the dependency routes.
// ---------------------------------------------------------------------------
MATCH p = (downstream:Course)-[:REQUIRES*1..]->(:Course {code: 'MATH1001'})
RETURN downstream.code AS course,
       downstream.title AS title,
       min(length(p)) AS hops,
       count(*) AS paths
ORDER BY hops, course;


// ---------------------------------------------------------------------------
// Q3 · Personal study plan — graph + student history in one pattern
// Question: "What is Amine's remaining study plan for INFO3001, in
//            dependency order?"
// Starts from the target, walks all prerequisites (including the target at
// depth 0), and removes what Amine already passed or is currently taking.
// Q3 is pass/fail; the edge threshold is audited separately in Q7. Amine's
// passes all clear the required minGrade, so this plan is exact for him.
// ---------------------------------------------------------------------------
MATCH (s:Student {studentNo: '202400001'})
MATCH p = (target:Course {code: 'INFO3001'})-[:REQUIRES*0..]->(need:Course)
WHERE NOT (s)-[:PASSED]->(need)
  AND NOT (s)-[:ENROLLED_IN]->(need)
RETURN need.code AS course,
       need.title AS title,
       max(length(p)) AS depthFromTarget,
       [(need)-[:REQUIRES]->(pre:Course) | pre.code] AS directPrereqs
ORDER BY depthFromTarget DESC, course;


// ---------------------------------------------------------------------------
// Q4 · Longest prerequisite chain per department  [aggregation]
// Question: "How deep is the prerequisite ladder in each department?"
// Longest path per department; also shows how many courses have prereqs.
// A second query prints the single deepest chain as readable course codes.
// ---------------------------------------------------------------------------
MATCH p = (leaf:Course)-[:REQUIRES*1..]->(:Course)
WITH leaf, max(length(p)) AS chainLength
MATCH (leaf)-[:BELONGS_TO]->(d:Department)
RETURN d.code AS department,
       max(chainLength) AS longestChain,
       count(*) AS coursesWithPrereqs
ORDER BY longestChain DESC, department;

MATCH p = (leaf:Course)-[:REQUIRES*1..]->(:Course)
WITH p
ORDER BY length(p) DESC
LIMIT 1
RETURN length(p) AS chainLength,
       [n IN nodes(p) | n.code] AS deepestChain;


// ---------------------------------------------------------------------------
// Q5 · Bottleneck courses  [aggregation over transitive dependents]
// Question: "Which core courses unlock the most of the catalogue?"
// Counts direct and transitive dependents per course — the graph-native
// version of "critical path / centrality" analysis. We restrict to the
// hand-written curriculum (codes 1xxx-3xxx) so the six generated 5xxx module
// ladders, which are deliberately deep, do not drown the pedagogically
// meaningful foundation courses.
// ---------------------------------------------------------------------------
MATCH (c:Course)<-[:REQUIRES]-(direct:Course)
WHERE c.code =~ '[A-Z]{3,4}[1-3][0-9]{3}'
OPTIONAL MATCH (c)<-[:REQUIRES*1..]-(all:Course)
RETURN c.code AS course,
       c.title AS title,
       count(DISTINCT direct) AS directDependents,
       count(DISTINCT all) AS transitiveDependents
ORDER BY transitiveDependents DESC, directDependents DESC, course
LIMIT 10;


// ---------------------------------------------------------------------------
// Q6 · What can this student take next?  [pattern + anti-join]
// Question: "Which courses is Amine eligible for right now?"
// A course qualifies when he has not passed/taken it AND every direct
// prerequisite was passed with at least the edge's minGrade.
// ---------------------------------------------------------------------------
MATCH (s:Student {studentNo: '202400001'})
MATCH (c:Course)
WHERE s.status = 'ACTIVE'
  AND NOT (s)-[:PASSED]->(c)
  AND NOT (s)-[:ENROLLED_IN]->(c)
  AND NOT EXISTS {
      MATCH (c)-[req:REQUIRES]->(pre:Course)
      WHERE NOT EXISTS {
          MATCH (s)-[passed:PASSED]->(pre)
          WHERE passed.grade >= req.minGrade
      }
  }
RETURN c.code AS course,
       c.title AS title,
       c.studyYear AS studyYear,
       [(c)-[:REQUIRES]->(pre:Course) | pre.code] AS prerequisites
ORDER BY studyYear, course
LIMIT 20;


// ---------------------------------------------------------------------------
// Q7 · Grade-threshold audit  [edge properties vs. student grades]
// Question: "Who passed a prerequisite but not with the grade INFO3001
//            demands?" (minGrade is a relationship property; the check is
//            impossible to express without walking the edge.)
// ---------------------------------------------------------------------------
MATCH (target:Course {code: 'INFO3001'})-[:REQUIRES*0..]->(dependent:Course)
MATCH (dependent)-[req:REQUIRES]->(pre:Course)
MATCH (s:Student)-[passed:PASSED]->(pre)
WHERE passed.grade < req.minGrade
RETURN DISTINCT s.studentNo AS studentNo,
       s.name AS name,
       dependent.code AS forCourse,
       pre.code AS prerequisite,
       passed.grade AS achieved,
       req.minGrade AS required
ORDER BY studentNo, forCourse
LIMIT 15;
