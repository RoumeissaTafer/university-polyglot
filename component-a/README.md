# Component A — the PostgreSQL object-relational core

**Domain: university records.** Departments, degree programs, instructors,
students, a course catalog with prerequisites, term offerings (sections),
enrolments and grades. Everything lives in one schema: **`univ`**.

This document explains every design decision — it is written to be defensible
out loud, and it doubles as source material for the group's written report.
A shorter "how do I run this" guide is in the repository root `README.md`.

---

## 1. Requirements mapping (the graded checklist)

| Brief requirement | Where it lives | Proof |
|---|---|---|
| ≥ 6 tables in 3NF with PK, FK, meaningful CHECK/UNIQUE | `01_schema.sql` — **10 tables** | `\d` any table; every FK/CHECK below |
| ≥ 1 composite type | `univ.full_address` — columns on `person` (both children) and `department` | demo §0: `(home_addr).city` |
| ≥ 1 array/collection column | `course.tags text[]`, `instructor.office_hours text[]` | demo §0: `unnest(tags)` |
| inheritance **or** a reasoned exclusion | `person` → `student` / `instructor` via `INHERITS` | demo §0: polymorphic `SELECT * FROM person` |
| ≥ 2 functions doing real work | 5: `fn_gpa`, `fn_prereqs_met`, `fn_transcript`, `fn_prereq_acyclic`, `fn_current_student_id` | demo §1 |
| ≥ 1 trigger doing real work | 3: `trg_adjust_seats` (derived value), `trg_grade_audit` (auditing), `trg_assert_prereq_dag` (validation) | demo §2–4, test script |
| ≥ 1 procedure doing real work | 3: `proc_enrol`, `proc_submit_grade`, `proc_withdraw` | demo §2–4 |
| one **transaction-safe** critical operation, anomaly named | `proc_enrol` — `SELECT … FOR UPDATE` on the section row | `tests/concurrency_test.sh` → PASS |
| ≥ 1 view | 2: `v_section_summary`, `v_my_enrolments` (`security_invoker`) | demo §2/§6 |
| ≥ 1 materialized view | `mv_course_stats` + `proc_refresh_course_stats()` (CONCURRENTLY) | demo §5 |
| ≥ 3 roles, GRANT/REVOKE | `univ_admin` (BYPASSRLS), `app_write`, `app_read` — all NOLOGIN | `06_security.sql`, demo §6 |
| row-level security on ≥ 1 table | RLS on **both** personal tables: `student`, `enrolment`; 4 policies | demo §6: default-deny → context |
| realistic data volume | `08_seed_volume.sql` — **~163,000 enrolments**, `generate_series` | counts below |

Verified end-to-end: a clean `docker compose down -v && docker compose up -d`
rebuilds everything and the built-in demo **self-checks** every rule (a rule
that fails to refuse aborts the rebuild — ON_ERROR_STOP plus the re-RAISE
pattern in `09_demo.sql`).

Measured after the last clean rebuild:

```
enrolment       162,871 rows (~12 MB heap) 32,718 ENROLLED / 101,264 COMPLETED / 28,889 FAILED
course_offering   1,212 rows            seats_taken > capacity : 0 rows (invariant holds)
student           5,047 rows            instructor 205 · course 120 · prerequisite 112
```

---

## 2. The schema and why it is shaped this way

### 2.1 Tables (10) and the entity/event split

```
lookup/reference : department, program, course, prerequisite
entities          : person (parent), student, instructor
events/facts      : course_offering, enrolment          <- the hot tables
evidence          : grade_audit                        <- the audit ledger
```

The brief's realism rule — *many events referencing few entities* — is
followed literally: 5k students and 205 instructors generate 1.2k sections
and 163k enrolments. `enrolment` is the table Component C tunes.

### 2.2 3NF, stated precisely

Every non-key attribute of every table depends on **the key, the whole key,
and nothing but the key**:

- A student row stores `program_code`, never the program's title or ECTS —
  program facts live once, in `program`.
- A course row stores `dept_code`, never the department name.
- An enrolment row stores exactly the student, the section, the status, the
  grade and two dates. **Nothing derived is stored in it** — there is no GPA
  column, no "credits earned" column; those are computed (`fn_gpa`) or cached
  where aggregation is expensive (`mv_course_stats`).
