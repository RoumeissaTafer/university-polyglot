# Implementation Report — Polyglot Persistence Capstone

**Project:** University Records — Components A, B and C
**Course:** Advanced Databases (UEF11), Université Constantine 2, 2026/2027
**Repository:** `C:\Users\Administrateur\OneDrive\Documents\university-polyglot`
**Report date:** 9 December 2026

---

## 1. Project overview

The project is one polyglot-persistence system for the **university records**
domain:

- **Component A** — a PostgreSQL 18 object-relational core in schema `univ`:
  10 tables, a composite type, two array columns, `person → student /
  instructor` inheritance, five functions, three triggers, three business
  procedures, a regular view, a `security_invoker` view, a materialized view,
  three roles, GRANT/REVOKE and row-level security.
- **Component B** — a Neo4j 5 derived graph for the prerequisite DAG and
  student history: 2,179 nodes, 62,447 relationships, seven meaningful
  queries plus a DAG check, and a half-page written justification.
- **Component C** — a measured performance study on A's real seeded volume:
  three representative queries, `EXPLAIN (ANALYZE, BUFFERS)` before/after,
  two B-trees, the required GIN index, and a measured write-cost trade-off.

The system runs on the standard course Docker lab: `postgres:18` and
`neo4j:5`, same credentials as the lab (`student/student`, db `advdb`;
`neo4j/studentpw`). No engine version was changed and no new service was
added for the core deliverables.

Deliverables now present: code + seed scripts, a clean-rebuild README, a
14-page written report (PDF + DOCX + Markdown source), a 15-slide defense deck
(PPTX + PDF + speaker notes), a self-checking demo, concurrency tests,
Component B's graph scripts, Component C's measurement scripts and raw
evidence.

---

## 2. Professor's requirements extracted from the PDF

The user referred to **`AD-Chapter1.pdf`**, but no file with that name exists
in the repository or in the Downloads folder. The file actually attached and
read for this task is:

`C:\Users\Administrateur\Downloads\Final_Project_Polyglot_Capstone (1).docx (2) (1).pdf`

It is a **5-page** document titled *Final Project · Capstone · Polyglot
Persistence Capstone*. The requirements below are taken from that document,
page by page; no requirement was invented. A 5-page reading was done in full
(cover/title, sections 1–7, checklist and ground rules).

### 2.1 Explicit requirements

