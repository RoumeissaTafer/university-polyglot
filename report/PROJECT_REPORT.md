# Abstract

This report presents a polyglot-persistence system for the *university records* domain. One PostgreSQL 18 object-relational database is the system of record for departments, programs, people, courses, sections, enrolments and grades. A Neo4j 5 graph is derived from the same data and answers the curriculum-reachability questions for which a graph engine is the better fit. A performance study on the PostgreSQL side measures three representative queries, adds two B-trees and one GIN index, and reports the before/after plans and the write-cost trade-off. The system runs on the standard course Docker lab; a clean `docker compose down -v && up -d` rebuilds the schema, the PL/pgSQL logic, the security model, 162,871 enrolments and a self-checking demo. The concurrency proof, the Neo4j queries and the tuning measurements were executed and their raw output is committed with the project.

# 1. Domain and scope

The chosen domain is **university records**: the administrative and academic data that a university needs in order to register students, offer courses, enforce prerequisites, record grades and produce transcripts. The PDF suggests this domain explicitly and points to Neo4j for the prerequisite graph (PDF p. 1). It is a good fit for the capstone because it contains genuinely different workloads inside one coherent model:

- **record keeping** — students, programs, sections, enrolments, grades, audit, capacity and security;
- **curriculum reachability** — prerequisite chains, reverse impact of a failed course, personalised study plans;
- **performance tuning** — a large event table (enrolments) with selective lookups and reporting queries.

The scope is deliberately small enough to finish and rich enough to be non-trivial. Ten tables cover the whole domain: `department`, `program`, `person`, `student`, `instructor`, `course`, `prerequisite`, `course_offering`, `enrolment` and `grade_audit`. The system does not model payroll, rooms as a separate entity, or degree audit rules; those would add breadth without adding a new database lesson. The professor rewards judgement over size (PDF p. 5), and every table in the model is used by at least one query, constraint or business rule.

The domain also determines the split of work. Component A is the backbone and owns every fact and every invariant. Component B takes one slice of the same domain — the prerequisite graph plus student history — and moves the *read* workload to a graph engine. Component C tunes the same PostgreSQL database. The three components are therefore one system, not three unrelated exercises, exactly as the PDF requires (PDF p. 2).

# 2. System architecture

The architecture follows the order the PDF prescribes: domain → A → B and C in parallel (PDF p. 2).

```
                    ┌──────────────────────────────────────────┐
                    │  Component A — PostgreSQL 18 (source)     │
                    │  schema univ · 10 tables · PL/pgSQL       │
                    │  constraints · triggers · RLS · audit     │
                    │  ~162,871 enrolments                     │
                    └───────────────┬──────────────────────────┘
                                    │ one-way CSV export + LOAD CSV
                                    ▼
                    ┌──────────────────────────────────────────┐
                    │  Component B — Neo4j 5 (derived read)     │
                    │  prerequisite DAG + student history       │
                    │  2,179 nodes · 62,447 relationships       │
                    └──────────────────────────────────────────┘

                    Component C measures and tunes A's own
                    tables; it adds indexes, not a new engine.
```

Component A is the only system of record. It owns the constraints, the transactions, the audit ledger and the security perimeter. Component B is a **derived read model**: it is rebuilt from a CSV snapshot and never writes back. That boundary is a design decision, not an implementation shortcut. Curriculum advising can tolerate a short refresh window; registration cannot, which is why registration, capacity and grades stay in A.

Component C does not change the schema or the application. It captures the cost of the missing indexes on the real seeded volume, adds the right indexes outside the rebuild path, and re-measures the same workload. Keeping the tuning outside `docker-entrypoint-initdb.d` is deliberate: a marker's clean rebuild must still produce the un-tuned "before" state.

# 3. Data model

![ER diagram of schema univ](er-diagram.png)

*Figure 1 — Entity-relationship view of the ten tables. The composite type, the two array columns and the `person → student / instructor` inheritance are marked. `grade_audit` intentionally has no foreign key.*

## 3.1 Tables and roles

| Layer | Tables | Role |
|---|---|---|
| Reference | `department`, `program`, `course`, `prerequisite` | slowly changing catalogue data |
| Entities | `person` (parent), `student`, `instructor` | the university population |
| Events | `course_offering`, `enrolment` | the hot tables; many events per entity |
| Evidence | `grade_audit` | immutable ledger of grade/status changes |

The event/entity ratio follows the PDF's realism rule (PDF p. 3): about 5,000 students and 205 instructors generate 1,212 sections and 162,871 enrolments. The main event table is therefore large enough for the tuning study, while the reference tables stay readable.

## 3.2 Constraints and 3NF

