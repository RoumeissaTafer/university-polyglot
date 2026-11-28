-- ============================================================================
-- Component A · 07_seed_reference.sql — hand-written reference data
--
-- These rows are written to be READ by a human: a believable little
-- university (Constantine 2 flavour) whose hand-made students have real
-- histories that exercise every rule in the schema:
--   * Amine  has passed every prerequisite of Bases de Données -> his enrol
--     into INFO2001 succeeds in the demo;
--   * Yasmine has not -> proc_enrol rejects her (PREREQ_NOT_MET);
--   * Lina   is GRADUATED -> rejected (STUDENT_NOT_ACTIVE);
--   * Nadir  already passed INFO2001 -> rejected (COURSE_ALREADY_PASSED);
--   * the INFO2001 section is filled to 36/40 seats so the capacity logic
--     has something to protect.
--
-- NOTE on honesty (say this in the defense): rows inserted directly by the
-- seed (not through proc_enrol) bypass business-rule checks by definition —
-- only the application path enforces them. The ENGINE-level invariants
-- (CHECK/FK/UNIQUE, seat counter, audit, DAG) hold for every writer, and
-- the hand rows below deliberately respect the procedure rules anyway,
-- except three placeholder students in INFO3001 that carry a comment.
-- ============================================================================

BEGIN;

-- ----------------------------------------------------------------------------
-- Departments (lookup, ~6 rows)
-- ----------------------------------------------------------------------------
INSERT INTO univ.department (dept_code, dept_name, building, phone, office_addr) VALUES
('INFO', 'Département Informatique',  'Bloc A', '+213 31 55 00 01',
    ROW('Campus Universitaire', 'Nouvelle Ville Ali Mendjeli', 'Constantine', '25017', 'Algérie')::univ.full_address),
('MATH', 'Département Mathématiques', 'Bloc B', '+213 31 55 00 02',
    ROW('Campus Universitaire', NULL, 'Constantine', '25017', 'Algérie')::univ.full_address),
('PHYS', 'Département Physique',      'Bloc C', '+213 31 55 00 03', NULL),
('ELEC', 'Département Électronique', 'Bloc C', '+213 31 55 00 04', NULL),
('ECON', 'Département Économie',      'Bloc D', '+213 31 55 00 05', NULL),
('BIOL', 'Département Biologie',      'Bloc E', '+213 31 55 00 06', NULL);

-- ----------------------------------------------------------------------------
-- Degree programs (lookup)
-- ----------------------------------------------------------------------------
INSERT INTO univ.program (program_code, title, level, dept_code, ects_total) VALUES
('INFOL', 'Licence en Informatique',              'LICENCE', 'INFO', 180),
('INFOM', 'Master Informatique — BDA & IA',       'MASTER',  'INFO', 120),
('INFOD', 'Doctorat en Informatique',            'PHD',     'INFO', 180),
('MATHL', 'Licence Mathématiques',                'LICENCE', 'MATH', 180),
('MATHM', 'Master Mathématiques Appliquées',      'MASTER',  'MATH', 120),
('PHYL',  'Licence Physique',                     'LICENCE', 'PHYS', 180);

-- ----------------------------------------------------------------------------
-- Instructors (5 hand rows; 200 more generated in 08)
-- ----------------------------------------------------------------------------
INSERT INTO univ.instructor
    (full_name, email, home_addr, staff_no, rank, dept_code, monthly_salary, office_hours)
VALUES
('Karim Bencheikh',  'k.bencheikh@univ-c2.dz', NULL, 'STF00001', 'PROFESSOR', 'INFO',
    185000.00, ARRAY['Mon 10:00-12:00','Thu 14:00-16:00']),
('Amina Cherfouh',   'a.cherfouh@univ-c2.dz',
    ROW('12 Rue Didouche Mourad', NULL, 'Constantine', '25000', 'Algérie')::univ.full_address,
    'STF00002', 'PROFESSOR', 'INFO', 192000.00, ARRAY['Tue 09:00-11:00','Wed 15:00-17:00']),
('Sofiane Mansouri', 's.mansouri@univ-c2.dz', NULL, 'STF00003', 'LECTURER', 'MATH',
    156000.00, ARRAY['Mon 14:00-16:00']),
('Leila Boudiaf',    'l.boudiaf@univ-c2.dz', NULL, 'STF00004', 'LECTURER', 'INFO',
    148000.00, ARRAY['Fri 10:00-12:00']),
('Rachid Meziane',   'r.meziane@univ-c2.dz', NULL, 'STF00005', 'ASSISTANT', 'INFO',
    112000.00, ARRAY['Wed 10:00-12:00']);