| # | Requirement | PDF page | Status | Where implemented |
|---|---|---:|---|---|
| 1 | Take-home project, groups of 2–3, final oral defense with live demo | p. 1 | **PARTIALLY DONE — materials ready; live defense not performed** | deck + report + demo scripts |
| 2 | One application domain of your choice; PostgreSQL object-relational core + one NoSQL store + performance measurement | p. 1 | **DONE** | university records; A + B + C |
| 3 | Runs on the standard course Docker lab; no new tools, no changed engine versions | p. 1, p. 5 | **DONE** | `docker-compose.yml`: `postgres:18`, `neo4j:5` |
| 4 | Hand in code + seed scripts, written report, slide deck, oral defense | p. 1, p. 4 | **DONE for files; defense pending** | repo, `report/`, `slides/`, demo/test scripts |
| 5 | Model data in the object-relational way (composite, collections, inheritance) and in normalized tables | p. 1 | **DONE** | `full_address`; `tags`/`office_hours`; `person` hierarchy; 10 tables |
| 6 | Write real PL/pgSQL: functions, a trigger, a procedure; make one critical operation transaction-safe against a concurrency anomaly | p. 1, p. 2 | **DONE** | 5 functions, 3 triggers, 3 procedures; `proc_enrol` + `FOR UPDATE` + trigger/CHECK |
| 7 | Choose/model a NoSQL store (document, graph or wide-column) for a slice where it beats relational, and justify it | p. 1, p. 2 | **DONE** | Neo4j prerequisite graph; `justification.md` |
| 8 | Make a database faster/safer: EXPLAIN ANALYZE, indexes, roles/privileges/RLS | p. 1, p. 2 | **DONE** | Component C + Component A security |
| 9 | Explain and defend design decisions out loud | p. 1 | **PARTIALLY DONE — notes ready; oral defense pending** | slide notes, `component-a/DEFENSE_NOTES.md`, report Appendix B |
| 10 | A: schema of **at least six tables in 3NF**, with PK, FK, meaningful CHECK/UNIQUE | p. 2 | **DONE** | 10 tables; 10 PK, 10 FK, 8 UNIQUE, 40 CHECK |
| 11 | A: at least one composite type, one array/collection column, and either inheritance or a written reason it does not fit | p. 2 | **DONE** | `full_address`; `course.tags`, `instructor.office_hours`; `person → student/instructor` |
| 12 | A: at least two functions, one trigger, one procedure doing real work | p. 2 | **DONE** | 5 functions, 3 triggers, 3 business procedures + refresh |
| 13 | A: one critical operation (transfer/booking/stock decrement) transaction-safe; state the anomaly and how it is prevented (isolation or explicit locking) | p. 2 | **DONE** | `proc_enrol`; write skew; `SELECT … FOR UPDATE` + trigger/CHECK; proof tests |
| 14 | A: at least one view and one materialized view | p. 2 | **DONE** | `v_section_summary`, `v_my_enrolments`, `mv_course_stats` |
| 15 | A: at least three roles, GRANT/REVOKE, RLS on at least one table | p. 2 | **DONE** | `univ_admin`, `app_write`, `app_read`; RLS on `student` + `enrolment`; 4 policies |
| 16 | B: choose MongoDB, Neo4j or Cassandra for a sub-domain where it genuinely beats relational | p. 2 | **DONE** | Neo4j 5, prerequisite graph + student history |
| 17 | B: model it natively (not a copy-paste of SQL tables) | p. 2 | **DONE** | 4 node labels, 6 relationship types; enrolment is a relationship; `minGrade` on edge |
| 18 | B: load representative data and write at least five meaningful queries, including at least one aggregation/traversal/partition-aware query | p. 2 | **DONE** | 2,179 nodes / 62,447 edges; Q0–Q7 (traversal + aggregation) |
| 19 | B: half-page written justification: access pattern, why this engine, what PostgreSQL would lose | p. 2 | **DONE** | `component-b/justification.md`; report §5.4 |
| 20 | C: load realistic volume into main PostgreSQL tables; tens of thousands is plenty; generate with `generate_series`; main event table 100k–1M target | p. 2, p. 3 | **DONE** | 162,871 enrolments via `08_seed_volume.sql` |
| 21 | C: pick three representative queries; capture `EXPLAIN (ANALYZE, BUFFERS)` before tuning | p. 2 | **DONE** | Q1 roster, Q2 failing grades, Q3 tags; `before.sql` + `measurements/before.txt` |
| 22 | C: add the right indexes (B-tree and a GIN index for an array/JSONB column), re-measure, report before/after plans and timings in a small table | p. 2 | **DONE** | `indexes.sql`; `results.md` §2; raw `after.txt` |
| 23 | C: discuss one index trade-off (write cost, storage) | p. 2 | **DONE** | `write_cost.sql`; +4.47 µs/enrolment, 1.8 MB; `results.md` §5 |
| 24 | Data: generate your own data; keep a few hand-written reference rows, scale with `generate_series`; realism = many events referencing few entities | p. 3 | **DONE** | 15 hand courses, 12 scripted students, 5,000 generated students, 162k enrolments |
| 25 | B data: enough for meaningful queries (≈10k–50k documents, or a few thousand graph nodes with real relationships); derive from the same domain | p. 3 | **DONE** | 2,179 nodes, 2,047 students, complete catalogue, all prerequisites |
| 26 | Bonus (optional): distribute one hot table with Citus and compare | p. 3 | **DONE (bonus)** | `component-c/citus/`: Citus 14.2 + 2 workers, 8 shards; Q1 5.15× faster vs un-indexed, Q2 parity; tuned single-node still faster |
| 27 | Code + seed scripts must rebuild cleanly from `docker compose down -v` then `up`; README with exact commands | p. 4 | **DONE** | verified clean rebuild; root `README.md`; initdb scripts 01–09 |
| 28 | Written report about 8–15 pages: domain, ER/schema diagram, design justifications, transaction-safety argument, security model, performance before/after, reflection | p. 4 | **DONE** | `report/PROJECT_REPORT.pdf` (page count below), `.docx`, `.md` |
| 29 | Slide deck about 10–15 slides: domain, model, proud decisions, performance result | p. 4 | **DONE** | `slides/Component_A_B_C_Defense.pdf` (15 slides) |
| 30 | Oral defense + live demo; every member answers on any part | p. 4 | **PARTIALLY DONE — demo/tests verified; live defense pending** | demo/tests verified; rehearsal remains |
| 31 | Checklist is how the project is read: aim for every box in the first column, no numeric weights | p. 4–5 | **DONE for all core lines** | report §8 checklist; this table |
| 32 | Suggested pace: domain/ER/schema, logic/transaction/security, NoSQL/volume/tuning, report/slides/rehearsal | p. 5 | **DONE except final rehearsal** | all artifacts present |
| 33 | Ground rules: original work; cite external sources; standard lab; every member contributes to both PostgreSQL and NoSQL; AI help allowed but every line must be explainable | p. 5 | **PARTIALLY DONE — names/contribution record to fill** | see §10 |