- Grades are out of 20 (Algerian convention, pass mark 10) and the table
  enforces the semantics with CHECKs, not comments:

```sql
CHECK ((grade IS NOT NULL) = (status IN ('COMPLETED','FAILED'))),  -- finals carry a grade
CHECK (status <> 'COMPLETED' OR grade >= 10),   -- completed == passed
CHECK (status <> 'FAILED'    OR grade < 10),    -- failed  == below pass mark
CHECK (completed_on IS NULL OR completed_on >= registered_on)
UNIQUE (student_id, offering_id)                -- no double enrolment
```

### 2.3 The one deliberate denormalization — and its defense

`course_offering.seats_taken` is a derived value (a `COUNT` over enrolments),
so storing it is technically a 3NF deviation. We keep it anyway, for three
reasons that make it *controlled*, not sloppy:

1. **It is not maintained by humans or app code** — only by the
   `trg_adjust_seats` trigger, on every INSERT/UPDATE/DELETE path.
2. **It is guarded by the engine**: `CHECK (seats_taken BETWEEN 0 AND
   capacity)`. This turns the business rule "a section cannot be
   overbooked" into a *physical impossibility*, even under concurrent
   writes (the CHECK is revalidated after the trigger's row-lock wait —
   see §5).
3. **It makes the critical operation cheap and explainable**: capacity is
   one row read, not a 163k-row aggregate per enrolment.

If challenged in the defense: the alternative is counting enrolments on
every enrol attempt; the counter is the standard trade, and the audit
trigger + CHECK make it self-repairing in spirit (the volume seed even
recomputes it in one pass after its bulk load — `08_seed_volume.sql`).

### 2.4 Foreign keys, and where they point in an inheritance tree

`enrolment.student_id REFERENCES univ.student(person_id)` — the concrete
**child**, not the parent: PostgreSQL FKs do not "see" rows stored in
children of the target table, so pointing at `person` would not constrain
anything. Same for `course_offering.instructor_id → instructor`.

`grade_audit.enrolment_id` has **no FK at all** — deliberate: an audit
ledger is evidence and must survive the deletion of the row it describes.
It is written by exactly one writer (`trg_grade_audit`).

### 2.5 Meaningful constraints (the grader's "meaningful CHECK / UNIQUE")

Beyond the grade semantics above:

- `student.student_no ~ '^[0-9]{6,10}$'`, `course.course_code ~ '^[A-Z]{3,4}[0-9]{3,4}$'`,
  `instructor.staff_no ~ '^STF[0-9]{3,6}$'` — identity formats are validated,
  not free text.
- `person.email` — RFC-ish regex CHECK; note it can't express "unique across
  the whole hierarchy" (see inheritance caveats §3.3).
- `course.credits BETWEEN 1 AND 12` (ECTS), `program.ects_total BETWEEN 120
  AND 360` (licence 180 / master 120 / PhD 180).
- `prerequisite`: `CHECK (course_code <> requires)` (no trivial self-loop)
  plus the `trg_assert_prereq_dag` trigger (§4.2) — together the table is a
  verified DAG.
- `course_offering`: `UNIQUE (course_code, term, acad_year, section_no)`
  (a section is identified by course+term+year+number),
  `CHECK (seats_taken BETWEEN 0 AND capacity)`.
- `course.title UNIQUE` — one course title per catalog, department
  ownership via `dept_code`.

---

## 3. The object-relational features (Chapter 3), placed where they fit

### 3.1 Composite type `univ.full_address`

A street address is *one structured attribute*, used by two different
entities (persons, departments). Relationally you would either inline five
repeated columns in every table or build an ADDRESS table nobody would ever
query standalone. The composite type is the honest middle: one column,
dot-accessed (`(home_addr).city`), and freely usable in `SELECT`s and
functions.

Engine caveat we handle explicitly: composite types in PostgreSQL **cannot
declare attribute constraints** (no NOT NULL inside `CREATE TYPE … AS`), so
structural rules live as table-level CHECKs:

```sql
CHECK (home_addr IS NULL
       OR ((home_addr).line1 IS NOT NULL AND (home_addr).city IS NOT NULL
           AND (home_addr).country IS NOT NULL))
```

### 3.2 Array columns

- `course.tags text[]` — catalogue keywords. Genuinely multi-valued; we never
  need relational access to the *set itself*, only containment searches
  (`tags @> ARRAY['databases']`) — exactly what a GIN index serves. This is
  the column Component C's mandatory GIN index targets.