-- ----------------------------------------------------------------------------
-- Course catalog (15 hand rows; 105 generated in 08)
-- ----------------------------------------------------------------------------
INSERT INTO univ.course (course_code, title, dept_code, credits, study_year, tags) VALUES
('INFO1001', 'Algorithmique et Programmation I',      'INFO', 4, 1, ARRAY['programming','c','algorithms']),
('INFO1002', 'Algorithmique et Programmation II',     'INFO', 4, 1, ARRAY['programming','algorithms','recursion']),
('INFO1003', 'Structures de Données',                  'INFO', 4, 2, ARRAY['algorithms','data-structures']),
('INFO1004', 'Architecture des Ordinateurs',           'INFO', 3, 1, ARRAY['systems','hardware']),
('MATH1001', 'Analyse I',                             'MATH', 5, 1, ARRAY['mathematics','analysis']),
('MATH1002', 'Algèbre Linéaire',                       'MATH', 4, 1, ARRAY['mathematics','algebra']),
('MATH1003', 'Probabilités et Statistiques',           'MATH', 4, 2, ARRAY['mathematics','statistics']),
('PHYS1001', 'Physique Générale I',                    'PHYS', 4, 1, ARRAY['physics']),
('ELEC1001', 'Circuits Électriques',                   'ELEC', 3, 1, ARRAY['electronics','circuits']),
('INFO2001', 'Bases de Données Relationnelles',        'INFO', 5, 2, ARRAY['sql','databases','relational']),
('INFO2002', 'Programmation Orientée Objet',           'INFO', 4, 2, ARRAY['programming','oop','java']),
('INFO2003', 'Systèmes d''Exploitation',               'INFO', 4, 2, ARRAY['systems','os']),
('INFO2004', 'Réseaux Informatiques',                  'INFO', 3, 3, ARRAY['systems','networks']),
('INFO3001', 'Bases de Données Avancées',              'INFO', 5, 3, ARRAY['databases','distributed','nosql']),
('INFO3002', 'Intelligence Artificielle',              'INFO', 5, 3, ARRAY['ai','algorithms']);

-- ----------------------------------------------------------------------------
-- Prerequisite edges — the DAG that Component B mirrors into Neo4j.
-- min_grade > 10 marks "selective" courses (must have passed with 12+).
-- ----------------------------------------------------------------------------
INSERT INTO univ.prerequisite (course_code, requires, min_grade) VALUES
('INFO1002', 'INFO1001', 10),
('INFO1003', 'INFO1002', 10),
('INFO2001', 'INFO1003', 10),
('INFO2001', 'MATH1002', 10),
('INFO2002', 'INFO1003', 10),
('INFO2003', 'INFO1004', 10),
('INFO2004', 'INFO1004', 10),
('INFO2004', 'INFO2003', 10),
('INFO3001', 'INFO2001', 12),
('INFO3001', 'INFO2002', 12),
('INFO3002', 'INFO2002', 10),
('INFO3002', 'MATH1003', 10),
('MATH1003', 'MATH1001', 10);

-- ----------------------------------------------------------------------------
-- Term offerings (sections). Sections 1-2 are always HAND data; the volume
-- generator in 08 only uses section_no 3+ — that convention guarantees the
-- two seeds never collide on the UNIQUE (course, term, year, section).
-- ----------------------------------------------------------------------------
INSERT INTO univ.course_offering
    (course_code, term, acad_year, section_no, instructor_id, room, capacity)
SELECT c, t, y, s, i.person_id, r, cap
FROM (VALUES
    ('INFO1001', 'SPRING', 2025, 1, 'STF00001', 'Amphi 1', 120),
    ('INFO1001', 'FALL',   2026, 1, 'STF00001', 'Amphi 1', 150),
    ('INFO1002', 'FALL',   2025, 1, 'STF00004', 'Amphi 2', 100),
    ('INFO1002', 'FALL',   2026, 1, 'STF00005', 'Salle 12', 80),
    ('INFO1003', 'FALL',   2025, 1, 'STF00004', 'Amphi 2', 100),
    ('MATH1001', 'FALL',   2024, 1, 'STF00003', 'Amphi 3', 200),
    ('MATH1002', 'SPRING', 2025, 1, 'STF00003', 'Amphi 3', 150),
    ('MATH1003', 'FALL',   2026, 1, 'STF00003', 'Salle 21', 60),
    ('INFO2001', 'FALL',   2025, 1, 'STF00002', 'Salle 15', 60),
    ('INFO2002', 'FALL',   2025, 1, 'STF00004', 'Salle 16', 60),
    ('INFO2001', 'FALL',   2026, 1, 'STF00002', 'Salle 15', 40),
    ('INFO3001', 'FALL',   2026, 1, 'STF00002', 'Labo BDA', 25)
) AS seed(c, t, y, s, stf, r, cap)
JOIN univ.instructor i ON i.staff_no = seed.stf;