### 2.2 Requirements implied by the PDF (not new features)

These are necessary consequences of the explicit text, and were treated as
requirements:

- A clean rebuild must not need manual steps after `up -d` (implied by
  "marker will run it", p. 4).
- The performance study must be re-runnable and its "before" state must
  still exist on a fresh rebuild (implied by p. 2 C + p. 4 rebuild rule).
- The NoSQL model must be defensible as native, not a table copy (p. 2).
- The concurrency claim needs evidence, not only prose (p. 2 + p. 1
  "live demo").
- The report needs actual before/after numbers, not estimates (p. 4).

### 2.3 Ideas that are NOT required by the PDF

- A second NoSQL engine (MongoDB/Cassandra) — the brief says *one* store.
- Citus distribution — explicitly optional (p. 3, pp. 4–5).
- More than 15 slides or more than 15 report pages — the PDF gives ranges.
- Building a web UI or REST API — not requested.
- A perfect external dataset — the PDF explicitly says generate your own.
- Additional tables/features beyond the domain — not requested and not added.

---

## 3. Initial project status (before this work)

The repository already contained a strong Component A and Component B:

- **Component A was complete and verified**: 10 tables, OR features,
  5 functions, 3 triggers, 3 procedures, 2 views + 1 materialized view,
  3 roles + RLS, ~163k enrolments, self-checking demo, Bash/PowerShell
  concurrency tests. Last verified count in the old README was 163,249
  enrolments.
- **Component B was complete and verified**: Neo4j graph, 2,179 nodes,
  62,447 relationships, Q0–Q7, cross-engine checks, half-page
  justification.
- **Component C was only a handoff/scaffold**: `component-c/README.md`
  described what to measure but contained no SQL, no indexes, no results,
  no measurements.
- **No written report** existed anywhere in the repository.
- **The slide deck covered only A and B** (14 slides) and explicitly said
  Component C was not implemented and no performance claims were made.
- **Root README** still described C as "scaffolded" and pointed to the
  handoff.
- The project had no compact acceptance/evidence script; it relied on the
  demo and the two concurrency scripts.

I did not rewrite Component A or B logic. Their files were left intact
except for documentation count updates; the existing architecture and
working features were preserved.

---

## 4. Work completed

### 4.1 Component C — full performance study

1. **Chose three representative queries** from the handoff and the real
   application workload:
   - Q1: section roster (`offering_id = ? AND status = 'ENROLLED'`);
   - Q2: failing grades in the most recent completed term (SPRING 2026);
   - Q3: catalogue tag containment (`tags @> ARRAY['databases']`).
2. **Captured the un-tuned baseline** with `before.sql`:
   - table counts;
   - an assertion that no `idx_%` index exists;
   - each query run twice (warm-up + measured) with
     `EXPLAIN (ANALYZE, BUFFERS)`.
3. **Added the right indexes** in `indexes.sql`:
   - `idx_enrolment_offering_status` — btree `(offering_id, status)`;
   - `idx_enrolment_failed_grade` — partial btree `(grade) WHERE grade < 10`;
   - `idx_course_tags_gin` — GIN `(tags)` (the required GIN index);
   - `ANALYZE` afterwards.
4. **Re-measured the identical workload** with `after.sql`, including index
   sizes and a forced-GIN proof (`enable_seqscan = off` inside a
   rolled-back transaction).