- `instructor.office_hours text[]` — weekly availability slots; read-only
  display data surfaced through `v_section_summary`.

Why not a normalized TAGS table? Because the workload is "show the labels /
filter by label", never "join courses by shared tag membership". The array
avoids a join table and an extra join per catalog page — the classic
collection-valued-attribute fit from Chapter 3.

### 3.3 Table inheritance: `person` → `student` / `instructor`

Students and instructors *are* people: same identity attributes
(`full_name`, `email`, `home_addr`), different extensions. PostgreSQL table
inheritance expresses exactly this, and `SELECT * FROM univ.person` gives a
polymorphic read of the whole university population (demo §0 shows students
and instructors interleaved; `SELECT … FROM ONLY univ.person` shows the
parent itself stores nothing).

**The caveats, handled and sayable in the defense:**

| Caveat | How we handle it |
|---|---|
| PK/UNIQUE/FK constraints are **not inherited** | Each child declares its own: `student_pkey`, `student_no_key`, etc. (`ALTER TABLE … ADD CONSTRAINT`) |
| FKs don't see rows stored in children | All FKs target the concrete child (`student`, `instructor`), never `person` |
| IDs must not collide across the hierarchy | One shared sequence `person_id_seq` defaults both children |
| No cross-hierarchy unique email | Documented limitation (would need an exclusion trick); uniqueness is per-child |

A *reasonable* alternative was a shared PERSON table + two FKs, but that
forces a join for every polymorphic read and leaves orphan persons when
children are deleted. Given the course brief explicitly rewards using the
OR feature where it fits, the hierarchy is the better teaching answer here.

---

## 4. PL/pgSQL logic — every object and its job

### 4.1 Functions (`02_functions.sql`)

| Function | Kind | Why it exists |
|---|---|---|
| `fn_current_student_id()` | security helper | Reads the per-request context `SET app.student_id = '<id>'`; NULL when unset → RLS policies default-deny. One function, used by both policies and the portal view — single point of truth for "who is asking". |
| `fn_gpa(student)` | derived value | Credit-weighted average over graded enrolments. **Never stored** — a stored GPA would be a transitive dependency and instantly stale. `round(sum(credits·grade)/sum(credits), 2)`, NULL for fresh students. |
| `fn_prereqs_met(student, course)` | validation | Double `NOT EXISTS`: no prerequisite row is unsatisfied. Backs `proc_enrol`; callable standalone by the backend. |
| `fn_transcript(student)` | set-returning | The whole formatted transcript, ordered. A parameterized query masquerading as a function — what a portal endpoint actually calls. |
| `fn_prereq_acyclic()` | validation | Recursive-CTE reachability: a cycle through edge A→B exists iff B reaches A. Powers the DAG trigger below. |

Note the `fn_gpa`/RLS interaction: the function is **SECURITY INVOKER**
(default), so called as `app_read` its inner SELECT is policy-filtered — a
student can compute *their own* GPA, and asking for someone else's yields
NULL, not data (demo §6 shows both).

### 4.2 Triggers (`03_triggers.sql`) — the engine-side invariants

The point of doing this with triggers: the invariant must hold **no matter
who writes** — the reference seed, the volume seed, the SECURITY DEFINER
procedures, or a DBA in psql.

1. **`trg_adjust_seats`** (row-level, INSERT/UPDATE/DELETE on enrolment) —
   keeps `course_offering.seats_taken` equal to the count of ENROLLED rows
   in that section. Its UPDATE side handles both directions (enrol → seat
   taken; COMPLETED/DROPPED → seat freed). This is the "derived values"
   requirement and the physical backstop of the concurrency story.
2. **`trg_grade_audit`** (row-level, `AFTER UPDATE OF grade, status`) —
   every grade/status change lands in `grade_audit` with before/after
   values and **who** did it: the application actor context (`app.actor`)
   if set, else the session user. The `IS DISTINCT FROM` guard skips
   no-op updates. The demo shows it catching all three writers: the
   procedure, the withdraw procedure, and a raw admin `UPDATE`.
3. **`trg_assert_prereq_dag`** (statement-level, on prerequisite) —
   refuses any write that closes a prerequisite cycle. The prerequisite
   table is Component B's Neo4j import; a cycle would corrupt every path
   query and make "prerequisites satisfied" undecidable. Statement-level
   because the check is over the whole edge set and the bulk is one
   statement.

