# Polyglot Persistence Capstone — Components A, B & C

**Advanced Databases (UEF11) · Université Constantine 2 · 2026/2027**

PowerPoint: **`Component_A_B_C_Defense.pptx`** — 15 slides, 16:9, with speaker
notes embedded. This file is the editable text version and rehearsal script.

> Scope: all three components. Every number shown here was verified on the
> standard lab; Component C's before/after text is backed by the raw psql
> output in `component-c/measurements/`.

---

## Slide 1 — Polyglot Persistence Capstone

**University Records — Components A, B & C**

PostgreSQL object-relational core + Neo4j prerequisite graph + tuning study.

One domain · two engines · three components · verified on the standard Docker lab.

**Speaker notes.** Open with the one-sentence story: one university domain,
two engines, three components. Component A is the system of record;
Component B is the graph read model for curriculum reachability; Component C
measures and tunes A. Everything in the deck was executed on the standard
course lab.

---

## Slide 2 — One domain. Three components. One system.

| Record keeping — PostgreSQL (A & C) | Curriculum reachability — Neo4j (B) |
|---|---|
| Students, programs, courses | Prerequisite chains and study order |
| Sections, enrolments, grades | Reverse impact of a failed course |
| Transactions, constraints, audit | Personal study plans and eligibility |
| Roles, privileges, RLS | Bottleneck/foundation-course analysis |
| ~163k enrolments, measured and tuned in C | 2,179 nodes / 62,447 relationships |

**A → B only:** CSV snapshot + `LOAD CSV`; B is a derived read model.
**C tunes A:** EXPLAIN ANALYZE, B-tree + GIN, before/after and write cost.

**Speaker notes.** Do not present A, B and C as three projects. They are one
system about students, programs, courses and grades. PostgreSQL owns facts,
invariants and tuning; Neo4j serves variable-length curriculum questions. B
is fed one-way from A; C only measures and indexes A.

---

## Slide 3 — Normalized core; OR features where they fit

- **Relational foundation:** 10 tables in `univ`; PK/FK/CHECK/UNIQUE; 3NF;
  program and department facts stored once; no stored GPA.
- **Composite:** `full_address` shared by persons and departments.
- **Arrays:** `course.tags`, `instructor.office_hours`.
- **Inheritance:** `person → student / instructor`; one shared
  `person_id_seq`; FKs target concrete child tables.
- **Guarded denormalization:** `seats_taken` written only by its trigger and
  backstopped by `CHECK (0 ≤ seats_taken ≤ capacity)`.

**Speaker notes.** Stress judgement rather than feature count. Be ready to
explain that PostgreSQL constraints/FKs do not automatically work across an
inheritance hierarchy. `seats_taken` is the one deliberate denormalization,
and it becomes useful for concurrency control.

---

## Slide 4 — Real volume, deterministic reference stories

- **162,871 enrolments** in the verified build (varies slightly per random
  rebuild), **5,047 students**, **1,212 sections**, **120 courses**,
  **112 prerequisite edges**, **205 instructors**.
- Hand-written rows: 15 courses, 12 scripted students, 35 demo fillers.
- Generated volume: 105 courses, 5,000 students, 1,200 generated sections.
- Past terms: 78% COMPLETED / 22% FAILED; FALL 2026 is ENROLLED-only.
- Hand stories stay deterministic: Amine eligible, Yasmine refused, Lina
  graduated, Nadir already passed, Sami suspended.

**Speaker notes.** The realism rule is many events referencing few entities.
We did not hunt for an external dataset: readable reference rows plus
`generate_series` volume. Exact random counts move slightly between rebuilds.

---

## Slide 5 — PL/pgSQL: the database enforces the rules

- **5 functions:** `fn_gpa`, `fn_prereqs_met`, `fn_transcript`,
  `fn_prereq_acyclic`, `fn_current_student_id`.
- **3 triggers:** `trg_adjust_seats`, `trg_grade_audit`,
  `trg_assert_prereq_dag`.
- **3 procedures:** `proc_enrol`, `proc_submit_grade`, `proc_withdraw`.
- Procedures are `SECURITY DEFINER` with a pinned `search_path` and are the
  only write doors.

**Speaker notes.** Functions compute or validate; triggers protect invariants
for every writer; procedures enforce business operations. Application roles
execute procedures but hold no direct DML on personal tables. Grading is
restricted to the section's own instructor and audited.

---

## Slide 6 — Decision #1: enrolment without write skew

**Anomaly:** T1 and T2 both read 39/40 seats, both decide there is room, both
insert → 41 students in a 40-seat section.

**Fix, two layers:**

