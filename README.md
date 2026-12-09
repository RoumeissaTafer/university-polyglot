# Polyglot Persistence Capstone — University Records

**Advanced Databases (UEF11) · Université Constantine 2 · 2026/2027**

One domain — *university records: students, programs, enrolments, grades* —
implemented on a **PostgreSQL object-relational core** (Component A,
complete), extended with a **Neo4j prerequisite graph** (Component B,
complete) and a **performance & tuning study** (Component C, complete and
measured).

| Group member | Component | Status |
|--------------|-----------|--------|
| _your name_  | A — PostgreSQL OR core | **complete, tested** |
| _friend_     | B — Neo4j prerequisite graph | **complete, tested** (see `component-b/README.md`) |
| _friend_     | C — tuning study | **complete, measured** (see `component-c/results.md`) |

---

## Quick start (the exact marker flow)

```bash
docker compose down -v      # stop AND wipe -> guarantees a clean rebuild
docker compose up -d        # start PostgreSQL 18 + build + seed + self-check
docker compose logs -f postgres   # watch the whole build, then the 09 demo
```

First boot takes roughly a minute (schema → logic → security → reference
seed → ~163,000 generated enrolments → guided demo). When the log shows
`Demo finished`, everything has already **verified itself** — every
"must fail" case in the demo aborts the rebuild if the engine does not
refuse it.

Explore:

```bash
# interactive psql (same credentials as the course lab)
docker compose exec postgres psql -U student -d advdb

# re-run the guided demo any time (it rolls itself back)
docker compose exec postgres psql -U student -d advdb \
    -f /docker-entrypoint-initdb.d/09_demo.sql

# the concurrency proof: two parallel sessions racing for one seat
bash tests/concurrency_test.sh                 # Linux / macOS / Git Bash
powershell -ExecutionPolicy Bypass -File tests\concurrency_test.ps1   # Windows
```

Start Neo4j for Component B (same image and version as the course lab):

```bash
docker compose --profile graph up -d    # browser: http://localhost:7474 (neo4j/studentpw)

# load the native prerequisite graph (idempotent), then run Q0–Q7
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/load_graph.cypher
docker compose exec -T neo4j cypher-shell -u neo4j -p studentpw \
    -f /component-b/queries.cypher
```

Run the Component C study on the **clean, un-tuned** database (it must be
run before any `component-c/indexes.sql`; a fresh `down -v && up -d` gives
that state):

```bash
# Linux / macOS / Git Bash
bash component-c/run_study.sh

# Windows
powershell -ExecutionPolicy Bypass -File component-c\run_study.ps1
```

The runner captures `EXPLAIN (ANALYZE, BUFFERS)` before/after, creates the
two B-trees and the GIN index, measures the write trade-off, and writes the
raw output to `component-c/measurements/`. The summary is
`component-c/results.md`.

Optional Citus bonus (isolated profile; PostgreSQL 17 inside Citus, not the
core PG18):

```bash
docker compose --profile citus up -d
bash component-c/citus/run_citus_bonus.sh                              # Linux/macOS/Git Bash
powershell -ExecutionPolicy Bypass -File component-c\citus\run_citus_bonus.ps1   # Windows
```

It distributes the real 162,871-row `univ.enrolment` table by `offering_id`
across 2 workers / 8 shards and compares Q1 (pruning) and Q2 (cross-shard)
with the single-node baseline. Summary: `component-c/citus/results.md`.

> To wipe **both** databases, use `docker compose --profile graph down -v`.
> A plain `docker compose down -v` only stops the default (PostgreSQL)
> service; profiled services such as Neo4j must be named in the profile.

> If another PostgreSQL (e.g. the `advdb-lab` stack) is already bound to
> host port 5432, stop it first (`docker stop advdb-postgres`) or change
> the host port in `docker-compose.yml`. Same for Neo4j on 7474/7687
> (`docker stop advdb-neo4j`).

## Repository layout

