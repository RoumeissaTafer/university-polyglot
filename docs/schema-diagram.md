# Schema diagram — Component A (schema `univ`)

## Rendered diagrams (for the report and slides)

| Diagram | File | Shows |
|---|---|---|
| **ER diagram** (crow's foot, all 10 tables with PK/FK/UK and domain comments) | [`er/component-a-er.png`](er/component-a-er.png) · [`er/component-a-er.svg`](er/component-a-er.svg) | the PostgreSQL core — print/slide ready |
| **Component B graph model** (node classes + relationship types) | [`er/component-b-graph-model.png`](er/component-b-graph-model.png) · [`er/component-b-graph-model.svg`](er/component-b-graph-model.svg) | the Neo4j property-graph metamodel |

Editable sources live next to the images (`er/*.mmd`). Regenerate either of
them with one command (Node + any local Chromium: Chrome or Edge):

```bash
# point puppeteer at your browser (once)
#   docs/er/puppeteer.local.json -> "executablePath": ".../msedge.exe or chrome.exe"
npx.cmd -y @mermaid-js/mermaid-cli -i docs/er/component-a-er.mmd -o docs/er/component-a-er.png -p docs/er/puppeteer.local.json -s 2 -b white
npx.cmd -y @mermaid-js/mermaid-cli -i docs/er/component-b-graph-model.mmd -o docs/er/component-b-graph-model.png -p docs/er/puppeteer.local.json -s 2 -b white
```

(Use `-o ...svg` without `-s` for the vector versions.)

## Mermaid ER view (renders natively on GitHub)

```mermaid
erDiagram
    DEPARTMENT ||--o{ PROGRAM : "offers"
    DEPARTMENT ||--o{ COURSE : "hosts"
    DEPARTMENT ||--o{ INSTRUCTOR : "employs"
    PROGRAM    ||--o{ STUDENT : "registers"
    COURSE     ||--o{ COURSE_OFFERING : "taught as"
    INSTRUCTOR ||--o{ COURSE_OFFERING : "teaches"
    STUDENT    ||--o{ ENROLMENT : "has"
    COURSE_OFFERING ||--o{ ENROLMENT : "fills"
    COURSE     |o--o{ PREREQUISITE : "requires (self-relationship)"
    ENROLMENT  ||--o{ GRADE_AUDIT : "audited by (no FK - ledger)"

    DEPARTMENT {
        text dept_code PK
        text dept_name UK
        text building
        text phone
        full_address office_addr "composite type column"
    }
    PROGRAM {
        text program_code PK
        text title UK
        text level "LICENCE|MASTER|PHD"
        text dept_code FK
        smallint ects_total "120..360"
    }
    PERSON {
        bigint person_id PK "shared sequence"
        text full_name
        text email
        full_address home_addr "composite type column"
    }
    STUDENT {
        bigint person_id PK "INHERITS person"
        text student_no UK "^[0-9]{6,10}$"
        text program_code FK
        smallint cohort_year
        text status "ACTIVE|GRADUATED|SUSPENDED|WITHDRAWN"
    }
    INSTRUCTOR {
        bigint person_id PK "INHERITS person"
        text staff_no UK
        text rank
        text dept_code FK
        text office_hours "ARRAY - collection column"
    }
    COURSE {
        text course_code PK
        text title UK
        text dept_code FK
        smallint credits "1..12 ECTS"
        smallint study_year "1..5"
        text tags "ARRAY - GIN target for Component C"
    }
    PREREQUISITE {
        text course_code PK_fk "the course"
        text requires PK_fk "must be passed first"
        numeric min_grade "default 10"
    }
    COURSE_OFFERING {
        bigint offering_id PK
        text course_code FK
        text term "FALL|SPRING"
        smallint acad_year
        smallint section_no
        bigint instructor_id FK
        smallint capacity
        smallint seats_taken "trigger-maintained, CHECK <= capacity"
    }
    ENROLMENT {
        bigint enrolment_id PK
        bigint student_id FK
        bigint offering_id FK
        text status "ENROLLED|COMPLETED|FAILED|DROPPED"
        numeric grade "0..20, iff final state"
        date registered_on
        date completed_on
    }
    GRADE_AUDIT {
        bigint audit_id PK
        bigint enrolment_id "no FK - survives deletes"
        numeric old_grade
        numeric new_grade
        text changed_by "app.actor or session user"
    }
```

## The inheritance edge (not an FK — a PostgreSQL `INHERITS`)

```
        ┌────────────────────────────┐
        │ person                     │  parent: shared identity attributes
        │  person_id (shared sequence)│  (holds no rows directly)
        │  full_name, email,         │
        │  home_addr :: full_address  │
        └──────────┬─────────────────┘
          INHERITS │        INHERITS
       ┌───────────┴────┐  ┌───────┴────────────┐
       │ student        │  │ instructor         │
       │ + student_no   │  │ + staff_no, rank   │
       │ + program FK   │  │ + office_hours[]   │
       │ + cohort,      │  │ + dept FK, salary  │
       │   status       │  │                    │
       └────────────────┘  └────────────────────┘
```

Reading the parent is polymorphic (`SELECT * FROM univ.person` returns both
children); writing targets the concrete child. Caveats handled explicitly:
PRIMARY KEY / UNIQUE / FK constraints are **not inherited** in PostgreSQL, so
each child declares its own, and foreign keys reference the concrete child
table (`enrolment.student_id → student`, not `person`).