Every table has a primary key and every relationship is enforced by a foreign key: 10 primary keys, 10 foreign keys, 8 unique constraints and 40 check constraints on the clean build. The constraints are domain rules, not decoration:

- `course.credits BETWEEN 1 AND 12` (ECTS), `program.ects_total BETWEEN 120 AND 360`;
- `student.student_no ~ '^[0-9]{6,10}$'`, `course.course_code ~ '^[A-Z]{3,4}[0-9]{3,4}$'`, `instructor.staff_no ~ '^STF[0-9]{3,6}$'`;
- `UNIQUE (student_id, offering_id)` prevents a double enrolment;
- `UNIQUE (course_code, term, acad_year, section_no)` identifies a section;
- `CHECK (seats_taken BETWEEN 0 AND capacity)` makes overbooking physically impossible;
- grade semantics are encoded as check constraints: only final states carry a grade, `COMPLETED` means grade ≥ 10, `FAILED` means grade < 10, and `completed_on` cannot precede `registered_on`.

The schema is in third normal form. A student row stores `program_code`, never the program title or ECTS; a course row stores `dept_code`, never the department name; an enrolment row stores the two keys, status, grade and the two dates, and **no derived value** such as GPA or credits earned. Those are computed by `fn_gpa` or cached in the materialized view where the aggregation is expensive.

There is one deliberate, documented denormalization: `course_offering.seats_taken`. It is a cached count of ENROLLED rows, so a strict reading of 3NF would reject it. We keep it because it is written only by the `trg_adjust_seats` trigger, guarded by `CHECK (seats_taken BETWEEN 0 AND capacity)`, and it turns capacity from an aggregate into a single row that can be locked. It is the physical foundation of the concurrency argument in §4.2. This is the standard controlled-denormalization trade, not an accident.

## 3.3 Object-relational features (Chapter 3)

The PDF requires at least one composite type, one array/collection column and either an inheritance hierarchy or a written reason it does not fit (PDF p. 2). All three features are used where they solve a real modelling problem.

**Composite type `full_address`.** A street address is one structured attribute used by two entities: persons have a home address and departments have an office address. Inlining five repeated columns into both tables would duplicate the structure; a separate `ADDRESS` table would create an entity nobody queries independently. The composite type gives one column, dot-accessed as `(home_addr).city`, and is reusable. PostgreSQL cannot attach NOT NULL constraints to composite attributes, so the table-level check enforces that a present address has at least a street line, a city and a country.

**Array columns `course.tags` and `instructor.office_hours`.** Both are genuinely multi-valued attributes. Tags are catalogue labels used for containment searches (`tags @> ARRAY['databases']`), never joined as a relation; office hours are display-only weekly slots. Normalizing them into join tables would add a join to every catalogue page without enabling any query the application needs. The array is also the required GIN target in Component C.

**Inheritance `person → student / instructor`.** Students and instructors are people: they share `person_id`, `full_name`, `email`, `home_addr` and `created_on`, and add different attributes. PostgreSQL `INHERITS` expresses exactly that and makes `SELECT * FROM univ.person` a polymorphic read over the whole population. The caveats are handled explicitly: primary keys and unique constraints are re-declared on each child; foreign keys target the concrete child (`enrolment.student_id → student`), not the parent, because PostgreSQL foreign keys do not see rows stored in children; one shared sequence prevents ID collisions; and email uniqueness is per child rather than across the hierarchy, a limitation documented in the design notes. A shared PERSON table plus two foreign keys was the alternative, but it forces a join on every polymorphic read and leaves orphan persons when a child is deleted. For this domain, inheritance is the better teaching answer.

# 4. Component A — logic, concurrency and security

## 4.1 PL/pgSQL objects

The PDF requires at least two functions, one trigger and one procedure doing real work (PDF p. 2). Component A has five functions, three triggers and three business procedures (plus one refresh procedure).

| Object | Kind | Work it does |
|---|---|---|
| `fn_current_student_id()` | function | reads the per-request `app.student_id` context; NULL means deny |
| `fn_gpa(student)` | function | credit-weighted GPA, computed and never stored |
| `fn_prereqs_met(student, course)` | function | true iff every prerequisite was passed at its minimum grade |
| `fn_transcript(student)` | function | set-returning, ordered transcript for the portal |
| `fn_prereq_acyclic()` | function | recursive-CTE check that the prerequisite graph is a DAG |
| `trg_adjust_seats` | trigger | maintains `seats_taken` on every INSERT/UPDATE/DELETE |
| `trg_grade_audit` | trigger | writes before/after grade and actor to `grade_audit` |
| `trg_assert_prereq_dag` | trigger | refuses any write that closes a prerequisite cycle |
| `proc_enrol(student, offering)` | procedure | transaction-safe enrolment; the critical operation |
| `proc_submit_grade(instructor, enrolment, grade)` | procedure | only the section's instructor may finalise a grade |
| `proc_withdraw(student, enrolment)` | procedure | owner-only drop; triggers free the seat and write audit |