### 4.3 Procedures (`04_procedures.sql`) — the only write doors

All three are **SECURITY DEFINER with a pinned `search_path`** (`univ,
pg_temp`). That combination is deliberate: application roles hold *no*
direct DML on the personal tables — only `EXECUTE` — so every enrolment,
grade and withdrawal in the system passed through code that enforces the
rules. The pinned search_path is the standard hardening against
search-path hijacking of definer functions.

- **`proc_enrol(student, offering)`** — see §5, the graded centerpiece.
- **`proc_submit_grade(instructor, enrolment, grade)`** — enforces grading
  rights: the caller must be the *section's own instructor* (a colleague
  with a valid instructor id is refused — demo §4), the row must be
  ENROLLED, the grade in 0..20; then it finalizes, deriving
  COMPLETED/FAILED from the grade (mirroring the CHECK semantics), sets
  `completed_on`, and lets the two triggers do the auditing and the seat
  release. Locks the enrolment row (`FOR UPDATE OF e`) so two concurrent
  graders cannot interleave.
- **`proc_withdraw(student, enrolment)`** — only the owning student's row,
  only while ENROLLED. The triggers free the seat and write the audit
  evidence.

---

## 5. The critical operation and the anomaly it prevents

**Operation:** enrolling a student into a section — a capacity-bounded
booking, the brief's "booking/stock decrement" class.

**The anomaly, named:** *write skew* (a lost-update classmate) on the
derived occupancy. At READ COMMITTED:

```
T1: read seats_taken = 39 (capacity 40)  -> decides OK
T2: read seats_taken = 39                 -> decides OK   (T1 hasn't committed)
T1: INSERT enrolment; COMMIT
T2: INSERT enrolment; COMMIT             -> 41 students in a 40-seat room
```

No single statement is wrong; the *sequence* is. PostgreSQL would not detect
it — there is no constraint on "count of rows" — unless the count is made a
row somewhere. That's the deep reason `seats_taken` exists (§2.3).

**The fix, and its two layers:**

1. **`SELECT … FOR UPDATE` on the section row, taken before any decision
   that reads shared state** (`proc_enrol`, step 2 — the commented
   "concurrency-critical line"). Concurrent enrollers of the same section
   serialize on that row lock; the loser re-reads the *committed* counter
   after the winner commits and gets a clean `SECTION_FULL` exception. This
   also closes the duplicate-enrolment race for the same section, for free.
2. **The trigger + CHECK backstop.** Even a writer that bypasses the
   procedure entirely still fires `trg_adjust_seats`; its UPDATE of the
   section row blocks on the winner's lock, re-reads the committed value,
   and the `CHECK (seats_taken <= capacity)` aborts the statement.
   Overbooking is *physically impossible*, from any code path.

**The alternative we did not choose:** SERIALIZABLE isolation + retry on
SQLSTATE 40001. It works, but every caller becomes a retry loop, and it
risks serialization failures leaking into unrelated workloads. One row lock
on the *single contended resource* (the section) is the surgical fix; say
that sentence in the defense.

**The proof:** `tests/concurrency_test.sh` (and its Windows twin
`concurrency_test.ps1`) builds a 1-seat section, launches two psql sessions
synchronized to wake at the same wall-clock tick, and asserts:
exactly 1 enrolment landed, `seats_taken = 1`, exactly one session got
`SECTION_FULL`. Verified PASS with genuinely overlapping sessions.

---

## 6. Views and the materialized view

Three read models with three different security postures — the reasoning is
the deliverable:

| Object | Mode | Why |
|---|---|---|
| `v_section_summary` | regular view (owner privileges) | Catalog data only: titles, rooms, instructors, seats. No personal rows, so owner-privileged execution is *safe* and app roles need no grants on the base tables. |
| `v_my_enrolments` | `security_invoker = true` (PG15+) | Student portal: personal rows. It MUST run with the caller's rights so RLS policies apply. It filters on the request context (`fn_current_student_id()`), and the base-table RLS still double-guards it. |
| `mv_course_stats` | materialized view | Per-course aggregates over 163k enrolments: expensive to compute per request, fine to serve slightly stale. `proc_refresh_course_stats()` refreshes **CONCURRENTLY** (readers never blocked; requires the unique index we create). |