-- ----------------------------------------------------------------------------
-- Hand students (person ids 6..17: five instructors were 1..5)
-- ----------------------------------------------------------------------------
INSERT INTO univ.student
    (full_name, email, home_addr, student_no, program_code, cohort_year, status)
VALUES
('Amine Belkacem',  'a.belkacem@univ-c2.dz',
    ROW('Cité 500 Logements Bt 12', NULL, 'Constantine', '25000', 'Algérie')::univ.full_address,
    '202400001', 'INFOL', 2024, 'ACTIVE'),
('Yasmine Haddad',  'y.haddad@univ-c2.dz', NULL, '202400002', 'INFOL', 2024, 'ACTIVE'),
('Karim Belkhir',   'k.belkhir@univ-c2.dz',
    ROW('Rue Larbi Ben M''hidi', '3e étage', 'Constantine', '25000', 'Algérie')::univ.full_address,
    '202400003', 'INFOL', 2023, 'ACTIVE'),
('Lina Bensalem',   'l.bensalem@univ-c2.dz', NULL, '202400004', 'INFOM', 2022, 'GRADUATED'),
('Sami Larbi',      's.larbi@univ-c2.dz',   NULL, '202400005', 'INFOL', 2024, 'SUSPENDED'),
('Nadir Chaouachi', 'n.chaouachi@univ-c2.dz', NULL, '202400006', 'INFOL', 2023, 'ACTIVE'),
('Rania Mehri',     'r.mehri@univ-c2.dz',   NULL, '202400007', 'INFOL', 2024, 'ACTIVE'),
('Zaki Amrani',     'z.amrani@univ-c2.dz',  NULL, '202400008', 'INFOL', 2023, 'ACTIVE'),
('Mounia Soltani',  'm.soltani@univ-c2.dz', NULL, '202400009', 'INFOL', 2023, 'ACTIVE'),
('Wafa Bouzid',     'w.bouzid@univ-c2.dz',   NULL, '202400010', 'INFOL', 2024, 'ACTIVE'),
('Islem Ferhat',    'i.ferhat@univ-c2.dz',  NULL, '202400011', 'MATHL', 2023, 'ACTIVE'),
('Hana Slimani',    'h.slimani@univ-c2.dz', NULL, '202400012', 'MATHL', 2023, 'ACTIVE');

-- ----------------------------------------------------------------------------
-- Hand enrolments. Columns: student_no / course / term+year / status / grade
-- / registered / completed. The seat-counter trigger updates every section
-- automatically as these rows land.
-- ----------------------------------------------------------------------------
INSERT INTO univ.enrolment
    (student_id, offering_id, status, grade, registered_on, completed_on)