5. **Measured the write trade-off** with `write_cost.sql`: five 5,000-row
   batches, all triggers disabled in-transaction, each batch rolled back;
   median before = 51.879 ms, median after = 74.241 ms (+4.47 µs/enrolment,
   +43%), 1.8 MB of index storage.
6. **Wrote `results.md`** with the before/after table, plan explanation,
   honest GIN discussion and limitations.
7. **Added runners** (`run_study.sh`, `run_study.ps1`) that refuse to run if
   the database is already tuned; this protects the "before" state.
8. **Mounted Component C read-only** at `/component-c-pg` in the PostgreSQL
   container (deliberately not in `docker-entrypoint-initdb.d`).

Measured result: Q1 **20.337 → 0.262 ms (77.6×)**, Q2 **48.161 → 25.088 ms
(1.92×)**, Q3 **0.166 → 0.071 ms with no measurable change**; the GIN index
is valid but the 120-row planner keeps a sequential scan, reported honestly.

### 4.2 Optional Citus bonus (implemented and measured)

Added an isolated `citus` Compose profile: Citus 14.2 (bundled PostgreSQL
17.10) coordinator on host port 5433 + two workers, with 8 shards. The runner
copies the real 162,871-row `univ.enrolment` table from Component A,
distributes it by `offering_id`, and compares two queries with the un-indexed
single-node baseline:

- **Q1 roster** (distribution-key predicate): single-node 22.563 ms → Citus
  **4.380 ms (5.15× faster)**, `Task Count: 1`.
- **Q2 failing grades** (cross-shard): single-node 32.691 ms → Citus
  30.830 ms, effectively parity; `Task Count: 8`.
- Against Component C's **tuned** single node (0.262 / 25.088 ms), Citus is
  slower (16.7× / 1.23×). The honest conclusion: distribution does not
  replace indexes at 162k rows; it wins pruning against an un-indexed scan
  and pays coordinator/network overhead on cross-shard work.

The Citus profile is additive and never starts on the default marker flow.
The Citus image is PG17, not the core PG18; its table has no indexes,
triggers, RLS or FKs. Full method and plans: `component-c/citus/results.md`.

### 4.3 Written report

Created `report/PROJECT_REPORT.md` and built:

- `report/PROJECT_REPORT.pdf` — **14 pages**, within the requested 8–15;
- `report/PROJECT_REPORT.docx` — editable Word copy;
- `report/er-diagram.png` — schema figure generated from
  `report/generate_er_diagram.py`.

Contents: domain, architecture, ER diagram, 3NF/constraints, OR features,
PL/pgSQL, write-skew argument, views, security model, B's native graph and
query results, C's before/after and trade-off, reflection, requirements
checklist with PDF page references, run commands, file map and defense Q&A.

The PDF was built with ReportLab from the same Markdown because Word COM
export hung on this machine. The DOCX is still generated by python-docx; its
content is the same source, but it was not visually re-opened in Word.

### 4.4 Slide deck

- Added the Component C results slide (before/after table, index sizes,
  write trade-off, honest GIN note).
- Updated the story slide, cover, footers and conclusion from "A & B" to
  "A · B · C".
- Updated the verified count from 163,249 to 162,871.
- Exported a 15-slide PDF and kept a 15-slide Markdown script with speaker
  notes.
- Moved the old 14-slide A/B deck to `slides/archive/` so there is no
  contradictory deck in the submission folder.

### 4.5 Verification and documentation

- Added `tests/verify_project.sql` and saved its output as
  `tests/verification_results.txt`: object counts, OR features, constraints,
  views, roles, RLS (0 → 6 rows), volume, seat invariant, C baseline.
- Saved Component B's fresh load and query output in
  `component-b/measurements/`.
- Updated the root README: C complete, new C commands, new report/deck
  layout, corrected counts.
- Updated Component A's README/DEFENSE_NOTES counts and the "what C
  inherited" section to past tense.
- Ran a clean rebuild, both concurrency tests, the B load/queries and the
  whole C study; results are in §9.

---

## 5. Files created, modified, moved or deleted

### 5.1 Created