1. `SELECT … FOR UPDATE` on the section row before deciding; the loser
   re-reads committed state and receives a clean `SECTION_FULL`.
2. Trigger + `CHECK (seats_taken ≤ capacity)` backstop, even for a writer
   that bypasses `proc_enrol`.

**Verified:** 2 synchronized sessions, 1 seat → 1 enrolment,
`seats_taken = 1`, exactly 1 `SECTION_FULL`, no leftover fixture rows.

**Speaker notes.** Name the anomaly precisely: write skew, a lost-update
classmate on derived occupancy. The section row is the single contended
resource, so the row lock is surgical. SERIALIZABLE plus retries would work,
but makes every caller a retry loop.

---

## Slide 7 — Decision #2: security is an engine property

- **`univ_admin`:** NOLOGIN, BYPASSRLS; migrations/audits.
- **`app_write`:** SELECT + EXECUTE procedures; no direct DML on personal
  tables.
- **`app_read`:** RLS-filtered reads; `SET app.student_id = '6'` gives only
  that student's rows; no context means zero rows.
- RLS on `student` and `enrolment`; PUBLIC revoked.
- `v_my_enrolments WITH (security_invoker = true)` prevents a view from
  bypassing RLS with owner privileges.

**Speaker notes.** The trust direction is admin → backend → portal. The
security guarantees come from the engine. The `security_invoker` detail is
important: a normal owner-privileged view could otherwise leak every
student's grades.

---

## Slide 8 — Component A: proof, not promises

```bash
docker compose down -v
docker compose up -d
docker compose logs -f postgres
# ... Demo finished
```

- Clean rebuild: schema → logic → security → seed → self-checking demo.
- Verified build: 162,871 enrolments and **0 seat invariant violations**.
- Expected refusals: `PREREQ_NOT_MET`, `STUDENT_NOT_ACTIVE`,
  `COURSE_ALREADY_PASSED`, `ALREADY_ENROLLED`, `SECTION_FULL`,
  `NOT_SECTION_INSTRUCTOR`, permission denied.
- Bash and PowerShell concurrency tests: **PASS**.

**Speaker notes.** The demo re-raises when a must-fail operation is accepted,
so a broken rule aborts the rebuild. Both concurrency tests pass and clean up
after themselves.

---

## Slide 9 — Component B: the slice where reachability is the workload

Questions:

- What must be passed before INFO3001, and in what order?
- What becomes unreachable if MATH1001 is failed?
- What can Amine take next, given his transcript?
- Which foundation courses unlock the most of the catalogue?

```cypher
MATCH p = (target:Course {code:'INFO3001'})
          -[:REQUIRES*1..]->(pre:Course)
RETURN pre.code, max(length(p)) AS depth
ORDER BY depth DESC;
```

PostgreSQL needs a recursive CTE, depth/cycle bookkeeping and joins back to
enrolments. Neo4j stores the path shape directly.

**Speaker notes.** Be precise: PostgreSQL *can* answer these questions. The
argument is not incapability; it is that the graph is encoded in rows and
reconstructed by every query. In Neo4j, relationships and path length are
first-class.

---

## Slide 10 — Native graph model, not SQL tables in disguise

- `(:Course)-[:REQUIRES {minGrade}]->(:Course)`
- `(:Student)-[:PASSED|FAILED {grade, year, term}]->(:Course)`
- `(:Student)-[:ENROLLED_IN {year, term}]->(:Course)`
- `(:Course)-[:BELONGS_TO]->(:Department)`
- `(:Student)-[:STUDIES_IN]->(:Program)`

**Native choices:** an enrolment is a relationship, not a node;
`PASSED`/`FAILED` are types, not status strings; `minGrade` lives on the
edge; `person + student` collapse into one `Student` node; offerings,
instructors and audit are deliberately absent.

**Scale:** 2,179 nodes · 62,447 relationships · 120 courses · 112
prerequisites · 2,047 students.

**Speaker notes.** This is the answer to the copy-paste question. The graph
keeps only what traversal needs. A generic `TOOK {status}` relationship would
be a relational row wearing a graph costume.

---

## Slide 11 — Traversal queries: structure becomes an answer

- **Q1 — INFO3001 prerequisites:** INFO1001 depth 4; INFO1002 depth 3;
  INFO1003 + MATH1002 depth 2; INFO2001 + INFO2002 depth 1.
- **Q2 — MATH1001 failed:** MATH1003 unreachable in 1 hop; INFO3002 in 2.
- **Q4 — longest chain per department:** INFO/MATH/PHYS 17;
  BIOL/ECON/ELEC 16; deepest example 18 nodes.
- **Q5 — bottlenecks:** INFO1001 unlocks 6; INFO1002 unlocks 5;
  INFO1003 unlocks 4.