The procedures are `SECURITY DEFINER` with a pinned `search_path = univ, pg_temp`. Application roles receive `EXECUTE` but no direct DML on the personal tables, so every enrolment, grade and withdrawal passes through code that enforces the business rules. The functions are `SECURITY INVOKER`, so row-level security follows the caller: a student calling `fn_gpa` can only aggregate their own visible rows.

## 4.2 The critical operation: enrolment without write skew

Enrolling a student into a capacity-bounded section is the PDF's "booking / stock decrement" class of critical operation (PDF p. 2). The anomaly is **write skew** on the derived occupancy. Under the default READ COMMITTED isolation level, two sessions can both read the same free seat, both decide there is room, and both insert:

```
T1: read seats_taken = 39 / capacity 40  -> room, proceed
T2: read seats_taken = 39                -> room, proceed   (T1 not committed)
T1: insert enrolment, commit
T2: insert enrolment, commit             -> 41 students in a 40-seat room
```

No single statement is wrong; the sequence is. PostgreSQL will not detect it because there is no constraint on "the count of rows" unless the count is materialised as a row. That is the deep reason `seats_taken` exists.

The fix has two layers.

1. **Explicit row lock.** `proc_enrol` executes `SELECT … FROM course_offering WHERE offering_id = … FOR UPDATE` *before* it reads the counter or decides anything. Concurrent enrollers of the same section serialise on that one row. When the winner commits, the loser re-reads the committed counter and receives a clean `SECTION_FULL` exception. The same lock also closes the duplicate-enrolment race for the same section.
2. **Trigger + CHECK backstop.** A writer that bypasses the procedure still fires `trg_adjust_seats`; its update of the section row blocks on the same row lock, re-reads the committed value, and the `CHECK (seats_taken <= capacity)` aborts the statement. Overbooking is impossible from any write path, including a DBA in psql.

The alternative we did not choose is `SERIALIZABLE` isolation plus retry on SQLSTATE 40001. It works, but every caller becomes a retry loop and serialization failures can leak into unrelated workloads. One explicit lock on the single contended resource is the surgical fix.

The proof is `tests/concurrency_test.sh` and its Windows twin. The test creates a one-seat section and two fresh students, synchronises two psql sessions to wake at the same wall-clock tick, and asserts that exactly one enrolment lands, `seats_taken = 1`, and exactly one session receives `SECTION_FULL`. Both the Git Bash run and the PowerShell run were executed for this report and printed PASS; the fixture is deleted afterwards.

## 4.3 Views and the materialized view

Three read models demonstrate three security postures:

- `v_section_summary` is a regular view over catalogue data (titles, rooms, instructors, seats). It runs with the owner's privileges; that is safe because it exposes no personal rows and saves grants on the base tables.
- `v_my_enrolments` is a `security_invoker = true` view. It is the student portal: personal rows filtered by `fn_current_student_id()`. Running with the caller's rights is essential, because a normal owner-privileged view would bypass RLS and could leak every student's grades.
- `mv_course_stats` is a materialized view of per-course aggregates over the 162k enrolments. It is refreshed `CONCURRENTLY` by `proc_refresh_course_stats()`, which requires the unique index created in `05_views.sql` and never blocks readers.

The materialized view is the right tool for an aggregate that is expensive to compute per request and acceptable to serve slightly stale. It is not a replacement for the normalized tables; it is a cache with an explicit refresh procedure.

## 4.4 Security model

The PDF requires at least three roles, GRANT/REVOKE, and row-level security on at least one table (PDF p. 2). The model has three NOLOGIN application roles:

| Role | Privileges | Intended caller |
|---|---|---|
| `univ_admin` | full DDL/DML, `BYPASSRLS` | migrations, operations, audits |
| `app_write` | SELECT + EXECUTE on procedures; no direct DML on personal tables | trusted backend |
| `app_read` | SELECT on catalogue; RLS-filtered SELECT on `student` and `enrolment`; portal views | student-facing API |

`PUBLIC` is stripped of CREATE on `public`, CONNECT on the database and EXECUTE on functions. That last revoke is what makes the procedures the only write doors. RLS is enabled on `student` and `enrolment`, with four policies: a self-row SELECT policy for `app_read` and a permissive backend policy for `app_write`. The application sets a per-request context with `SET app.student_id = '<id>'`; no context means NULL, the policy is false, and **zero rows** are returned. The verification sheet shows exactly that: 0 rows without context and 6 rows for student 6.