| File | Why |
|---|---|
| `component-c/before.sql` | un-tuned baseline: volume, index-absence check, Q1–Q3 twice |
| `component-c/indexes.sql` | 2 B-trees + required GIN + ANALYZE |
| `component-c/after.sql` | tuned captures, index sizes, forced-GIN proof |
| `component-c/write_cost.sql` | five 5,000-row insert batches; median trade-off |
| `component-c/results.md` | the measured before/after deliverable |
| `component-c/run_study.sh` | reproducible Linux/macOS/Git Bash runner |
| `component-c/run_study.ps1` | Windows runner |
| `component-c/measurements/before.txt` | raw psql before output |
| `component-c/measurements/after.txt` | raw psql after output |
| `component-c/measurements/indexes.txt` | index creation + sizes |
| `component-c/measurements/write_before.txt` | five insert times before |
| `component-c/measurements/write_after.txt` | five insert times after |
| `component-c/citus/README.md` | optional Citus bonus design + commands |
| `component-c/citus/results.md` | measured single-node vs distributed table |
| `component-c/citus/setup.sql` | register 2 workers, create un-indexed table |
| `component-c/citus/distribute.sql` | distribute by offering_id, 8 shards |
| `component-c/citus/single_node.sql` | five warm runs + forced seq-scan plans |
| `component-c/citus/distributed.sql` | five warm runs + Citus task-count plans |
| `component-c/citus/run_citus_bonus.sh` | Linux/macOS/Git Bash runner |
| `component-c/citus/run_citus_bonus.ps1` | Windows runner |
| `component-c/citus/measurements/single_node.txt` | raw single-node output |
| `component-c/citus/measurements/distributed.txt` | raw Citus output |
| `report/PROJECT_REPORT.md` | report source |
| `report/PROJECT_REPORT.pdf` | 14-page hand-in PDF |
| `report/PROJECT_REPORT.docx` | editable Word copy |
| `report/er-diagram.png` | ER/schema figure |
| `report/generate_er_diagram.py` | reproducible figure builder |
| `report/build_report.py` | Markdown → DOCX builder |
| `report/build_pdf.py` | Markdown → PDF builder (ReportLab) |
| `slides/Component_A_B_C_Defense.pptx` | 15-slide A/B/C deck |
| `slides/Component_A_B_C_Defense.pdf` | PDF export |
| `slides/Component_A_B_C_Defense.md` | 15-slide text + speaker notes |
| `slides/build_deck.py` | reproducible deck builder |
| `slides/export_deck.ps1` | PPTX → PDF/PNG export |
| `tests/verify_project.sql` | compact acceptance evidence |
| `tests/verification_results.txt` | actual output |
| `component-b/measurements/load.txt` | fresh Neo4j load report |
| `component-b/measurements/queries.txt` | fresh Q0–Q7 output |
| `IMPLEMENTATION_REPORT.md` | this document |

### 5.2 Modified

| File | Change |
|---|---|
| `README.md` | C status complete, C commands, new report/deck paths, counts 163k |
| `docker-compose.yml` | read-only mounts `/component-c-pg` and `/tests` (not initdb); optional `citus` profile (coordinator + 2 workers) |
| `component-a/README.md` | counts 162,871; "left for C" became "C inherited/measured" |
| `component-a/DEFENSE_NOTES.md` | 166k → 163k / 162,871 counts |
| `component-c/README.md` | rewritten from handoff to complete design + results |
| `component-b/load_graph.cypher` | only a trailing newline (pre-existing uncommitted change; not functional) |

### 5.3 Moved (not deleted)

| From | To | Why |
|---|---|---|
| `slides/Component_A_B_Defense.pptx` | `slides/archive/` | superseded 14-slide A/B deck |
| `slides/Component_A_B_Defense.pdf` | `slides/archive/` | same |
| `slides/Component_A_B_Defense.md` | `slides/archive/` | same |

### 5.4 Deleted

**None.** The zero-byte file named `(pre` that was already in the repository
was left untouched because it is not mine to delete. No working feature or
source file was removed.

---

## 6. Explanation of each important implementation

### 6.1 Why Component C has no indexes in the schema

`component-a/sql/01_schema.sql` intentionally creates only PK/UNIQUE
constraint indexes. If the tuning indexes were in the initdb path, a marker's
clean rebuild would already be tuned and the "before" measurement would no
longer exist. `component-c/indexes.sql` is therefore a separate file, and
`run_study` refuses to run if an `idx_%` index already exists.

### 6.2 Query choices and index reasoning

