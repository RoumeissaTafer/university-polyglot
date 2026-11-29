# Component B — Neo4j prerequisite graph

> **Status: complete and verified.** Component A is the PostgreSQL system of
> record; Component B is the graph read model for the one slice where
> traversal genuinely beats relational joins: **the curriculum prerequisite
> DAG plus student history**.

---

## 1. What the brief requires, and where it is met

| Brief requirement (Component B) | Where it lives | Proof |
|---|---|---|
| A fitting engine chosen (document / graph / wide-column) | **Neo4j 5** — graph | the workload is variable-depth reachability (§2) |
| Modelled natively, not a copy of the SQL tables | Course/Department/Program/Student nodes, `REQUIRES`/`PASSED`/`FAILED`/`ENROLLED_IN` relationships (§3) | `load_graph.cypher`; no `enrolment`, `offering`, `instructor` or audit tables |
| Representative data derived from the same domain | **2,179 nodes / 62,447 relationships** exported from Component A | `data/`, `export_graph_data.sh` |
| ≥ 5 meaningful queries, incl. a traversal | **7 queries + a DAG sanity check** | `queries.cypher` (§6) |
| Half-page written justification | access pattern, engine fit, what PostgreSQL loses | `justification.md` |
| Runs on the standard lab, no new engine versions | `neo4j:5`, same image/credentials as the course lab | `docker-compose.yml` profile `graph` |

The graph is a **derived read model**, not a second system of record:
Component A keeps every constraint, transaction and security guarantee;
Component B serves the curriculum questions. That division is defended in
§7–§8 and in `justification.md`.

---

## 2. The slice: why the prerequisite graph is the right sub-domain

The university domain has two very different workloads:

- **record keeping** — who is enrolled, in which section, with what grade,
  under which capacity/audit/security rules. This is Component A's job, and
  PostgreSQL is the right engine for it.
- **curriculum reachability** — what must be passed before a target course,
  in what order, what breaks if a foundation course is failed, what a given
  student can take next. These are graph questions: the answer is a set of
  **paths whose length is not known in advance**.

The `univ.prerequisite` table in Component A already *is* a directed graph;
it is stored relationally only because the rest of the domain is relational.
In SQL every traversal is reconstructed with `WITH RECURSIVE`; in Cypher the
question is written in the same shape as the domain:

```cypher
MATCH p = (target:Course {code: 'INFO3001'})-[:REQUIRES*1..]->(pre:Course)
RETURN pre.code, max(length(p)) AS depth
```

That is the access pattern Component B exists for. The graph also carries
student history, so a **personalised study plan** is one pattern, not a
recursive CTE joined to two anti-joins.

---

## 3. The native graph model

Rendered model diagram (for the report and slides):
[`docs/er/component-b-graph-model.png`](../docs/er/component-b-graph-model.png)
(vector: `.svg`; editable source: `docs/er/component-b-graph-model.mmd`).

### 3.1 Nodes and relationships

| Element | Properties | Why it is a node / relationship |
|---|---|---|
| `(:Department)` | `code`, `name`, `building` | reference entity; owns programs and courses |
| `(:Program)` | `code`, `title`, `level` | reference entity; a student studies in one |
| `(:Course)` | `code`, `title`, `credits`, `studyYear`, `tags` | the curriculum node; traversals start/end here |
| `(:Student)` | `studentNo`, `name`, `status`, `cohortYear` | the person whose history is matched against the DAG |
| `(:Course)-[:BELONGS_TO]->(:Department)` | — | ownership, modelled as a relationship not a `dept` string |
| `(:Program)-[:OWNED_BY]->(:Department)` | — | same |
| `(:Student)-[:STUDIES_IN]->(:Program)` | — | same |
| `(:Course)-[:REQUIRES {minGrade}]->(:Course)` | `minGrade` | the DAG edge; the threshold belongs to the edge, not either course |
| `(:Student)-[:PASSED {grade, year, term}]->(:Course)` | `grade`, `year`, `term` | a completed attempt is an event between two entities |
| `(:Student)-[:FAILED {grade, year, term}]->(:Course)` | `grade`, `year`, `term` | a failed attempt; kept separate from `PASSED` |
| `(:Student)-[:ENROLLED_IN {year, term}]->(:Course)` | `year`, `term` | the current (FALL 2026) registration |