SELECT s.person_id, o.offering_id, seed.st, seed.g, seed.reg, seed.comp
FROM (VALUES
    -- Amine (202400001): full clean history -> eligible for INFO2001
    ('202400001', 'MATH1001', 'FALL',   2024, 'COMPLETED', 12.00, DATE '2024-09-20', DATE '2025-01-15'),
    ('202400001', 'INFO1001', 'SPRING', 2025, 'COMPLETED', 16.00, DATE '2025-02-18', DATE '2025-06-10'),
    ('202400001', 'MATH1002', 'SPRING', 2025, 'COMPLETED', 13.00, DATE '2025-02-20', DATE '2025-06-12'),
    ('202400001', 'INFO1002', 'FALL',   2025, 'COMPLETED', 15.00, DATE '2025-09-22', DATE '2026-01-20'),
    ('202400001', 'INFO1003', 'FALL',   2025, 'COMPLETED', 14.00, DATE '2025-09-22', DATE '2026-01-22'),
    ('202400001', 'MATH1003', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-18', NULL),
    -- Yasmine (202400002): only the intro course so far
    ('202400002', 'INFO1001', 'SPRING', 2025, 'COMPLETED', 12.00, DATE '2025-02-19', DATE '2025-06-10'),
    ('202400002', 'INFO1002', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-19', NULL),
    -- Karim (202400003): eligible and already holding one of the 36 seats
    ('202400003', 'INFO1001', 'SPRING', 2025, 'COMPLETED', 14.00, DATE '2025-02-18', DATE '2025-06-10'),
    ('202400003', 'INFO1002', 'FALL',   2025, 'COMPLETED', 16.00, DATE '2025-09-21', DATE '2026-01-20'),
    ('202400003', 'INFO1003', 'FALL',   2025, 'COMPLETED', 11.00, DATE '2025-09-21', DATE '2026-01-22'),
    ('202400003', 'MATH1002', 'SPRING', 2025, 'COMPLETED', 10.00, DATE '2025-02-20', DATE '2025-06-12'),
    ('202400003', 'INFO2001', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-17', NULL),
    -- Lina (202400004): GRADUATED with a full transcript
    ('202400004', 'INFO1001', 'SPRING', 2025, 'COMPLETED', 15.00, DATE '2025-02-18', DATE '2025-06-10'),
    ('202400004', 'INFO1002', 'FALL',   2025, 'COMPLETED', 14.00, DATE '2025-09-22', DATE '2026-01-20'),
    ('202400004', 'INFO1003', 'FALL',   2025, 'COMPLETED', 13.00, DATE '2025-09-22', DATE '2026-01-22'),
    ('202400004', 'MATH1002', 'SPRING', 2025, 'COMPLETED', 14.00, DATE '2025-02-20', DATE '2025-06-12'),
    ('202400004', 'INFO2001', 'FALL',   2025, 'COMPLETED', 15.00, DATE '2025-09-23', DATE '2026-01-25'),
    ('202400004', 'INFO2002', 'FALL',   2025, 'COMPLETED', 13.00, DATE '2025-09-23', DATE '2026-01-25'),
    -- Sami (202400005): failed the intro course, now SUSPENDED
    ('202400005', 'INFO1001', 'SPRING', 2025, 'FAILED',    9.00,  DATE '2025-02-18', DATE '2025-06-10'),
    -- Nadir (202400006): already PASSED INFO2001 -> the retake is refused
    ('202400006', 'INFO1001', 'SPRING', 2025, 'COMPLETED', 14.00, DATE '2025-02-18', DATE '2025-06-10'),
    ('202400006', 'INFO1002', 'FALL',   2025, 'COMPLETED', 13.00, DATE '2025-09-21', DATE '2026-01-20'),
    ('202400006', 'INFO1003', 'FALL',   2025, 'COMPLETED', 13.00, DATE '2025-09-21', DATE '2026-01-22'),
    ('202400006', 'MATH1002', 'SPRING', 2025, 'COMPLETED', 12.00, DATE '2025-02-20', DATE '2025-06-12'),
    ('202400006', 'INFO2001', 'FALL',   2025, 'COMPLETED', 15.00, DATE '2025-09-23', DATE '2026-01-25'),
    -- Rania (202400007)
    ('202400007', 'INFO1001', 'SPRING', 2025, 'COMPLETED', 11.00, DATE '2025-02-19', DATE '2025-06-10'),
    ('202400007', 'INFO1002', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-19', NULL),
    -- Zaki/Mounia/Wafa (008..010): placeholder seats in the BDA lab section;
    -- direct seed rows bypass proc_enrol's prerequisite check (by design,
    -- only the application path enforces admission rules — see file header)
    ('202400008', 'INFO3001', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-18', NULL),
    ('202400009', 'INFO3001', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-18', NULL),
    ('202400010', 'INFO3001', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-18', NULL),
    -- Islem/Hana (011/012) in the current statistics section
    ('202400011', 'MATH1003', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-18', NULL),
    ('202400012', 'MATH1003', 'FALL',   2026, 'ENROLLED',  NULL,  DATE '2026-09-18', NULL)
) AS seed(no, c, t, y, st, g, reg, comp)
JOIN univ.student s         ON s.student_no = seed.no
JOIN univ.course_offering o ON o.course_code = seed.c
                           AND o.term = seed.t
                           AND o.acad_year = seed.y
                           AND o.section_no = 1;

-- ----------------------------------------------------------------------------
-- 35 filler students, enrolled into the demo section INFO2001 FALL 2026 so
-- the roster reads 36/40 (Karim + 35). This is the one generate_series use
-- in the reference seed; the REAL volume lives in 08.
-- ----------------------------------------------------------------------------
WITH new_students AS (
    INSERT INTO univ.student
        (full_name, email, student_no, program_code, cohort_year, status)
    SELECT 'Étudiant ' || g,
           'etudiant.' || g || '@demo.dz',
           '90000' || lpad(g::text, 3, '0'),
           'INFOL', 2024, 'ACTIVE'
    FROM generate_series(1, 35) g
    RETURNING person_id
)
INSERT INTO univ.enrolment (student_id, offering_id)
SELECT n.person_id,
       (SELECT o.offering_id
        FROM univ.course_offering o
        WHERE o.course_code = 'INFO2001'
          AND o.term = 'FALL' AND o.acad_year = 2026 AND o.section_no = 1)
FROM new_students n;

COMMIT;