- **Q1 roster**: `offering_id` is selective; `status` is the second column so
  the index can answer the predicate without reading the heap for
  non-enrolled rows. A B-tree is the correct method for equality.
- **Q2 failing grades**: only failing rows are ever reported, so a **partial**
  B-tree (`WHERE grade < 10`) is smaller and cheaper than indexing all
  162,871 grades. The query still returns 7,321 rows, so the honest speed-up
  is 1.92×, not an invented order of magnitude.
- **Q3 tags**: `@>` containment is the array operator class GIN supports; a
  B-tree cannot answer it. The index is required, exists, and is forced in
  `after.sql` to prove validity. On 120 courses the planner correctly keeps
  a sequential scan; `results.md` states this rather than claiming a win.

### 6.3 Write-cost methodology

The benchmark disables all triggers in-transaction to isolate heap + index
maintenance from the seat-counter and FK triggers, then rolls back each
batch. It uses five runs and reports the median, avoiding first-run cache
noise. The delta (+4.47 µs/enrolment, +43%) is attributed to the two new
B-trees; the GIN is on `course` and is not touched by enrolment inserts.

### 6.4 Report generation

The report is authored once in Markdown. Two builders read the same file:
`build_report.py` produces DOCX, `build_pdf.py` produces PDF with ReportLab.
The ER figure is generated by matplotlib and embedded. The PDF is the
verified hand-in copy (14 pages); the DOCX is editable. Word COM was attempted
for the PDF but hung on this machine, so it is not part of the verified path.

### 6.5 Deck update

The deck was edited programmatically to preserve the existing visual design
(colours, shapes, fonts). The only added slide is the C result slide; the
conclusion and page numbers were renumbered. Speaker notes were updated so
no one claims C is missing or invents a performance number.

### 6.6 Tests added

`tests/verify_project.sql` prints the object counts, OR features, constraint
mix, views, roles, policies, an RLS demonstration (0 rows without context,
6 for student 6), volume, seat violations, materialized view and C baseline.
It is evidence, not a replacement for the self-checking demo or concurrency
tests.

---

## 7. Libraries and dependencies

### Runtime (project)

- **PostgreSQL 18** (`postgres:18`) — database, PL/pgSQL, RLS, matview.
- **Neo4j 5** (`neo4j:5`) — graph store.
- **Docker / Docker Compose** — standard lab runtime.
- **psql** and **cypher-shell** — clients used by the scripts.
- No application framework, no ORM, no web server; the project is a
  database capstone, as required.

### Build/documentation tools (not runtime dependencies)

- Python 3.13 with `python-pptx` (deck), `python-docx` (DOCX),
  `matplotlib` (ER figure), `reportlab` + Pillow (PDF), `pypdf`/`pymupdf`
  (page count and visual inspection).
- PowerShell + Microsoft PowerPoint COM (PPTX → PDF). Word COM was attempted
  for report export but hung; ReportLab is the working path.
- No new library was added to the database or to the runtime stack.

---

## 8. Commands needed to run the project

### Clean rebuild (marker flow)

```bash
docker compose --profile graph down -v
docker compose up -d postgres
docker compose logs -f postgres        # wait for "Demo finished"
```

### Interactive SQL

```bash
docker compose exec postgres psql -U student -d advdb
```

### Concurrency proof

```bash
powershell -ExecutionPolicy Bypass -File tests\concurrency_test.ps1   # Windows
bash tests/concurrency_test.sh                                         # Linux/macOS/Git Bash
```

### Component B

```bash
docker compose --profile graph up -d
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/load_graph.cypher
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/queries.cypher
```

Neo4j Browser: <http://localhost:7474>, `neo4j / studentpw`.

### Component C (fresh un-tuned database)

```bash
bash component-c/run_study.sh                                         # Linux/macOS/Git Bash
powershell -ExecutionPolicy Bypass -File component-c\run_study.ps1    # Windows
```

Or manually:

```bash
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/before.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/write_cost.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/indexes.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/after.sql
docker compose exec -T postgres psql -U student -d advdb -f /component-c-pg/write_cost.sql
```

### Acceptance sheet

```bash
docker compose exec -T postgres psql -U student -d advdb -f /tests/verify_project.sql
```

### Rebuild report/deck artifacts (optional)

