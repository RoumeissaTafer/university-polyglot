# Component B — CSV snapshot

These files are the data bridge from **Component A (PostgreSQL)** to
**Component B (Neo4j)**. They were exported from the live `univ` schema after
a clean rebuild; `../export_graph_data.sh` regenerates them with the exact
queries.

| File | Header | Source in Component A |
|---|---|---|
| `departments.csv` | `code,name,building` | `univ.department` |
| `programs.csv` | `code,title,level,deptCode` | `univ.program` |
| `courses.csv` | `code,title,credits,studyYear,deptCode,tags` | `univ.course` (tags joined with a pipe character) |
| `students.csv` | `studentNo,name,status,cohortYear,programCode` | `univ.student` + `univ.person` |
| `prerequisites.csv` | `courseCode,requiresCode,minGrade` | `univ.prerequisite` |
| `passed.csv` | `studentNo,courseCode,grade,year,term` | `univ.enrolment` ∩ `course_offering`, `status = 'COMPLETED'`, best attempt per student/course |
| `failed.csv` | `studentNo,courseCode,grade,year,term` | same, `status = 'FAILED'`, best failed attempt |
| `enrolled.csv` | `studentNo,courseCode,year,term` | same, `status = 'ENROLLED'` (current FALL 2026) |

Snapshot contents: 6 departments · 6 programs · 120 courses · 2,047 students
(47 hand/demo + 2,000 generated) · 112 prerequisites · 38,067 `PASSED` ·
11,306 `FAILED` · 12,962 `ENROLLED_IN` = **2,179 nodes / 62,447 edges**.

The export is intentionally one-way: Component A stays the source of truth,
and a new prerequisite or enrolment appears here only after the snapshot is
regenerated and `load_graph.cypher` is re-run.
