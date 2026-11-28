#!/usr/bin/env bash
# ============================================================================
# Component A · tests/concurrency_test.sh
#
# Proves the anomaly the brief asks us to name and prevent:
#
#   WRITE SKEW on section capacity. Two sessions enrol two different
#   students into the SAME section that has ONE seat left. Without locking,
#   both read seats_taken = 0, both decide "there is room", both insert:
#   2 enrolments in a 1-seat section. No single statement is wrong — the
#   SEQUENCE is. PostgreSQL would not notice at READ COMMITTED.
#
#   With proc_enrol's `SELECT ... FOR UPDATE` the section row is a lock
#   point: session 2 BLOCKS until session 1 commits, then re-reads
#   seats_taken = 1 and is refused with SECTION_FULL.
#
# Run:   bash tests/concurrency_test.sh      (from the repo root or anywhere)
# Needs: Docker running; the postgres service up (the script starts it).
# ============================================================================
set -euo pipefail
cd "$(dirname "$0")/.."     # repo root, where docker-compose.yml lives

PSQL=(docker compose exec -T postgres psql -U student -d advdb -q)

sql()    { "${PSQL[@]}" -v ON_ERROR_STOP=1 -At -c "$1"; }           # must succeed
sql_try() { "${PSQL[@]}" -v ON_ERROR_STOP=0 -At -c "$1" 2>&1 || true; }  # may fail

cleanup() {
    sql_try "DELETE FROM univ.enrolment
              WHERE offering_id IN (SELECT offering_id FROM univ.course_offering
                                     WHERE course_code='MATH1001' AND term='FALL'
                                       AND acad_year=2026 AND section_no=7);
             DELETE FROM univ.course_offering
              WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026
                AND section_no=7;
             DELETE FROM univ.student WHERE student_no IN ('90000101','90000102');"
}
trap cleanup EXIT

echo "[1/5] making sure the database is up..."
docker compose up -d postgres >/dev/null

echo "[2/5] creating the fixture: a 1-seat section + 2 fresh ACTIVE students"
sql "DELETE FROM univ.enrolment WHERE offering_id IN (SELECT offering_id FROM univ.course_offering WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7);
     DELETE FROM univ.course_offering WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7;
     DELETE FROM univ.student WHERE student_no IN ('90000101','90000102');
     INSERT INTO univ.student (full_name, email, student_no, program_code, cohort_year, status) VALUES
       ('Conc Un',  'conc101@univ-c2.dz', '90000101', 'INFOL', 2026, 'ACTIVE'),
       ('Conc Deux','conc102@univ-c2.dz', '90000102', 'INFOL', 2026, 'ACTIVE');
     INSERT INTO univ.course_offering (course_code, term, acad_year, section_no, instructor_id, room, capacity)
       SELECT 'MATH1001','FALL',2026,7, person_id, 'Concurrency Lab', 1
       FROM univ.instructor WHERE staff_no='STF00003';"

S1=$(sql "SELECT person_id FROM univ.student WHERE student_no='90000101'")
S2=$(sql "SELECT person_id FROM univ.student WHERE student_no='90000102'")
OFF=$(sql "SELECT offering_id FROM univ.course_offering
            WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7")

echo "[3/5] two sessions, synchronized to wake at the same wall-clock tick,"
echo "      each trying to take the same single seat..."
# Both sessions sleep until the next epoch-multiple-of-5, then enrol —
# so the two proc_enrol calls genuinely overlap in time.
# Substitute the student id by string replacement, NOT printf: the SQL also
# contains a modulo (% 5), which printf would read as a format specifier.
RUN_SQL="SELECT pg_sleep((5.0 - (extract(epoch FROM clock_timestamp()) % 5))::double precision); CALL univ.proc_enrol(STUDENT_ID, $OFF);"

sql_try "${RUN_SQL/STUDENT_ID/$S1}" > tests/out1.txt 2>&1 &
P1=$!
sql_try "${RUN_SQL/STUDENT_ID/$S2}" > tests/out2.txt 2>&1 &
P2=$!
wait "$P1" "$P2"

echo "--- session 1 output:"; sed 's/^/    /' tests/out1.txt
echo "--- session 2 output:"; sed 's/^/    /' tests/out2.txt

echo "[4/5] verifying the invariant..."
WINNERS=$(sql "SELECT count(*)
               FROM univ.enrolment e
               JOIN univ.course_offering o ON o.offering_id = e.offering_id
               WHERE o.course_code='MATH1001' AND o.term='FALL'
                 AND o.acad_year=2026 AND o.section_no=7")
SEATS=$(sql  "SELECT seats_taken FROM univ.course_offering
              WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7")
REFUSED=$(grep -l 'SECTION_FULL' tests/out1.txt tests/out2.txt 2>/dev/null | wc -l | tr -d ' ')

echo "      enrolments that landed : $WINNERS  (must be 1)"
echo "      seats_taken after      : $SEATS   (must be 1)"
echo "      sessions refused       : $REFUSED  (must be 1)"

echo "[5/5] verdict..."
if [ "$WINNERS" = "1" ] && [ "$SEATS" = "1" ] && [ "$REFUSED" = "1" ]; then
    echo "PASS — capacity invariant held under real concurrency:"
    echo "      one student got the seat, the other got a clean SECTION_FULL."
    echo "      The FOR UPDATE lock serialized the two writers; the anomaly"
    echo "      prevented is a WRITE SKEW / lost update on section occupancy."
else
    echo "FAIL — the capacity invariant was violated. Investigate before demo day."
    exit 1
fi