```
university-polyglot/
├── docker-compose.yml          postgres:18 (+ neo4j:5 behind a profile) — mirrors advdb-lab
├── IMPLEMENTATION_REPORT.md    audit, requirement checklist, file list, test evidence
├── component-a/                ← COMPLETE — the PostgreSQL OR core
│   ├── README.md               full design document: every choice and why
│   ├── DEFENSE_NOTES.md        oral-defense Q&A prep
│   └── sql/                    (mounted as /docker-entrypoint-initdb.d)
│       ├── 01_schema.sql       schema `univ`: 10 tables, composite type,
│       │                       arrays, person→student/instructor inheritance
│       ├── 02_functions.sql    5 functions (GPA, prereq check, transcript, …)
│       ├── 03_triggers.sql     3 triggers (seat counter, grade audit, DAG guard)
│       ├── 04_procedures.sql   3 procedures (enrol = concurrency-safe, grade, withdraw)
│       ├── 05_views.sql        view + security_invoker view + materialized view
│       ├── 06_security.sql     3 roles, GRANT/REVOKE, RLS on student & enrolment
│       ├── 07_seed_reference.sql   hand-written, readable reference rows
│       ├── 08_seed_volume.sql   generate_series volume (~163k enrolments)
│       └── 09_demo.sql          self-checking guided demo (rolls back)
├── component-b/                ← COMPLETE — the Neo4j prerequisite graph
│   ├── README.md               design doc: model, data, queries, defense Q&A
│   ├── justification.md        the required half-page written justification
│   ├── load_graph.cypher       native nodes/edges loaded from CSV
│   ├── queries.cypher          Q0–Q7: traversal + aggregation queries
│   ├── data/                   snapshot exported from Component A
│   ├── export_graph_data.sh    regenerate that snapshot from PostgreSQL
│   └── export_prereq_graph.sql data bridge helper (from the original handoff)
├── component-c/                ← COMPLETE — the performance & tuning study
│   ├── README.md               design doc + requirements mapping + commands
│   ├── results.md              before/after table, plans, trade-off
│   ├── before.sql              un-tuned captures (Q1–Q3, warm-up + measured)
│   ├── indexes.sql             2 B-trees + the required GIN index
│   ├── after.sql               tuned captures + forced-GIN proof
│   ├── write_cost.sql          5× 5,000-row insert benchmark (median)
│   ├── run_study.sh / .ps1     one-command runners
│   ├── measurements/           raw psql evidence from the verified run
│   └── citus/                  OPTIONAL bonus: coordinator + 2 workers,
│                               setup/distribute/query scripts, measured
│                               single-node vs distributed results
├── tests/
│   ├── concurrency_test.sh    two parallel sessions → exactly one seat
│   ├── concurrency_test.ps1    Windows PowerShell twin
│   └── verify_project.sql      compact object/constraint/RLS evidence sheet
├── docs/
│   ├── schema-diagram.md       ER + graph-model docs (GitHub renders the Mermaid)
│   └── er/                     rendered ER diagram & Neo4j model (PNG + SVG,
│                               with editable .mmd sources and regeneration
│                               commands) — paste these into the report
├── report/
│   ├── PROJECT_REPORT.md       written report source (8–15 pages)
│   ├── PROJECT_REPORT.docx     Word deliverable
│   ├── PROJECT_REPORT.pdf      PDF hand-in copy (14 pages)
│   └── er-diagram.png          schema figure
└── slides/
    ├── Component_A_B_C_Defense.pptx  15-slide oral-defense deck (A+B+C)
    ├── Component_A_B_C_Defense.pdf   PDF export for submission/reading
    └── Component_A_B_C_Defense.md    slide text + speaker notes
```

## What the seeded database contains

After a clean `down -v && up -d` (numbers move a little each rebuild —
`08` uses `random()`; the minimum bars are guaranteed):

| Table | ~Rows | Role in the design |
|-------|-------|--------------------|
| `univ.enrolment` | **~163,000** | main event table (Component C tunes this) |
| `univ.course_offering` | ~1,212 | sections: 1–2 hand, 3+ generated |
| `univ.student` | ~5,047 | 12 hand + 35 demo-fillers + 5,000 generated |
| `univ.instructor` | 205 | 5 hand + 200 generated |
| `univ.course` | 120 | 15 hand + 105 generated (all with `tags` arrays) |
| `univ.prerequisite` | ~112 | the DAG Component B mirrors into Neo4j |

## Engine versions (course-lab compliance)

Exactly the images the standard `advdb-lab` uses — no new tools, no changed
engine versions: **postgres:18** (user `student`, db `advdb`), **neo4j:5**
(`neo4j/studentpw`). The optional Citus bonus uses `citusdata/citus:14.2-pg17`
(PostgreSQL 17 is the version bundled with Citus 14.2); it is behind the
`citus` profile and does not change the core PostgreSQL 18 service.

## Where the documentation lives

- **`component-a/README.md`** — the full design document for Component A
  (requirements mapping, 3NF argument, OR-feature justifications, the
  transaction-safety argument, the security model, file-by-file walkthrough).
  This doubles as source material for the written report.
- **`component-a/DEFENSE_NOTES.md`** — likely examiner questions with answers.
- **`component-b/README.md`** — the Component B design document (native
  graph model, data provenance, the seven queries with their results, the
  consistency boundary, and defense Q&A); **`component-b/justification.md`**
  is the required half-page argument.
- **`component-c/README.md`** — the Component C design document: requirements
  mapping, method, files and commands. **`component-c/results.md`** is the
  measured deliverable (before/after plans and timings, GIN discussion,
  write-cost trade-off); raw psql output is in `component-c/measurements/`.
- **`component-c/citus/README.md`** — the optional Citus bonus: architecture,
  commands, PG17 caveat and measured single-node vs distributed comparison;
  **`component-c/citus/results.md`** has the numbers and the honest
  conclusion (pruning wins vs un-indexed, tuned single-node still wins at
  162k rows).
- **`report/PROJECT_REPORT.pdf`** — the written report (14 pages), also as
  `.docx` and Markdown source. It covers the domain, ER diagram, design
  justifications, transaction safety, security, the C before/after numbers
  and the requirements checklist.
- **`slides/Component_A_B_C_Defense.pptx`** — the 15-slide oral-defense deck
  for Components A, B and C (also exported as **`.pdf`**);
  **`slides/Component_A_B_C_Defense.md`** is the editable slide text and
  rehearsal script.