```bash
python report/build_pdf.py
python report/build_report.py
python slides/build_deck.py
powershell -ExecutionPolicy Bypass -File slides/export_deck.ps1
```

---

## 9. Tests performed and actual results

All of these were executed on 9 December 2026 on the standard Docker lab.

| Test | Command | Actual result |
|---|---|---|
| Clean rebuild | `docker compose --profile graph down -v` then `docker compose up -d postgres` | **PASS** — log reached `Demo finished`; schema, logic, security, seed and self-checking demo ran |
| Volume after rebuild | `SELECT count(*) FROM univ.enrolment` | **162,871** enrolments; 1,212 offerings; 5,047 students; 120 courses; 112 prerequisites |
| Seat invariant | `SELECT count(*) … WHERE seats_taken > capacity` | **0 violations** |
| Acceptance sheet | `/tests/verify_project.sql` | 10 tables, 5 functions, 4 procedures (3 business + refresh), 3 triggers; `full_address`; two array columns; person→student/instructor; 10 PK / 10 FK / 8 UNIQUE / 40 CHECK; 3 roles; RLS on student + enrolment; 4 policies; matview 120 rows |
| RLS demonstration | `SET ROLE app_read; SELECT count(*) …` | **0 rows** with no context; **6 rows** for student 6 (Amine); default-deny works |
| Concurrency (Windows) | `powershell … tests\concurrency_test.ps1` | **PASS** — 1 enrolment, `seats_taken = 1`, exactly 1 `SECTION_FULL`; fixture cleaned |
| Concurrency (Git Bash) | `bash tests/concurrency_test.sh` via `C:\Program Files\Git\bin\bash.exe` | **PASS** — same invariants |
| B clean load | `load_graph.cypher` | departments 6, programs 6, courses 120, students 2,047, REQUIRES 112, PASSED 38,067, FAILED 11,306, ENROLLED_IN 12,962 |
| B queries | `queries.cypher` | Q0 0 cycles; Q1 six prerequisites with depths 4/3/2/2/1/1; Q2 MATH1003 + INFO3002; Q3 INFO2001, INFO2002, INFO3001; Q4 17/17/17/16/16/16; Q5 6/5/4; Q6 11 eligible; Q7 threshold audit rows |
| C: Q1 before | `before.sql` | Seq Scan, 20.337 ms; 1,587 buffers; 162,577 rows removed |
| C: Q1 after | `after.sql` | Index Scan on `idx_enrolment_offering_status`, 0.262 ms (77.6×) |
| C: Q2 before | `before.sql` | Hash Join + Seq Scan, 48.161 ms; 28,889 failing rows from 162,871 |
| C: Q2 after | `after.sql` | Hash Join + Bitmap Heap Scan on partial index, 25.088 ms (1.92×) |
| C: Q3 before | `before.sql` | Seq Scan, 0.166 ms |
| C: Q3 after | `after.sql` | Seq Scan, 0.071 ms; forced GIN 0.084 ms — no default speed-up claimed |
| C: index sizes | `indexes.sql` / `after.sql` | composite 1,176 kB; partial 648 kB; GIN 16 kB; total 1,840 kB |
| C: write cost | `write_cost.sql` before/after | medians 51.879 ms vs 74.241 ms per 5,000 rows → +4.47 µs/enrolment (+43%) |
| Citus profile | `docker compose --profile citus up -d` + runner (PowerShell and Git Bash) | **PASS** — coordinator + 2 workers healthy, workers registered, 162,871 rows copied and distributed into 8 shards |
| Citus Q1 | `distributed.sql` vs `single_node.sql` | single-node 22.563 ms → Citus **4.380 ms (5.15× faster)**, `Task Count: 1` |
| Citus Q2 | `distributed.sql` vs `single_node.sql` | single-node 32.691 ms → Citus 30.830 ms (parity), `Task Count: 8` |
| Citus vs tuned C | compare with C after | Citus 4.380 vs tuned 0.262 ms (16.7× slower); 30.830 vs 25.088 ms (1.23× slower) — honest negative result |
| Report PDF | `python report/build_pdf.py` + pypdf | **14 pages**, within 8–15; page count checked |
| Deck | `python slides/build_deck.py` + PowerPoint export | **15 slides**, within 10–15; PDF and PNG renders checked |