The table owner and superusers bypass RLS. That is deliberate: the owner is the trusted engine room (seed scripts, definer procedures, the owner-privileged catalog view). `FORCE ROW LEVEL SECURITY` would add owner policies without adding safety for the roles that matter. The important guarantee is that the application cannot read rows it cannot see and cannot write rows it has no grant for, and both guarantees come from the engine rather than from application WHERE clauses.

## 4.5 Verification

A clean rebuild runs `01` through `09` in order. `09_demo.sql` is a self-checking guided tour: every "must fail" case is wrapped in an inner exception block that **re-raises if the engine did not refuse it**, so a broken rule aborts the whole rebuild. The clean build produced 162,871 enrolments, 0 seat-invariant violations and the expected refusals: `PREREQ_NOT_MET`, `STUDENT_NOT_ACTIVE`, `COURSE_ALREADY_PASSED`, `ALREADY_ENROLLED`, `SECTION_FULL`, `NOT_SECTION_INSTRUCTOR` and a permission-denied write. The demo runs in a transaction and rolls back, which is why `grade_audit` is empty after the build; the audit trigger itself fired during the demo and is visible in the log. `tests/verify_project.sql` prints the object counts, constraints, roles, policies, RLS behaviour and volume in a compact evidence sheet.

# 5. Component B — the Neo4j prerequisite graph

## 5.1 Why a graph engine

The graph slice is the curriculum: courses and their prerequisite dependencies, plus each student's passed, failed and current courses. The workload is variable-depth reachability, not record retrieval:

- what must be passed before INFO3001, in what order?
- what becomes unreachable if MATH1001 is failed?
- what can this student take next, given their transcript and the minimum-grade thresholds?
- which foundation courses unlock the most of the catalogue?

PostgreSQL can answer all of these with `WITH RECURSIVE`, but every query reconstructs the graph from an edge table, maintains a depth counter and a cycle guard, and joins the recursive result back to enrolments. In Neo4j the dependency is a first-class edge and the query has the same shape as the domain. That is the access-pattern argument the PDF asks for (PDF p. 2), not a claim that SQL is incapable.

## 5.2 Native model

The graph is not a copy of the SQL tables. It contains four node labels and six relationship types:

- `(:Department)`, `(:Program)`, `(:Course)`, `(:Student)`;
- `(:Program)-[:OWNED_BY]->(:Department)`, `(:Course)-[:BELONGS_TO]->(:Department)`;
- `(:Course)-[:REQUIRES {minGrade}]->(:Course)` — the DAG;
- `(:Student)-[:STUDIES_IN]->(:Program)`;
- `(:Student)-[:PASSED {grade, year, term}]->(:Course)` and `FAILED` as a separate type;
- `(:Student)-[:ENROLLED_IN {year, term}]->(:Course)`.

An enrolment is a relationship, not a node. `PASSED` and `FAILED` are relationship types, so the anti-join is literally `NOT (s)-[:PASSED]->(course)` rather than a status string filter. `minGrade` lives on the prerequisite edge because it is a property of the dependency, not of either endpoint. Offerings, instructors, rooms, capacities and the audit ledger are deliberately absent: no B query needs them, and adding them would duplicate A without serving traversal.

## 5.3 Data and queries

The snapshot contains 2,179 nodes and 62,447 relationships: 6 departments, 6 programs, 120 courses (the complete catalogue), 2,047 students, 112 prerequisite edges, 38,067 PASSED, 11,306 FAILED and 12,962 ENROLLED_IN edges. It is derived from the same domain, as the PDF requires (PDF p. 3), not invented separately. `PASSED`/`FAILED` collapse repeated attempts to the best attempt per student/course; the original history remains in A.

The Cypher file contains seven meaningful queries plus a DAG integrity check:

| # | Question | Technique | Verified result |
|---|---|---|---|
| Q0 | Does any course transitively require itself? | cycle pattern | 0 cycles |
| Q1 | What must be passed before INFO3001, in order? | variable-length traversal, longest path | INFO1001 depth 4; INFO1002 depth 3; INFO1003 + MATH1002 depth 2; INFO2001 + INFO2002 depth 1 |
| Q2 | What becomes unreachable if MATH1001 is failed? | reverse traversal | MATH1003 (1 hop), INFO3002 (2 hops) |
| Q3 | What is Amine's remaining plan for INFO3001? | target closure anti-joined to history | INFO2001, INFO2002, INFO3001 |
| Q4 | How deep is each department's prerequisite ladder? | path-length aggregation | INFO/MATH/PHYS 17; BIOL/ECON/ELEC 16 |
| Q5 | Which core courses unlock the most of the catalogue? | transitive in-degree | INFO1001 unlocks 6; INFO1002 5; INFO1003 4 |
| Q6 | What can Amine take next? | double `NOT EXISTS` on edge thresholds | 11 eligible courses, including INFO2001/INFO2002 but not INFO3001 |
| Q7 | Who passed a prerequisite below INFO3001's required grade? | edge property vs. `PASSED.grade` | students with 10–12 in INFO2001/INFO2002 are blocked by the 12 threshold |