```mermaid
graph LR
    D[Department]
    P[Program]
    C[Course]
    S[Student]

    P -->|OWNED_BY| D
    C -->|BELONGS_TO| D
    C -->|REQUIRES minGrade| C
    S -->|STUDIES_IN| P
    S -->|PASSED grade year term| C
    S -->|FAILED grade year term| C
    S -->|ENROLLED_IN year term| C
```

### 3.2 Why this is native, not a copy-paste of the SQL tables

This is the point examiners probe, so it is worth stating explicitly:

1. **An enrolment is not a node.** In Component A, an enrolment is a row in
   `univ.enrolment` because sections, capacity, seat counters, audit and RLS
   are administered per enrolment. In B, the only fact the queries need is
   "this student passed/failed/is taking this course", so it is modelled as
   a **relationship** with the attempt's properties. No `Enrolment` node, no
   `Offering` node, no surrogate key.
2. **Status is a relationship type, not a string to filter.** `PASSED` and
   `FAILED` are separate types, so the anti-join is literally
   `NOT (s)-[:PASSED]->(course)` — index-free adjacency, no `WHERE
   status = 'COMPLETED'` scan. A generic `TOOK {status}` edge would be a
   relational row wearing a graph costume.
3. **`minGrade` lives on the `REQUIRES` edge.** It is a property of the
   dependency, not of either endpoint; Q7 reads it directly.
4. **Course ownership is a relationship**, not a duplicated `dept` string
   on every course; `Student` merges the SQL `person` + `student` rows into
   one node because B does not need the inheritance split.
5. **Deliberately absent:** offerings, instructors, rooms, capacities,
   grade-audit rows. Adding them would duplicate Component A without serving
   any Component B query. The slice is chosen for traversal, not for
   completeness.

`data/students.csv` contains 2,047 students (all 47 hand-written/demo
students + 2,000 generated ones) with their **complete** enrolment history,
so anti-join queries are not fooled by a partial transcript. Course and
prerequisite data are the complete Component A catalogue (120 courses, 112
edges).

---

## 4. Data provenance and volume

The CSVs in `component-b/data/` are a snapshot exported from the live
Component A database after a clean rebuild. The exact extraction queries are
in `export_graph_data.sh`; run it when Component A's catalogue or seed
changes:

```bash
docker compose up -d postgres                 # Component A must be seeded
bash component-b/export_graph_data.sh          # writes data/*.csv
```

> Component A's volume seed uses `random()`, so a fresh `down -v` rebuild
> produces different generated enrolments. The committed snapshot is a
> validated representative slice and keeps the demo deterministic; run the
> export above first if you need B to match the current A rebuild exactly.
> Hand-written students (Amine, Yasmine, …) are deterministic either way.

Current snapshot:

| Dataset | Rows | Meaning |
|---|---:|---|
| departments | 6 | reference |
| programs | 6 | reference |
| courses | 120 | 15 hand + 105 generated |
| students | 2,047 | 47 hand/demo + 2,000 generated |
| `REQUIRES` | 112 | the complete prerequisite DAG |
| `PASSED` | 38,067 | completed attempts, best grade per student/course |
| `FAILED` | 11,306 | failed attempts, best failed grade |
| `ENROLLED_IN` | 12,962 | current FALL 2026 registrations |
| **total nodes** | **2,179** | 6 + 6 + 120 + 2,047 |
| **total relationships** | **62,447** | 112 + 38,067 + 11,306 + 12,962 |

The brief says Component B does not need Component A's 165k enrolments — a
few thousand nodes with real relationships is enough. 2,179 nodes and 62k
real edges is comfortably above that bar, while keeping load and demo fast.

