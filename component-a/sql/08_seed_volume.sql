-- ============================================================================
-- Component A · 08_seed_volume.sql — realistic volume via generate_series
--
-- Realism rule (from the brief): many EVENTS referencing few ENTITIES.
--   lookup   : departments 6, programs 6, courses 120 (15 hand + 105 gen)
--   entities : instructors 205, students ~5,000
--   events   : offerings 1,212, enrolments ~165,000  <- the volume Component C
--                                                          will tune against
--
-- CONVENTION (keeps the two seeds compatible): the volume draws reference
-- ONLY the generated students (student_no LIKE '0%'). The 47 hand-written
-- students (nos 2024xxxx / 90000xxx) keep exactly the histories written for
-- them in 07, so the scripted demo in 09 has deterministic expectations
-- no matter how the random volume lands.
--
-- Two honest engineering notes (say them in the defense):
--   1. Bulk loads bypass business procedures (proc_enrol's admission rules)
--      but never bypass ENGINE invariants — FK/CHECK/UNIQUE all stay on.
--      We also disable only the USER triggers during the big insert and
--      recompute the seat counters afterwards: firing a per-row counter
--      trigger 165k times against the same few section rows would burn
--      minutes contending for row locks nobody is fighting us for.
--   2. Counts vary a little run-to-run (random()); that is fine — the
--      minimum "the index actually hurts" bar of ~100k rows is comfortably
--      cleared either way.
-- ============================================================================

BEGIN;

\echo [08] generating 105 extra courses ...

-- ----------------------------------------------------------------------------
-- 105 generated courses across the 6 departments (codes 5xxx series so they
-- can never collide with the hand-written 1xxx-3xxx codes)
-- ----------------------------------------------------------------------------
INSERT INTO univ.course (course_code, title, dept_code, credits, study_year, tags)
SELECT dept || (5000 + g)::text,
       major || ' — Module ' || (5000 + g)::text,
       dept,
       (2 + g % 5)::smallint,
       (1 + g % 5)::smallint,
       ARRAY[pool[1 + g % 12], pool[1 + (g + 5) % 12]]      -- 2 distinct tags
FROM generate_series(1, 105) g
CROSS JOIN LATERAL (
    SELECT (ARRAY['INFO','MATH','PHYS','ELEC','ECON','BIOL'])[1 + ((g - 1) % 6)] AS dept,
           (ARRAY['Informatique','Mathématiques','Physique','Électronique',
                  'Économie','Biologie'])[1 + ((g - 1) % 6)]       AS major,
           (ARRAY['core','elective','lab','project','seminar','statistics',
                  'systems','ai','data','algorithms','web','security']) AS pool
) pick;

\echo [08] generating the prerequisite chains (same-dept ladders) ...

-- ----------------------------------------------------------------------------
-- One ladder per department: course g requires course g-6 (g-6 is the
-- previous generated course of the SAME department). Indices strictly
-- decrease, so the graph is acyclic by construction — and the
-- trg_assert_prereq_dag trigger verifies it anyway.
-- ----------------------------------------------------------------------------
INSERT INTO univ.prerequisite (course_code, requires, min_grade)
SELECT dept || (5000 + g)::text,
       dept || (5000 + g - 6)::text,
       CASE WHEN g % 9 = 0 THEN 12 ELSE 10 END
FROM generate_series(7, 105) g
CROSS JOIN LATERAL (
    SELECT (ARRAY['INFO','MATH','PHYS','ELEC','ECON','BIOL'])[1 + ((g - 1) % 6)] AS dept
) pick;

\echo [08] generating 200 extra instructors ...

INSERT INTO univ.instructor
    (full_name, email, home_addr, staff_no, rank, dept_code, monthly_salary, office_hours)
SELECT first_names[1 + g % 20] || ' ' || last_names[1 + g % 25],
       'staff.' || g || '@univ-c2.dz',
       CASE WHEN g % 7 = 0
            THEN ROW('Rue ' || g, NULL, 'Constantine', '25000', 'Algérie')::univ.full_address
            ELSE NULL END,
       'STF' || lpad((100 + g)::text, 5, '0'),
       (ARRAY['ASSISTANT','LECTURER','PROFESSOR'])[1 + g % 3],
       (ARRAY['INFO','MATH','PHYS','ELEC','ECON','BIOL'])[1 + g % 6],
       round((110000 + (g % 7) * 9000)::numeric, 2),
       CASE WHEN g % 5 = 0 THEN ARRAY[]::text[]
            ELSE ARRAY['Mon 10:00-12:00','Thu 14:00-16:00'] END
FROM generate_series(1, 200) g
CROSS JOIN LATERAL (
    SELECT (ARRAY['Mohamed','Amine','Sara','Yacine','Nour','Farid','Imene',
                   'Walid','Khadidja','Omar','Lydia','Reda','Salima','Hakim',
                   'Meriem','Tarek','Zineb','Ali','Hafsa','Nabil']) AS first_names,
           (ARRAY['Benali','Cherif','Dahmani','Ferhat','Guettaf','Hamlaoui',
                  'Ikhlef','Jebbar','Kessai','Lounis','Maachi','Nait',
                  'Ould-Ali','Rahmani','Saadi','Taleb','Yahia','Zerrouki',
                  'Boumediene','Chibane','Djemai','Fellahi','Guerbi','Haddad',
                  'Mekki']) AS last_names
) names;

\echo [08] generating 5,000 extra students ...

INSERT INTO univ.student
    (full_name, email, home_addr, student_no, program_code, cohort_year, status)
SELECT first_names[1 + g % 20] || ' ' || last_names[1 + g % 25],
       'etud.' || g || '@univ-c2.dz',
       CASE WHEN g % 11 = 0
            THEN ROW('Cité ' || (100 + g % 40), NULL, 'Constantine',
                     '25000', 'Algérie')::univ.full_address
            ELSE NULL END,
       lpad(g::text, 8, '0'),
       (ARRAY['INFOL','INFOM','MATHL','MATHM','PHYL','INFOD'])[1 + g % 6],
       (2020 + g % 7)::smallint,
       CASE WHEN g % 500  = 0 THEN 'SUSPENDED'
            WHEN g % 2500 = 0 THEN 'GRADUATED'
            ELSE 'ACTIVE' END
FROM generate_series(1, 5000) g
CROSS JOIN LATERAL (
    SELECT (ARRAY['Mohamed','Amine','Sara','Yacine','Nour','Farid','Imene',
                   'Walid','Khadidja','Omar','Lydia','Reda','Salima','Hakim',
                   'Meriem','Tarek','Zineb','Ali','Hafsa','Nabil']) AS first_names,
           (ARRAY['Benali','Cherif','Dahmani','Ferhat','Guettaf','Hamlaoui',
                  'Ikhlef','Jebbar','Kessai','Lounis','Maachi','Nait',
                  'Ould-Ali','Rahmani','Saadi','Taleb','Yahia','Zerrouki',
                  'Boumediene','Chibane','Djemai','Fellahi','Guerbi','Haddad',
                   'Mekki']) AS last_names
) names;

\echo [08] generating 1,200 term offerings (sections 3-4 of every course) ...

-- Every course (hand + generated) is offered in 5 term-years, two sections
-- each. Convention: sections 1-2 are hand data, 3+ are generated — no
-- UNIQUE (course, term, year, section) collisions possible.
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
SELECT c.course_code, ty.term, ty.acad_year, sec.s,
       (SELECT i.person_id
        FROM univ.instructor i
        ORDER BY i.person_id
        OFFSET (c.rn * 5 + sec.s * 97) % 205
        LIMIT 1),
       'Amphi ' || (1 + c.rn % 12),
       (60 + (c.rn * 7 + sec.s * 13) % 240)::smallint
FROM (SELECT course_code,
             row_number() OVER (ORDER BY course_code) - 1 AS rn
      FROM univ.course) c
CROSS JOIN (VALUES ('FALL',   2024),
                   ('SPRING', 2025),
                   ('FALL',   2025),
                   ('SPRING', 2026),
                   ('FALL',   2026)) AS ty(term, acad_year)
CROSS JOIN (VALUES (3), (4)) AS sec(s);

\echo [08] generating ~165,000 enrolments (this is the biggest step) ...

-- ----------------------------------------------------------------------------
-- Enrolments: for every generated offering, enrol a random 55-100% of its
-- capacity, drawn WITHOUT repetition from the active students.
--
--   active_students : numbered so "give me rid #k" is a PK lookup
--   seat_pool       : 320 random draws per offering (>> max capacity 299)
--   DISTINCT ON     : deduplicate repeated draws
--   row_number      : take only the first `seats` distinct picks
--
-- Term-aware realism:
--   (FALL/SPRING before autumn 2026) -> term is over: 78% COMPLETED with a
--       grade 10..20, 22% FAILED with a grade 4..9.99 (mirrors the CHECKs)
--   (FALL 2026)                      -> term in progress: ENROLLED, no grade
-- ----------------------------------------------------------------------------

CREATE TEMP TABLE active_students AS
SELECT person_id, row_number() OVER (ORDER BY person_id) AS rid
FROM univ.student
WHERE status = 'ACTIVE'
  AND student_no LIKE '0%';     -- generated students only (see header note)
ALTER TABLE active_students ADD PRIMARY KEY (rid);

CREATE TEMP TABLE offering_fill AS
SELECT o.offering_id,
       o.capacity,
       (o.acad_year < 2026
        OR (o.acad_year = 2026 AND o.term = 'SPRING')) AS is_past,
       greatest(1, floor(o.capacity * (0.55 + 0.45 * random())))::int AS seats
FROM univ.course_offering o
WHERE o.section_no >= 3;          -- hand sections keep their hand rosters

-- per-row counter updates are pointless work in a single-session bulk load
ALTER TABLE univ.enrolment DISABLE TRIGGER USER;

CREATE TEMP TABLE seat_pool AS
-- Both random draws live in the TARGET LIST on purpose: volatile
-- target-list expressions are evaluated once per emitted row.
--  * rid       : which student this draw picks
--  * r         : ranking key (which draws become actual seats)
--  * pass_coin : pass/fail coin, INDEPENDENT of r (see note below)
-- (An earlier draft drew rid inside a non-correlated LATERAL — the planner
--  hoisted that and evaluated it once per offering, giving every row of a
--  section the same student.)
SELECT f.offering_id,
       (1 + floor(random() * tc.n))::int AS rid,
       random() AS r,
       random() AS pass_coin
FROM offering_fill f
CROSS JOIN generate_series(1, 320) d
CROSS JOIN (SELECT count(*)::int AS n FROM active_students) tc;

INSERT INTO univ.enrolment
    (student_id, offering_id, status, grade, registered_on, completed_on)
SELECT s.person_id,
       p.offering_id,
       -- pass_coin, NOT r, decides the outcome: rows surviving `rn <= seats`
       -- are the ones with the SMALLEST r per section, so a threshold on
       -- r itself would mark almost everyone as passing — a subtle coupling
       -- bug the row counts exposed (FAILED collapsed to ~0.5%).
       -- The SAME pass_coin expression drives both CASEs, so status and
       -- grade can never disagree (COMPLETED always carries grade >= 10).
       CASE WHEN f.is_past AND p.pass_coin < 0.78 THEN 'COMPLETED'
            WHEN f.is_past                       THEN 'FAILED'
            ELSE 'ENROLLED' END,
       CASE WHEN f.is_past AND p.pass_coin < 0.78 THEN round((10 + random() * 9.99)::numeric, 2)
            WHEN f.is_past                       THEN round((4 + random() * 5.99)::numeric, 2)
            ELSE NULL END,
       b.base + (random() * 45)::int,
       CASE WHEN f.is_past
            THEN b.base + (75 + random() * 45)::int
            ELSE NULL END
FROM (
    SELECT offering_id, rid, r, pass_coin,
           row_number() OVER (PARTITION BY offering_id ORDER BY r) AS rn
    FROM (
        SELECT DISTINCT ON (offering_id, rid)
               offering_id, rid, r, pass_coin
        FROM seat_pool
    ) d
) p
JOIN offering_fill f USING (offering_id)
JOIN active_students s ON s.rid = p.rid
JOIN univ.course_offering o ON o.offering_id = f.offering_id
JOIN LATERAL (
    SELECT CASE WHEN o.term = 'FALL'
                THEN make_date(o.acad_year::int, 9, 15)
                ELSE make_date(o.acad_year::int, 2, 15)
           END AS base
) b ON TRUE
WHERE p.rn <= f.seats;

-- recompute seat counters in one pass and re-arm the trigger
UPDATE univ.course_offering o
SET seats_taken = sub.n
FROM (
    SELECT offering_id, count(*)::int AS n
    FROM univ.enrolment
    WHERE status = 'ENROLLED'
    GROUP BY offering_id
) sub
WHERE o.offering_id = sub.offering_id;

ALTER TABLE univ.enrolment ENABLE TRIGGER USER;

\echo [08] done — refreshing statistics and the materialized view ...

ANALYZE univ.student;
ANALYZE univ.course_offering;
ANALYZE univ.enrolment;

-- first population of the matview (plain REFRESH: CONCURRENTLY needs the
-- view to be populated at least once already)
REFRESH MATERIALIZED VIEW univ.mv_course_stats;

DROP TABLE seat_pool, offering_fill, active_students;

COMMIT;

\echo [08] volume seed complete — run 09_demo.sql to see everything in action