Q1's depth is the **longest** path, not the shortest: a course must come after all of its prerequisites, so ordering by `max(length(p))` is the safe study order. Q7 is why `minGrade` belongs on the edge: a plain "did the student pass?" check would wrongly admit someone who passed INFO2001 with 11 when INFO3001 demands 12.

## 5.4 Justification and consistency boundary

The half-page justification is in `component-b/justification.md`. In summary: the access pattern is multi-hop curriculum reachability with edge thresholds and student-specific plans; Neo4j stores adjacency and path length as first-class values and answers each question with a path pattern; PostgreSQL would lose traversal clarity because every query must reconstruct and guard the graph, and then join the recursive result back to enrolments. What we lose by moving the slice is equally explicit: B is eventually consistent, has no multi-statement transactions over student history, and does not reproduce A's RLS. Therefore B is a read model for advising, never the registration system of record.

The cross-engine checks compare data and answers, not just counts: 112 prerequisite edges match, the 120-course catalogue matches, the reference student histories match, the INFO3001 closure and depths match, and Amine's plan and eligibility agree in both engines. Re-running `load_graph.cypher` wipes and reloads the dedicated graph, and Q0 re-checks acyclicity after every load.

# 6. Component C — performance and tuning study

## 6.1 Volume and method

The study uses the real seeded database, not a toy fixture: 162,871 enrolments, 1,212 sections, 5,047 students and 120 courses. The event table is at the lower end of the PDF's 100,000–1,000,000 target but is large enough that the un-indexed scans are visible in `EXPLAIN (ANALYZE, BUFFERS)` (PDF pp. 3–5).

The method is the one the PDF prescribes (PDF p. 2):

1. capture the three queries on the fresh, un-tuned database;
2. add the right indexes outside the initdb path;
3. run `ANALYZE`;
4. re-capture the identical queries and report before/after.

Each query is executed twice (warm-up, then measured); the tables report the second execution. Raw psql output is committed in `component-c/measurements/`.

The three representative queries are:

- **Q1 — section roster:** `WHERE offering_id = ? AND status = 'ENROLLED'`. The predicate does not lead with `student_id`, so the existing `UNIQUE (student_id, offering_id)` index cannot serve it.
- **Q2 — failing grades in the most recent completed term:** `WHERE grade < 10` joined to `term = 'SPRING' AND acad_year = 2026`. A registrar report over the 162k event table.
- **Q3 — catalogue tag search:** `WHERE tags @> ARRAY['databases']`. Array containment, the required GIN case.

## 6.2 Before/after results

| # | Before plan | Before (ms) | After plan | After (ms) | Change |
|---|---|---:|---|---:|---:|
| Q1 | `Seq Scan on enrolment`, 1,587 buffers, 162,577 rows removed | **20.337** | `Index Scan using idx_enrolment_offering_status`, 10 buffers | **0.262** | **77.6× faster** |
| Q2 | `Hash Join` + `Seq Scan on enrolment` (28,889 failing rows from 162,871) | **48.161** | `Hash Join` + `Bitmap Heap Scan` via `idx_enrolment_failed_grade` | **25.088** | **1.92× faster** |
| Q3 | `Seq Scan on course` (2 of 120 rows) | **0.166** | `Seq Scan on course` (default); forced GIN 0.084 | **0.071** | no measurable change at 120 rows |

The indexes are:

| Index | Definition | Purpose | Size |
|---|---|---|---:|
| `idx_enrolment_offering_status` | btree `(offering_id, status)` | Q1 roster | 1,176 kB |
| `idx_enrolment_failed_grade` | btree `(grade) WHERE grade < 10` | Q2 registrar report; partial, only failing rows | 648 kB |
| `idx_course_tags_gin` | GIN `(tags)` | Q3 array containment; required GIN | 16 kB |

Total new storage is 1,840 kB (≈1.8 MB) on an enrolment table whose heap is about 12 MB.