No warnings or exceptions remain in the final database flow. `NOTICE`
messages in the demo are expected and correspond to the intended refusals.

### Tests not performed / not verifiable here

- The **live oral defense** itself (it is a group presentation, not a file).
- The **DOCX visual layout**; Word COM export hung, so the PDF was verified
  instead. The DOCX is structurally generated from the same Markdown.
- The Citus cluster is a **two-worker lab topology with replication factor
  1**, not a production HA topology.

---

## 10. Requirements that remain incomplete

1. **Oral defense + live demo** — cannot be completed by code alone. The
   demo, concurrency proof, B queries and C scripts are verified; the group
   still has to rehearse and present. This is the only core PDF line not
   marked DONE in the report checklist (it is marked "Prepared").
2. **Group member names/IDs** — the README table and the report cover still
   have placeholders (`_your name_`, `_friend_`, and a blank group line).
   The PDF says groups of 2–3; fill the actual names and student numbers
   before submission. This is missing information from the user, not a code
   defect.
3. **Bash test on WSL** — the WSL distro lacks Docker integration, but the
   Git Bash path was used and **PASSED**. The `.sh` script itself is fine;
   this is an environment note only.
4. **Report DOCX** — produced but not visually opened in Word; the verified
   hand-in PDF is `report/PROJECT_REPORT.pdf`.

Everything else in the professor's checklist is implemented and tested,
including the optional Citus bonus.

---

## 11. Known limitations and problems

- **Dataset size is at the low end**: 162,871 enrolments satisfies the
  100k–1M target, but the brief's "hundreds of milliseconds" example is not
  reached; Q1/Q2 before-times are 20/48 ms. The plans and the 77.6×/1.92×
  story are stable, but scaling the seed by 10 would make the study more
  dramatic. This is stated in `component-c/results.md` §7.
- **Q2 is only 1.92× faster** because it returns 7,321 rows. The partial
  index cuts candidates and buffers, but the heap access remains large.
  An alternative nested-loop plan with a second overlapping index reached
  ~9 ms when forced; it was not retained, and the report says so.
- **GIN is not chosen by the planner** on the 120-row course table. The
  index is correct and valid; the forced path proves it. No false GIN
  speed-up is claimed.
- **Component B is a snapshot**: it is eventually consistent and does not
  carry A's transactions or RLS. This is a deliberate boundary, documented
  in `component-b/README.md` and report §5.4.
- **RLS is only on A**: B is a read model for advising; it is not the
  student portal store. Stated openly.
- **Report build path**: Word COM hung on this machine; ReportLab was used
  for the verified PDF. The DOCX exists but was not visually checked.
- **Citus is PG17, not PG18**: the Citus 14.2 image bundles PostgreSQL 17.10;
  the core project remains on PG18. The bonus table has no indexes, triggers,
  RLS or FKs. Q2 is parity, not a stable distributed win, and the tuned
  single node is faster than Citus at this data size.
- **Counts move slightly between rebuilds** because `08_seed_volume.sql`
  uses `random()`. The verified build has 162,871 enrolments; the report
  and deck use that number, while the README uses ~163k to reflect the
  random variation.
- **No `AD-Chapter1.pdf` was found**; the attached capstone PDF was read in
  full and used. If the user intended a different chapter PDF, it was not
  present at the stated path.
- **Pre-existing uncommitted change** in `component-b/load_graph.cypher`
  (a trailing newline) was left as-is; it does not affect behavior.
- **Pre-existing zero-byte file `(pre`** was left untouched.

---

## 12. What the user must do before submission

1. Fill in the group member names and student numbers in:
   - `README.md` (the three table rows),
   - `report/PROJECT_REPORT.md` + rebuild PDF (cover "Group members"),
   - `slides/Component_A_B_C_Defense.md` if the cover needs names.
2. Rehearse the live demo from a clean `down -v` and assign each member a
   part of A, B and C (the PDF requires every member to answer on any part).
3. Read the report Appendix B and `component-a/DEFENSE_NOTES.md`; be ready
   to explain write skew, `FOR UPDATE`, the trigger/CHECK backstop,
   `security_invoker`, the native graph choices, the C trade-off and the
   Citus pruning-vs-cross-shard result.
4. Optional: the Citus bonus is already measured; no further Citus work is
   required.