The trap this section exists to demonstrate: **a naive view would have
bypassed RLS** (pre-15 views run with the owner's rights, and the owner
bypasses RLS). The security_invoker flag is the difference between the
portal being safe and it silently leaking every student's grades — a
sentence worth saying out loud.

---

## 7. The security model

### 7.1 Three roles, one direction of trust

```
univ_admin   NOLOGIN, BYPASSRLS   ops/migrations/audits — full control
app_write    NOLOGIN              trusted backend — reads + EXECUTE procedures only
app_read     NOLOGIN              student portal — read-only, RLS-filtered
```

The application roles are NOLOGIN because the demo drives them with
`SET ROLE` from the superuser session (the lab-friendly equivalent of
connecting as them; a deployment would add LOGIN passwords — one sentence in
`06_security.sql` says so).

### 7.2 Privileges — least privilege, default deny

- `PUBLIC` gets nothing: `REVOKE ALL ON DATABASE advdb FROM PUBLIC`,
  `REVOKE CREATE ON SCHEMA public FROM PUBLIC`,
  `REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA univ FROM PUBLIC` (functions
  are PUBLIC-executable by default — that revoke is what makes the
  procedures the only write doors).
- `app_read`: SELECT on catalog tables; SELECT on `student`/`enrolment`
  (RLS-filtered — the grant alone shows you nothing); SELECT on the views
  and the matview; EXECUTE on `fn_gpa`, `fn_transcript`,
  `fn_current_student_id` — and deliberately **not** `fn_prereqs_met`, which
  reads other students' enrolments internally.
- `app_write`: SELECT everywhere it needs, EXECUTE on the three procedures
  + the refresh procedure. **No direct DML anywhere** — enrol/grade/withdraw
  only through the rule-enforcing definer procedures.
- `univ_admin`: everything + BYPASSRLS.

### 7.3 Row-level security — the personal tables

RLS on **both** `student` and `enrolment`, four policies:

```
pol_student_self     SELECT TO app_read  USING (person_id  = fn_current_student_id())
pol_enrolment_self   SELECT TO app_read  USING (student_id = fn_current_student_id())
pol_student_backend  ALL    TO app_write USING (true) WITH CHECK (true)
pol_enrolment_backend ALL   TO app_write USING (true) WITH CHECK (true)
```

The pattern: the application sets a per-request context
(`SET app.student_id = '<id>'`), and the *database* decides which rows that
request may see. No context → NULL → policy false → **zero rows, default
deny** (demo §6 shows 0 → 1). The backend tier is trusted with a permissive
policy; the portal tier is not trusted with anything.

The table owner (and superusers) bypass RLS — deliberate, and worth
explaining rather than hiding: the owner is the trusted engine room (seed
scripts, definer procedures, the owner-privileged catalog view). `FORCE`
would add owner policies without adding safety for the roles that matter.

**Defense one-liner:** the application cannot leak rows it cannot see, and
it cannot write rows it has no grant for — both guarantees come from the
engine, not from app code.

---

## 8. Seeding strategy — reference rows + volume, without lying

`07_seed_reference.sql` (hand-written, readable) and
`08_seed_volume.sql` (generate_series volume) cooperate through two
conventions:

1. **Sections 1–2 of any (course, term, year) are hand data; 3+ are
   generated.** This makes the two seeds physically unable to collide on
   the UNIQUE constraint, and lets the demo's target section
   (INFO2001 FALL 2026, 36/40 seats) stay deterministic.
2. **The volume draws only generated students** (`student_no LIKE '0%'`).
   The 47 hand-written students keep exactly the histories written for
   them, so the demo's expectations are deterministic no matter how the
   random volume lands. (Learned the hard way: an earlier version drew
   hand students too, and Amine randomly "passed" INFO2001 in a past
   section, correctly refusing the demo's enrolment — the convention is
   the fix.)

Two honesty notes, both worth saying in the defense:

- Bulk seeds bypass the *procedures'* admission rules by definition — only
  the application path enforces prerequisites/retakes. **Engine** invariants
  (FK/CHECK/UNIQUE, the DAG, seat counter recomputation) hold for every
  writer; the recompute pass after the bulk insert is in `08` in plain SQL.