Q1's gain is the clearest: a selective equality lookup becomes an index scan that touches 10 buffers instead of scanning the whole 12 MB heap. Q2's gain is smaller because the report legitimately returns 7,321 rows and still has to visit the matching heap pages; the partial index cuts the candidate set and the buffer traffic, but cannot make a large result set disappear. Q3 is discussed next.

## 6.3 The honest GIN result

The GIN index exists, is valid, and is the correct index for `@>` containment. On a 120-row catalogue, however, PostgreSQL correctly keeps a sequential scan: nine heap pages are cheaper than a GIN bitmap for two matching rows. The default after-plan is therefore still `Seq Scan`, and both before and after times are sub-millisecond (0.166 ms vs 0.071 ms; the difference is cache noise, not an index effect).

To prove the index is usable, `after.sql` runs the query once with `enable_seqscan = off` inside a rolled-back transaction. That produces a `Bitmap Index Scan on idx_course_tags_gin` in 0.084 ms. No performance claim is invented for this query. The index is the right choice for the access pattern and will be selected as the catalogue grows; at the current size, the planner's decision is correct.

## 6.4 Write-cost trade-off

The PDF asks for one trade-off discussion (PDF p. 2). The measurement inserts five independent 5,000-row batches into a scratch offering, with all triggers disabled inside the transaction and each batch rolled back. That isolates heap and index maintenance from the seat-counter and FK triggers, which are identical in both runs. The GIN index is on `course`, so the delta comes from the two new B-trees on `enrolment`.

| State | Median of five 5,000-row batches |
|---|---:|
| Before indexes | **51.879 ms** |
| After indexes | **74.241 ms** |

The two enrolment indexes add **22.362 ms per 5,000 rows**, or **4.47 µs per enrolment**, about **+43 %** on the isolated batch, plus 1.8 MB of storage. That is a real cost: every INSERT, UPDATE and DELETE now maintains two extra B-trees. We accept it because Q1 is a hot portal/roster path (77.6× faster) and Q2 is a repeated registrar report. The application's real enrolment path also pays the seat-counter trigger and FK checks (roughly 0.19 ms per row), so the index overhead is a fraction of the end-to-end write cost. A system with a much heavier write/read ratio could keep only Q1's index and compute Q2 as a periodic report.

## 6.5 Optional Citus bonus (implemented and measured)

The optional bonus (PDF p. 3; checklist pp. 4–5) distributes the real 162,871-row `univ.enrolment` table by `offering_id` in a Citus 14.2 cluster (coordinator + two workers, eight shards). The Citus image bundles PostgreSQL 17, not 18; the bonus is an isolated `--profile citus` experiment and the core system stays on PostgreSQL 18. The Citus table has no secondary indexes, triggers, RLS or foreign keys; only distribution is being measured.

The baseline is the same table on PostgreSQL 18 forced to a sequential scan, which represents Component C's un-indexed "before" state. Five warm runs per query:

| Query | Single-node, un-indexed | Citus distributed | Result |
|---|---:|---:|---|
| Q1 roster (`offering_id = 301`) | 22.563 ms | **4.380 ms** | **5.15× faster**, `Task Count: 1` (one shard) |
| Q2 failing grades (`grade < 10`) | 32.691 ms | 30.830 ms | effectively parity, `Task Count: 8` (all shards) |

The per-shard pruning query wins because only one of the eight shards is touched. The cross-shard query is at parity: the parallel scan helps, but coordinator and network overhead consume the gain. Against Component C's **tuned** single node (Q1 0.262 ms, Q2 25.088 ms), Citus is slower (16.7× and 1.23×). The honest conclusion is that a 1.8 MB index set is far cheaper than distribution at this data size; Citus would become attractive with a much larger event table or a write-heavy multi-tenant workload. Full method, plans and limitations: `component-c/citus/results.md`.

## 6.6 Limitations of the study

- The dataset is 162,871 events, at the low end of the target. The un-indexed scans are tens of milliseconds rather than hundreds; scaling the volume seed by 10 would make the same plans slower without changing the lesson.
- Q2 still reads 28,889 failing rows and returns 7,321. A nested-loop plan over the 240 SPRING 2026 sections reached about 9 ms when forced, but it needs a second overlapping partial index; the simpler three-index set was retained and the default planner result is reported.
- Timings move by a few percent between rebuilds because the volume seed uses `random()`. The plan shapes and the 77.6× / 1.92× story are stable.
- The Citus bonus is PG 17, not PG 18, and its table has no indexes/triggers/RLS/FKs; it is an isolated comparison, not the production schema. Q2 is reported as parity, not a stable distributed win.

# 7. Reflection

