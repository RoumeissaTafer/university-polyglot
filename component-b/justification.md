# Component B justification — Neo4j for the prerequisite graph

**Access pattern.** Component B moves *curriculum reachability* to Neo4j,
not record keeping. Advisors ask variable-depth questions: every transitive
prerequisite of *Bases de Données Avancées* in dependency order; which
courses become unreachable if *Analyse I* is failed; what a particular
student may take next given their transcript; which foundation courses unlock
the most of the catalogue. The answer is a set of paths whose length is not
known in advance, and the interesting predicate is reachability, not a column
value.

**Why a graph engine fits.** The prerequisite edge is a first-class
relationship carrying its own property (`minGrade`). Cypher expresses the
questions in the same shape as the domain:

```cypher
MATCH (target:Course {code:'INFO3001'})-[:REQUIRES*1..]->(pre:Course)
RETURN pre.code, max(length(...)) AS depth
```

is the transitive closure; reversing the arrow answers impact analysis;
combining the closure with `(s:Student)-[:PASSED]->(pre)` produces a
personalised study plan in one pattern. The engine walks adjacency directly:
there is no join order to choose at each hop, and path length is a value
(`length(p)`), not a counter we maintain ourselves.

**What PostgreSQL would lose.** In Component A the prerequisite table is
still an edge list, but every traversal becomes a `WITH RECURSIVE` query:
anchor term, recursive term, `UNION` (or `UNION ALL` plus a cycle guard), a
depth column, and joins back to course, offering and enrolment to apply the
student's history. For one hop that is readable; for "all unmet
prerequisites of INFO3001 in dependency order" it becomes a recursive CTE
joined to a second anti-join against completions, and the planner must
materialise intermediate rows at every level. PostgreSQL can answer it — the
model is not incapable — but the graph shape is encoded in rows and
reconstructed by every query, and deep paths are exactly the workload where
the recursive plan is least comfortable.

**What we give up, and why that is acceptable.** Moving the slice out of
PostgreSQL costs one transactional source of truth, foreign keys and CHECKs,
row-level security, and set-based reporting over 165k enrolments. We
therefore do not move the record system. Component A remains the source of
truth; Component B is a derived read model rebuilt by export plus
`LOAD CSV`. The cost is an explicit consistency boundary — a new prerequisite
is not in the graph until the snapshot is reloaded — which is acceptable for
advising queries and is the standard polyglot trade: use the graph for
traversal, keep the ledger relational.

Neo4j also cannot enforce the domain rules that matter here. It re-creates
uniqueness with constraints, but `minGrade BETWEEN 0 AND 20` and DAG
acyclicity stay in PostgreSQL (`trg_assert_prereq_dag`); after each load,
query Q0 checks that no course transitively requires itself. The division is
deliberate: **the engine that owns the data owns the invariants; the engine
that serves traversal owns the pattern.**