`PASSED`/`FAILED` collapse repeated attempts to one edge per student/course
(the best attempt), so path and anti-join queries do not double-count
retakes. The original attempt history remains in Component A.

---

## 5. Run it

Component B is behind the `graph` profile so a plain `docker compose up -d`
still starts only PostgreSQL (the marker's Component A flow).

```bash
# 1. start PostgreSQL (if not already up) and Neo4j
docker compose up -d postgres
docker compose --profile graph up -d

# 1b. wait until Neo4j accepts connections (first boot: ~30-60 seconds)
until docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
      "RETURN 1" >/dev/null 2>&1; do sleep 5; done; echo "Neo4j ready"

# 2. load the graph (idempotent: wipes and reloads this dedicated instance)
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/load_graph.cypher

# 3. run the seven queries + DAG check
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/queries.cypher
```

Expected load report:

```
departments, programs, courses, students, requiresEdges, passedEdges, failedEdges, enrolledEdges
6, 6, 120, 2047, 112, 38067, 11306, 12962
```

Browser: <http://localhost:7474> — login `neo4j / studentpw`. Paste any block
from `queries.cypher` into the editor.

> If another Neo4j (e.g. the course-lab `advdb-neo4j`) is already bound to
> port 7474/7687, stop it first (`docker stop advdb-neo4j`), exactly as the
> root README says for PostgreSQL.

`LOAD CSV` reads from the container's import directory, which the compose
file points at the read-only `/component-b/data` mount. No files need to be
copied into the container.

To wipe **both** databases and repeat the verification from zero:

```bash
docker compose --profile graph down -v   # plain `down -v` leaves Neo4j up
docker compose up -d postgres            # wait for "Demo finished"
docker compose --profile graph up -d
# then run load_graph.cypher and queries.cypher as above
```

---

## 6. The seven queries and what they return

`queries.cypher` is the runnable deliverable; this table is the demo script.

| # | Question | Graph technique | Result on the snapshot |
|---|---|---|---|
| **Q0** | Does any course require itself? | cycle pattern `(c)-[:REQUIRES*1..]->(c)` | **0 cycles** — the DAG holds |
| **Q1** | What must be passed before INFO3001, in order? | variable-length traversal `*1..`, depth = longest path | 6 courses: INFO1001 (depth 4), INFO1002 (3), INFO1003 + MATH1002 (2), INFO2001 + INFO2002 (1) |
| **Q2** | What becomes unreachable if MATH1001 is failed? | reverse traversal, `min(length(p))` + path count | MATH1003 (1 hop), INFO3002 (2 hops) |
| **Q3** | What is Amine's remaining plan for INFO3001? | target closure `*0..` anti-joined to his `PASSED`/`ENROLLED_IN` | INFO2001, INFO2002 (both at min. grade 12), then INFO3001 |
| **Q4** | How deep is each department's prerequisite ladder? | aggregation `max(length(p))` per department | INFO/MATH/PHYS 17; BIOL/ECON/ELEC 16; deepest chain 18 nodes |
| **Q5** | Which core courses unlock the most of the catalogue? | transitive in-degree aggregation | INFO1001 unlocks 6, INFO1002 5, INFO1003 4 |
| **Q6** | What can Amine take next? | double `NOT EXISTS` (no unmet prerequisite) | 11 eligible courses, including INFO2001 and INFO2002 but **not** INFO3001 |
| **Q7** | Who passed a prerequisite below INFO3001's required grade? | edge property `minGrade` vs. `PASSED.grade` | students with 10–12 in INFO2001/INFO2002 are blocked by the 12 threshold |

Two details worth saying in the defense:

- **Q1's depth is the longest path**, not the shortest: a course must come
  after *all* its prerequisites, so ordering by `max(length(p))` is the
  correct study order. Ordering by shortest path would put a shared
  foundation too early.
- **Q7 is why the edge carries `minGrade`.** A plain "did the student pass?"
  check would wrongly admit someone who passed INFO2001 with 11 when
  INFO3001 demands 12.

---

## 7. The justification in one paragraph

The workload is variable-depth reachability, not record retrieval: five-hop
prerequisite chains, reverse impact analysis, and student-specific plans.
Neo4j stores the dependency as a first-class edge and walks adjacency
directly; Cypher expresses each question as a path pattern, with path length
and edge properties available as values. PostgreSQL can answer the same
questions with `WITH RECURSIVE`, but every query reconstructs the graph from
an edge table, maintains a depth counter and a cycle guard, and joins the
recursive result back to enrolments; the graph shape is encoded in rows and
decoded by every query. We keep Component A as the transactional source of
truth (FK/CHECK/RLS/audit) and treat B as a derived read model, which buys
traversal clarity at the cost of an explicit refresh boundary. The full
half-page argument is in **`justification.md`**.

---

## 8. Consistency boundary (the honest limitation)

- **A → B is one-way.** No Component B query writes to Component A; the
  graph is rebuilt by export + `LOAD CSV`.
- **The snapshot is eventually consistent.** A prerequisite added in A is
  not visible in B until `export_graph_data.sh` and `load_graph.cypher` run
  again. For curriculum advising that window is acceptable; for registration
  it would not be, which is exactly why registration stays in A.
- **A owns the invariants.** Uniqueness is re-created in Neo4j, but
  `minGrade BETWEEN 0 AND 20`, the no-self-loop CHECK and DAG acyclicity are
  enforced in PostgreSQL (`trg_assert_prereq_dag`); Q0 re-checks acyclicity
  after every load.
- **Reload is destructive by design** (`MATCH (n) DETACH DELETE n`) because
  this is a dedicated, derived graph — the same philosophy as
  `docker compose down -v` for the lab.

---

## 9. Files

| File | What it does |
|---|---|
| `README.md` | this design document |
| `justification.md` | the required half-page written justification |
| `load_graph.cypher` | constraints + `LOAD CSV` for all nodes and edges; prints the load report |
| `queries.cypher` | Q0–Q7, commented with the question each answers |
| `data/*.csv` | the snapshot exported from Component A (column dictionary in `data/README.md`) |
| `export_graph_data.sh` | regenerates the snapshot from the live PostgreSQL database |
| `export_prereq_graph.sql` | small helper from the handoff: prints the DAG/edge counts from A |

---

## 10. Likely defense questions

**"Why Neo4j rather than MongoDB or Cassandra?"**
The workload is relationship traversal. A document store would keep the
adjacency list inside documents and force application-side joins for each
hop; Cassandra is built for high-write wide rows, not multi-hop paths. The
brief's own hint for university records is "prerequisite graph → Neo4j".

**"The prerequisite table is already a graph — why move it?"**
It is a graph *stored relationally*. The engine choice is about the access
path: recursive CTEs reconstruct the graph per query; Neo4j stores it as
edges and traverses it directly. We still keep the table in A for integrity.

**"Isn't B just a copy of A's tables?"**
No: an enrolment is a relationship, not a row/node; `PASSED`/`FAILED` are
types, not status strings; `minGrade` is an edge property; the person/student
inheritance is collapsed; offerings, instructors, rooms, capacities and the
audit ledger are deliberately absent because no B query needs them.

**"What do you lose by leaving it in PostgreSQL?"**
One transactional source of truth, FK/CHECK enforcement, RLS/GRANTs and
set-based reporting. That is why B is a read model, not the record system.

**"How do you keep the graph correct?"**
A owns the constraints and the DAG trigger; the export is one-way; Q0 checks
acyclicity after load; reloading is deterministic from the committed CSVs.

**"Why only 2,047 students?"**
The brief explicitly says Component B does not need the full 165k event
volume — a few thousand nodes with real relationships is enough. The slice
keeps every course and prerequisite and a complete transcript history for
2,047 students, so the traversal and anti-join results are real, not toy.