The strongest decision was to make Component A the single source of truth and to treat B as a derived read model. That kept the concurrency, security and audit arguments in one place and made the polyglot choice honest: Neo4j earns its place on traversal, not on being a second copy of the database. The second strong decision was the two-layer concurrency fix. Naming write skew precisely and showing the row lock plus the trigger/CHECK backstop is more defensible than claiming that "the database handles it".

If we did the project again, we would change five things:

1. **Scale the event table further.** 162k rows satisfies the brief, but 500k–1M would make the "before" scans hundreds of milliseconds and the performance story more dramatic. The seed is a one-line multiplier; the harder part is re-capturing the evidence.
2. **Automate the A → B refresh.** The CSV export + `LOAD CSV` pipeline is explicit and teachable, but a scheduled export or a small script that runs both steps would reduce the risk of demonstrating a stale graph.
3. **Measure a covering index for Q2.** A partial index on `(offering_id)` plus an index on `course_offering(term, acad_year)` produced a better nested-loop plan in a controlled test. We kept the simpler set, but a follow-up study could compare the two designs on write cost.
4. **Rehearse the live demo from a clean `down -v`.** The demo is self-checking and the tests pass, but the oral defense is a separate skill; the group should run the exact marker flow end to end and practise answering questions on both engines.
5. **Keep the Citus result as a measured negative.** The bonus shows that distribution is not free: at 162k rows a 1.8 MB index set beats a two-worker Citus cluster. A much larger event table or a write-heavy multi-tenant workload is the right Citus use case, not this dataset.

The main limitation is the consistency boundary: B is a snapshot and does not carry A's RLS or transactions. That is acceptable for curriculum advising and is stated openly rather than hidden. The report, the seed scripts and the tests are all in the repository; every claim in this document was executed on the standard lab.

# 8. Requirements checklist

The PDF's checklist (PDF pp. 4–5) is reproduced below with the evidence for each line.

| Requirement | Status | Evidence |
|---|---|---|
| A — ≥ 6 tables in 3NF with PK, FK, meaningful CHECK/UNIQUE | **Met** | 10 tables; 10 PK, 10 FK, 8 UNIQUE, 40 CHECK; `tests/verify_project.sql` |
| Composite type, array/collection, inheritance (or reasoned exclusion) | **Met** | `full_address`; `course.tags`, `instructor.office_hours`; `person → student/instructor` |
| ≥ 2 functions, ≥ 1 trigger, ≥ 1 procedure doing real work | **Met** | 5 functions, 3 triggers, 3 business procedures + refresh |
| Critical operation transaction-safe; anomaly named and explained | **Met** | `proc_enrol`; write skew; `FOR UPDATE` + trigger/CHECK; `tests/concurrency_test.*` PASS |
| ≥ 1 view and ≥ 1 materialized view | **Met** | `v_section_summary`, `v_my_enrolments`, `mv_course_stats` |
| Roles + GRANT/REVOKE + RLS on ≥ 1 table | **Met** | 3 roles; default-deny; RLS on `student` and `enrolment`; 4 policies; verification 0 → 6 rows |
| B — fitting engine, modelled natively | **Met** | Neo4j 5 graph; 4 node labels, 6 relationship types; NOT a table copy |
| B — ≥ 5 meaningful queries incl. traversal/aggregation | **Met** | Q0–Q7: 7 queries + DAG check; Q1/Q2 traversal, Q4/Q5 aggregation |
| B — written justification: access pattern, engine, what PostgreSQL loses | **Met** | `component-b/justification.md`; §5.4 of this report |
| C — realistic data volume | **Met** | 162,871 enrolments; `before.sql` prints the counts |
| C — three queries measured with EXPLAIN ANALYZE before tuning | **Met** | Q1–Q3 in `component-c/measurements/before.txt` |
| C — correct indexes incl. GIN, re-measured; before/after reported | **Met** | `indexes.sql`; `after.txt`; table in §6.2 of this report |
| C — one index trade-off discussed | **Met** | `write_cost.sql`; +4.47 µs/enrolment, 1.8 MB; §6.4 |
| Bonus — a table distributed with Citus and compared | **Met (bonus)** | `component-c/citus/`; Q1 5.15× faster on Citus, Q2 parity; tuned single-node still faster; §6.5 |
| Code rebuilds cleanly from `down -v` / `up`, with a README | **Met** | Verified clean rebuild; root `README.md`; self-checking demo |
| Report covers model, justifications, security and performance numbers | **Met** | this document |
| Slide deck tells the system's story | **Met** | `slides/Component_A_B_C_Defense.pptx` / `.pdf` (15 slides) |
| Live demo runs; every member answers questions on any part | **Prepared** | demo + concurrency + C scripts verified; the oral defense itself is a group activity, not a file |