- During the 163k-row load the per-row seat trigger is disabled
  (`ALTER TABLE … DISABLE TRIGGER USER`) and counters recomputed in one
  UPDATE — firing a per-row trigger 163k times against the same few
  section rows would spend minutes on lock contention nobody competes for.
  FK triggers (internal, not USER) stay on, so referential integrity is
  never disabled. (Also in `08`, with comments.)

Volume realism: past terms get 78% COMPLETED (grade 10..19.99) / 22%
FAILED (4..9.99) via an independent coin column; the current FALL 2026 term
is ENROLLED-only; `registered_on`/`completed_on` are derived from each
section's term. Two subtle bugs were caught by checking counts after
rebuilds and are documented in the SQL comments as teaching notes:
the hoisted non-correlated LATERAL (one draw per section instead of per
row) and the rank/value coupling (FAILED collapsed to 0.5% when the pass
coin shared the ranking column).

---

## 9. File-by-file walkthrough

| File | What it does | Watch for |
|---|---|---|
| `01_schema.sql` | Drops/recreates schema `univ`; the composite type; 10 tables with all PK/FK/CHECK/UNIQUE. Ends with the **index policy note**: no secondary indexes on purpose — Component C's "before" depends on it. | `INHERITS` + per-child constraint `ALTER`s |
| `02_functions.sql` | 5 functions: context reader, GPA, prereq check, transcript, DAG detector. All SECURITY INVOKER (default) so RLS follows the caller. | recursive CTE in `fn_prereq_acyclic` |
| `03_triggers.sql` | Seat counter, grade audit, DAG guard — the three engine-side invariants. | `FOR EACH STATEMENT` on the DAG guard |
| `04_procedures.sql` | The three write doors, `SECURITY DEFINER SET search_path`. The file header is the full concurrency argument — read it before the defense. | step numbering inside `proc_enrol` |
| `05_views.sql` | Catalog view (owner privileges), portal view (`security_invoker`), matview + unique index + CONCURRENT refresh procedure. | `WITH (security_invoker = true)` |
| `06_security.sql` | Roles (guarded CREATEs), default-deny revokes, grant matrix, RLS + 4 policies. | the three-layer trust story |
| `07_seed_reference.sql` | Hand rows: 6 depts, 6 programs, 5 instructors, 15 courses, 13 prereq edges, 12 sections, 12 students with scripted histories + 35 filler students to seat the demo section at 36/40. | every demo expectation is planted here |
| `08_seed_volume.sql` | 105 courses + prerequisite ladders, 200 instructors, 5,000 students, 1,200 offerings, ~163k enrolments; recomputes seats; ANALYZE; first matview REFRESH. | the two teaching-note comments |
| `09_demo.sql` | The guided tour: OR features → functions → the enrolment + all five rejections → grading + audit → views → RLS. Runs in `BEGIN … ROLLBACK` so it is infinitely re-runnable; expected failures are caught by inner `EXCEPTION` blocks that **re-raise if the engine did not refuse** (self-checking). | the DO-block pattern |
| `tests/concurrency_test.*` | The parallel-session proof (sh for the lab, ps1 for Windows). | the synchronized wake-up trick |

---

## 10. Rebuild & operate (cheat sheet)

```bash
docker compose down -v && docker compose up -d     # clean rebuild (marker flow)
docker compose logs -f postgres                   # watch init + demo
docker compose exec postgres psql -U student -d advdb

# inside psql:
SET search_path TO univ;
\d enrolment                                      -- the constraint story
SELECT * FROM v_section_summary WHERE course_code = 'INFO2001';
SELECT * FROM fn_transcript(6);                   -- Amine
SET ROLE app_read; SET app.student_id = '6';
SELECT * FROM v_my_enrolments;                    -- exactly his 6 rows
RESET app.student_id; RESET ROLE;
```

## 11. What Component C inherited (now measured)

- No secondary indexes on `enrolment` (only PK + the UNIQUE). That was
  deliberate: it gave Component C a real "before" state to measure.
- The GIN index on `course.tags` did not exist in the core; Component C
  created it and reported the honest planner result on a 120-row catalogue.
- `ANALYZE` after the bulk load keeps plans stable, so the EXPLAIN captures
  are honest.
- The write-cost question (indexes vs insert speed) was measurable as-is;
  Component C measured +4.47 µs per enrolment and 1.8 MB of storage. The
  full numbers are in `component-c/results.md`.