**Speaker notes.** Q1's depth is `max(length(p))`, not `min`: a course must
come after *all* its prerequisites. Q2 reverses the same edge. Q4 and Q5 are
aggregations over paths.

---

## Slide 12 — Graph + history: answers that are personal

- **Q3 — Amine's study plan:** INFO2001, INFO2002, then INFO3001.
- **Q6 — eligible now:** 11 courses, including INFO2001 and INFO2002, but not
  INFO3001; every prerequisite must be passed at `REQUIRES.minGrade`.
- **Q7 — threshold audit:** students with 10–12 in INFO2001/INFO2002 are
  blocked because INFO3001 requires 12 on both.

**Speaker notes.** Q3 removes passed/current courses from the target closure.
Q6 is a double `NOT EXISTS`: no direct prerequisite may be unsatisfied. Q7
proves why the threshold belongs on the edge.

---

## Slide 13 — A ↔ B compatibility: checked, not assumed

| Cross-engine check | Result | Evidence |
|---|---|---|
| Prerequisite edges | PASS | 112 = 112, including `minGrade` |
| Course catalogue | PASS | 120 = 120, title/credits/year/dept/tags |
| Reference student histories | PASS | 67 = 67 relationships |
| INFO3001 closure + depths | PASS | Same six courses and depths |
| Amine study plan | PASS | INFO2001, INFO2002, INFO3001 |
| Amine eligibility | PASS | INFO2001 yes; INFO3001 no |

Pipeline: PostgreSQL → `export_graph_data.sh` → CSV snapshot →
`load_graph.cypher` → Neo4j.

**Speaker notes.** These comparisons were run against both live engines and
compare answers, not just counts. Generated enrolments are random on each
rebuild; re-export if B must match the latest generated data exactly.

---

## Slide 14 — Decision #3: indexes that pay for themselves

| Workload (same SQL before/after) | Before | After | Result |
|---|---|---|---|
| Q1 · section roster (offering + status) | 20.34 ms · Seq Scan | 0.26 ms · Index Scan | **77.6× faster** |
| Q2 · failing grades, SPRING 2026 | 48.16 ms · Seq Scan | 25.09 ms · Bitmap Heap | **1.92× faster** |
| Q3 · catalogue tag search | 0.17 ms · Seq Scan | 0.07 ms · Seq Scan* | no change at 120 rows |

- **Three indexes, 1,840 kB:** btree `(offering_id,status)` · partial btree
  `(grade) WHERE grade < 10` · GIN `(tags)`.
- **Trade-off:** +22.36 ms per 5,000 inserts = **+4.47 µs/enrolment (+43%)**;
  1.8 MB storage. Accepted because Q1 is a hot roster path and Q2 a repeated
  registrar report.
- **Honest GIN note:** the index is correct for array containment, but at
  120 rows PostgreSQL keeps the sequential scan; the forced GIN path
  (0.084 ms) proves the index works.

**Speaker notes.** Component C tunes the same PostgreSQL database. The roster
falls from 20.34 ms to 0.26 ms (77.6×) with a composite B-tree; the failing
grade report falls from 48.16 ms to 25.09 ms with a partial B-tree. The GIN
index is right for tags, but the planner rightly keeps the sequential scan
on a 120-row catalogue — say that honestly. The write cost is measured, not
asserted: +4.47 microseconds per enrolment and 1.8 MB of storage.

---

## Slide 15 — Review: the choices we would defend

**Proven:**

- Transaction-safe enrolment with a named anomaly and live proof.
- Least privilege + RLS enforced by PostgreSQL.
- Native graph model and seven Cypher queries plus DAG check.
- Cross-engine data and answer compatibility.
- C: 77.6× roster, 1.92× failing-grade report, measured write trade-off.

**Honest limits / next:**

- B is a snapshot; re-export after reseeding for exact generated data.
- A keeps the security perimeter; B is not the student portal store.
- Written report is complete; final end-to-end defense rehearsal remains.
- Citus bonus measured: pruning win; tuned single-node still wins.

**Closing line:** One domain · right engine per workload · invariants where
the data lives · evidence for every claim.

**Speaker notes.** Close on judgement, not tool count. The strongest decisions
are the concurrency-safe operation, the engine-enforced security model, the
native graph model backed by cross-engine checks, and the measured C
trade-off. The optional Citus bonus is also measured: per-shard pruning beat
an un-indexed single-node scan (5.15×), but cross-shard work was only parity
and the tuned single node remained faster. Be honest about limitations: B is
eventually consistent, and Citus uses PG17 in an isolated profile. The report
is complete; the remaining work is the live rehearsal.