# 9. Running the project

The exact marker flow:

```bash
docker compose --profile graph down -v
docker compose up -d postgres
docker compose logs -f postgres        # wait for "Demo finished"
```

The first boot builds the schema, functions, triggers, procedures, views,
security, reference seed, 162k volume and the self-checking demo. It takes
about a minute.

```bash
# interactive SQL
docker compose exec postgres psql -U student -d advdb

# concurrency proof
powershell -ExecutionPolicy Bypass -File tests\concurrency_test.ps1   # Windows
bash tests/concurrency_test.sh                                         # Linux/macOS/Git Bash

# Component B
docker compose --profile graph up -d
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/load_graph.cypher
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/queries.cypher

# Component C (from the clean, un-tuned database)
bash component-c/run_study.sh                                         # Linux/macOS/Git Bash
powershell -ExecutionPolicy Bypass -File component-c\run_study.ps1  # Windows

# Optional Citus bonus (isolated profile; PG17 inside Citus)
docker compose --profile citus up -d
bash component-c/citus/run_citus_bonus.sh                              # Linux/macOS/Git Bash
powershell -ExecutionPolicy Bypass -File component-c\citus\run_citus_bonus.ps1  # Windows
```

Neo4j Browser: <http://localhost:7474>, login `neo4j / studentpw`.
PostgreSQL: `student / student`, database `advdb`, port 5432. The core
engines are the course-lab images (`postgres:18`, `neo4j:5`); no core engine
was changed. The optional Citus bonus uses `citusdata/citus:14.2-pg17`
(PostgreSQL 17 is the version bundled with Citus 14.2), behind the `citus`
profile.

# Appendix A — repository map

```
component-a/sql/       01 schema · 02 functions · 03 triggers · 04 procedures
                       05 views · 06 security · 07 reference seed
                       08 volume seed · 09 self-checking demo
component-b/           load_graph.cypher · queries.cypher · justification.md
                       data/ (CSV snapshot) · export_graph_data.sh
component-c/           before.sql · indexes.sql · after.sql · write_cost.sql
                       results.md · measurements/ (raw evidence)
                       citus/ (optional bonus: coordinator + 2 workers,
                       setup/distribute/query scripts, measured results)
tests/                 concurrency_test.sh / .ps1 · verify_project.sql
docs/                  schema-diagram.md (Mermaid ER)
slides/                Component_A_B_C_Defense.pptx / .pdf
report/                PROJECT_REPORT.md / .docx / .pdf · er-diagram.png
```

# Appendix B — defense notes

**"Why is `seats_taken` allowed in a 3NF schema?"** It is a documented, guarded denormalization: one writer (the trigger), one CHECK, and it exists to turn capacity into a row that can be locked. The alternative is counting enrolments on every attempt, which is slower and does not solve the race by itself.

**"Why not SERIALIZABLE?"** It would work, but every caller becomes a retry loop and serialization failures can spill into unrelated work. One explicit row lock on the single contended section is surgical and easy to explain.

**"Why does the FK target `student`, not `person`?"** PostgreSQL foreign keys do not see rows stored in inheritance children. Pointing at `person` would constrain nothing; the concrete child is the only correct target.

**"Why Neo4j rather than MongoDB?"** The workload is multi-hop relationship traversal with edge thresholds. A document store would keep adjacency lists inside documents and force application-side joins for each hop. Neo4j's first-class edges and path patterns match the question.

**"Isn't B a copy of A?"** No: an enrolment is a relationship, `PASSED`/`FAILED` are types, `minGrade` is an edge property, person and student collapse into one node, and offerings/instructors/audit are deliberately absent.

**"What do you lose in B?"** Transactions, FK/CHECK enforcement, RLS and a single source of truth. That is exactly why B is an advising read model and A remains the registration system.

**"Why did Q2 only improve 1.9×?"** It returns 7,321 rows from 28,889 failing candidates, so the heap access is inherently large. The partial index reduces the candidate set and buffer traffic. A nested-loop plan with an extra overlapping index was faster in a controlled test, but we kept the simpler index set and report the default planner result honestly.

**"Why did Citus not beat the tuned single node?"** At 162k rows the whole table fits comfortably on one node, and a 1.8 MB index set answers Q1 in 0.26 ms. Citus wins the per-shard pruning case against an un-indexed scan (5.15×), but adds coordinator/network overhead; Q2 was parity. Distribution pays at a larger scale, not here.

**"What would you change?"** Scale the event table to 500k–1M, automate the A→B refresh, and rehearse the live demo from a clean `down -v`.
