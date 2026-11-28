# Component B — Neo4j prerequisite graph (HANDOFF — to be built)

> **Status: scaffold only.** Component A (the PostgreSQL core) is complete;
> the files here give the graph builder the lab conventions, the export
> helper, and a checklist — the actual Neo4j modeling and queries are
> Component B's work.

## What the brief requires (Component B, from the capstone PDF)

- Choose **Neo4j** for the sub-domain where it genuinely beats relational.
  For the University records domain the PDF itself hints: *"prerequisite
  graph → Neo4j"*.
- Model it **natively** (nodes + relationships with properties) — **not** a
  copy-paste of the SQL tables.
- Load representative data and write **at least 5 meaningful queries**,
  including at least one **path/traversal** query.
- Write a **half-page justification**: the access pattern, why this engine
  fits it, and what you would lose by keeping it in PostgreSQL.

## Why the prerequisite graph is the right slice (starter argument)

The `univ.prerequisite` table is *already* a directed graph — it is stored
relationally only because PostgreSQL is the backbone of the whole domain.
The interesting university questions on it are **reachability** questions:

- "In what order must a student pass courses to reach *Bases de Données
  Avancées*?" — transitive closure, variable-length path.
- "Which courses are *not* blocked if we retire *Analyse I*?" — reverse
  traversal.
- "How deep is the longest prerequisite chain in each department?" — path
  length aggregation.

In SQL these are recursive CTEs (`WITH RECURSIVE` — see
`univ.fn_prereq_acyclic` in `component-a/sql/02_functions.sql` for a taste);
in Cypher they are one `MATCH (a)-[:REQUIRES*]->(b)` pattern. Multi-hop
traversal is the textbook graph workload — no joins to plan, no join order
to get wrong, the engine walks pointers.

## The lab conventions you inherit

| What            | Value                                                      |
|-----------------|------------------------------------------------------------|
| Engine          | `neo4j:5` (same image/version as the course lab)          |
| Compose service | `neo4j`, behind the `graph` profile — see root `docker-compose.yml` |
| Browser         | http://localhost:7474                                      |
| Bolt            | `bolt://localhost:7687`                                    |
| Auth            | `neo4j / studentpw`                                         |
| Mount           | `./component-b` is visible inside the container at `/component-b` |

Start it: `docker compose --profile graph up -d`

## Where the data comes from (same domain, one system)

`export_prereq_graph.sql` (in this folder) prints the exact course node list,
the prerequisite edge list with `min_grade`, and the volumes available.
Run it:

```bash
docker compose up -d postgres
docker compose exec postgres psql -U student -d advdb \
    -f /component-b/export_prereq_graph.sql
```

Suggested native model:

```
(:Course  {code, title, dept, credits})
(:Student {id, name, status})
(:Course)-[:REQUIRES {min_grade}]->(:Course)     <- from univ.prerequisite
(:Student)-[:ENROLLED_IN {term, year}]->(:Course) <- optional slice
```

Drop your `.cypher` seeds in this folder (e.g. `load_courses.cypher`,
`queries.cypher`) and load them from the Browser, or mount + `LOAD CSV`.

## Suggested file layout for this folder

```
component-b/
  README.md                    <- this file; grow your justification here
  export_prereq_graph.sql      <- provided: data bridge from Component A
  load_graph.cypher           <- you write: node + edge creation
  queries.cypher               <- you write: the 5+ queries, commented
  justification.md             <- you write: the required half-page
```

## Five-query starter menu (each maps to a real workload)

1. **Transitive prerequisites** of `INFO3001` (the * path query — required).
2. **Study plan order** for one student: their unfinished courses sorted by
   dependency depth.
3. **Reverse reachability**: everything that becomes unreachable if
   `MATH1001` is not passed.
4. **Longest chain per department** (path length aggregation).
5. **Bottleneck courses**: top-5 courses by in-degree of transitive
   prerequisites (a `WITH ... ORDER BY size(...)` aggregation).

Remember: Component B does **not** need the full 165k enrolments — a few
thousand nodes with real relationships is plenty (the brief says so).
