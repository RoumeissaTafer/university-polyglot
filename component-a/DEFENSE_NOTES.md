# Component A — defense notes (Q&A prep)

The brief's rule: *unexplained code scores as missing.* These are the
questions a defense examiner is most likely to ask about this component,
with the answer you should be able to give in 30–60 seconds. Every answer
points at a file you can open live.

---

## Object-relational modeling

**Q: Why a composite type for the address instead of five columns or a
normalized address table?**
A: An address is one structured attribute used by two entities (person,
department). Five inline columns repeat a layout across tables; a
normalized ADDRESS table would be a join nobody wants for display-only
data. The composite type keeps it one column, dot-accessible
(`(home_addr).city`), and lets the seed build values with `ROW(...)::
univ.full_address`. Caveat we handle: composite attributes can't carry
NOT NULL — so the structural rule is a table CHECK (01_schema.sql).

**Q: Why arrays for course tags? Where's the TAG table?**
A: The workload is "display the labels / filter by label", never "join
courses by shared tag". Containment searches (`tags @> ARRAY[...]`) are
exactly what a GIN index serves (that's the index Component C will add).
A normalized tag table would cost a join per catalog page for zero
workload benefit. The array is the Chapter-3 collection-attribute fit.

**Q: You used table inheritance. What are its real limitations?**
A: Three, all handled explicitly in 01_schema.sql: (1) PK/UNIQUE/FK
constraints are not inherited — each child declares its own via
ALTER TABLE; (2) foreign keys can't target the parent, because they
wouldn't see rows stored in children — so enrolment references
`student`, not `person`; (3) uniqueness can't span the hierarchy —
email is unique per child, not across students+instructors. In exchange
we get the polymorphic read (`SELECT * FROM person` returns both) and
one shared identity layout; ids never collide because both children
default from the same `person_id_seq`.

**Q: Is seats_taken a 3NF violation? You store a derived value.**
A: Yes, technically — and it's the one deliberate, documented exception.
It's maintained exclusively by a trigger, guarded by
`CHECK (seats_taken <= capacity)`, and it converts "a section cannot be
overbooked" from an app-rule into a physical impossibility. The pure-3NF
alternative (count on every attempt) makes the hot path a 166k-row
aggregate per enrolment. Trade made on purpose, stated in the README §2.3.

## PL/pgSQL

**Q: Why triggers for seats/audit/DAG instead of application logic?**
A: Because the invariant must hold for *every* writer: the seeds, the
definer procedures, a DBA's raw UPDATE. The demo proves the audit trigger
catches even an unscripted admin correction, and the DAG trigger refuses
a cycle inserted in front of you.

**Q: Why is fn_prereq_acyclic recursive-CTE and not a CHECK constraint?**
A: Cycles are a graph property — no SQL CHECK can express reachability.
A trigger calling a recursive closure check can, and statement-level
firing keeps it cheap (one check per INSERT statement, not per row).

**Q: Your procedures are SECURITY DEFINER. Isn't that dangerous?**
A: It's the standard pattern *if* hardened: the search_path is pinned
(`SET search_path = univ, pg_temp`) so a caller can't hijack name
resolution, PUBLIC's execute is revoked, and only `app_write` gets
EXECUTE. The payoff: app roles hold zero direct DML, so every enrolment
in the system provably passed the business rules.

## Concurrency

**Q: Name the anomaly proc_enrol prevents, precisely.**
A: Write skew on the derived occupancy — the lost-update family. Two
sessions both read seats_taken = 39 of 40, both decide "room exists",
both insert; 41 in a 40-seat room. No single statement is wrong — the
sequence is. READ COMMITTED does not detect it because no row-level
constraint exists... unless the count is *made* a row, which is exactly
why seats_taken exists.

**Q: Why FOR UPDATE instead of SERIALIZABLE?**
A: SERIALIZABLE + retry-on-40001 works, but makes every caller a retry
loop and risks spurious failures elsewhere. The section row is the single
contended resource, so one explicit row lock serializes exactly the
writers who conflict, and the loser gets a clean SECTION_FULL instead of
a retryable serialization error. Surgical vs blanket.

**Q: What if someone writes to enrolment WITHOUT calling proc_enrol?**
A: Two backstops: the seat trigger fires on any INSERT and its UPDATE
of the section row blocks on concurrent writers — the CHECK
(seats_taken <= capacity) then aborts the statement after re-reading the
committed value; and application roles have no direct DML at all, so
"someone" is limited to the owner/superuser, who is the trusted engine
room. The tests prove the invariant; the bulk seed's recomputation shows
the counter is reproducible from source data at any time.

**Q: Show me it's actually concurrent, not two sequential calls.**
A: Run tests/concurrency_test.sh (or .ps1): it creates a 1-seat section,
starts two psql sessions that both sleep until the next wall-clock
multiple of 5 seconds, and then fire proc_enrol together. Verdict
printed by the script: exactly one enrolment, seats_taken = 1, one
session refused with SECTION_FULL.

## Views & security

**Q: What's the difference between your two views, security-wise?**
A: `v_section_summary` is a regular view — runs with owner privileges,
safe because it exposes catalog data only. `v_my_enrolments` is
`security_invoker` — runs with the caller's rights so row-level security
policies apply. The trap it avoids: a naive portal view would execute as
the owner and silently leak every student's grades through RLS-bypassing
reads. That flag (PG15+) is the difference between a safe portal and a
data leak.

**Q: How does RLS know which student is asking?**
A: A per-request context: the backend does `SET app.student_id = '<id>'`
(the custom GUC), and policies compare against
`fn_current_student_id()`, which returns NULL when unset — so no context
means the policy is false — default deny. Demo §6 shows 0 rows without
context, exactly the student's 6 enrolments with it, and NULL when
asking for another student's GPA (the inner SELECT is policy-filtered).

**Q: Why are your roles NOLOGIN?**
A: For the lab: one superuser session can become any of them with
SET ROLE, which keeps the demo scriptable without password juggling.
In deployment you'd ALTER ROLE ... LOGIN and connect as them; the
privileges and policies are unchanged. One role per trust tier:
admin (BYPASSRLS), trusted backend (permissive policy + procedure
execute only), untrusted portal (RLS).

**Q: Why does grade_audit have no FK to enrolment?**
A: An audit ledger is evidence: it must survive the deletion of the row
it describes. Immutability is by construction — only the trigger writes
there, nobody else has INSERT on it.

## Data & the rebuild

**Q: How long does a clean rebuild take and what do you get?**
A: `docker compose down -v && docker compose up -d` — about a minute:
schema, logic, security, hand reference rows, then generate_series
volume: ~166,000 enrolments over ~1,200 sections, 5,047 students, 205
instructors, 120 courses, and finally the self-checking demo. The log
ends with "Demo finished" — if any rule had failed to refuse, ON_ERROR_STOP
would have aborted the rebuild instead.

**Q: Which rows are real and which are generated?**
A: Sections 1–2 of every (course, term, year) and students with
student_no starting 2024xxxx / 90000xxx are hand-written, scripted
reference rows — they're the demo's cast. Everything else is
generate_series volume. The volume deliberately draws only generated
students so the hand-cast keeps its scripted histories (convention
documented in 08's header).

**Q: Your volume students have grades without having passed
prerequisites. Inconsistent?**
A: Honest, documented bulk behavior: only the *application* path
(proc_enrol) enforces admission rules; a bulk seed bypasses procedures
by definition. Engine invariants (FK/CHECK/UNIQUE/DAG/seat counter) hold
for every writer. The alternative — running 166k enrolments through the
procedure — would make the seed about business logic instead of volume.
It's stated in both seed headers so the defense can say it first.

---

## 60-second tour script (if asked "just show us the system")

1. `SET search_path TO univ;`
2. `\d univ.enrolment` — the CHECK story (grade iff final, pass/fail
   thresholds, unique student+offering).
3. `SELECT * FROM univ.person LIMIT 6;` — inheritance, polymorphic read.
4. `SELECT univ.fn_gpa(6);` — derived value, never stored.
5. `CALL univ.proc_enrol(<fresh>, <full section>);` — SECTION_FULL.
6. Open `tests/concurrency_test.sh`, run it — the anomaly proof.
7. `SET ROLE app_read; SET app.student_id='6'; SELECT * FROM
   univ.v_my_enrolments; RESET ROLE;` — RLS in five lines.
8. Point at `docker compose logs postgres` — the whole build self-checked.
