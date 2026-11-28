# ============================================================================
# Component A / tests/concurrency_test.ps1  (Windows twin of concurrency_test.sh)
#
# Proves the anomaly the brief asks us to name and prevent:
#
#   WRITE SKEW on section capacity. Two sessions enrol two different
#   students into the SAME section that has ONE seat left. Without locking,
#   both read seats_taken = 0, both decide "there is room", both insert:
#   2 enrolments in a 1-seat section. PostgreSQL would not notice at
#   READ COMMITTED. With proc_enrol's SELECT ... FOR UPDATE, session 2
#   blocks until session 1 commits, then re-reads seats_taken = 1 and is
#   refused with SECTION_FULL.
#
# Run from the repo root:
#   powershell -ExecutionPolicy Bypass -File tests\concurrency_test.ps1
# ============================================================================

$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')     # repo root

function Invoke-Sql([string]$Sql, [bool]$MayFail = $false) {
    $out = docker compose exec -T postgres psql -U student -d advdb -q -At -c $Sql 2>&1
    if (-not $MayFail -and $LASTEXITCODE -ne 0) {
        throw "SQL failed: $Sql`n$out"
    }
    return ($out | Out-String).Trim()
}

Write-Host "[1/5] making sure the database is up..."
docker compose up -d postgres | Out-Null

Write-Host "[2/5] creating the fixture: a 1-seat section + 2 fresh ACTIVE students"
# Delete-only cleanup is reused at the end. Do NOT re-run $fixture there:
# that would delete the fixture and immediately insert it again.
$cleanup = @"
DELETE FROM univ.enrolment WHERE offering_id IN (SELECT offering_id FROM univ.course_offering WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7);
DELETE FROM univ.course_offering WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7;
DELETE FROM univ.student WHERE student_no IN ('90000101','90000102');
"@
$fixture = $cleanup + @"
INSERT INTO univ.student (full_name, email, student_no, program_code, cohort_year, status) VALUES
  ('Conc Un',  'conc101@univ-c2.dz', '90000101', 'INFOL', 2026, 'ACTIVE'),
  ('Conc Deux','conc102@univ-c2.dz', '90000102', 'INFOL', 2026, 'ACTIVE');
INSERT INTO univ.course_offering (course_code, term, acad_year, section_no, instructor_id, room, capacity)
  SELECT 'MATH1001','FALL',2026,7, person_id, 'Concurrency Lab', 1
  FROM univ.instructor WHERE staff_no='STF00003';
"@
Invoke-Sql $fixture | Out-Null

$S1  = Invoke-Sql "SELECT person_id FROM univ.student WHERE student_no='90000101'"
$S2  = Invoke-Sql "SELECT person_id FROM univ.student WHERE student_no='90000102'"
$OFF = Invoke-Sql "SELECT offering_id FROM univ.course_offering WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7"

Write-Host "[3/5] two sessions, synchronized to wake at the same wall-clock tick,"
Write-Host "      each trying to take the same single seat..."
# Both sessions sleep until the next epoch-multiple-of-5, then enrol, so the
# two proc_enrol calls genuinely overlap in time.
$root = $PWD
$runner = {
    param([string]$Sql, [string]$OutFile, [string]$Root)
    Set-Location $Root
    docker compose exec -T postgres psql -U student -d advdb -q -v ON_ERROR_STOP=0 -c $Sql 2>&1 |
        Out-File -FilePath $OutFile -Encoding utf8
}
$syncSql = "SELECT pg_sleep((5.0 - (extract(epoch FROM clock_timestamp()) % 5))::double precision); CALL univ.proc_enrol({0}, $OFF);"

$out1 = Join-Path $root 'tests\out1.txt'
$out2 = Join-Path $root 'tests\out2.txt'
$j1 = Start-Job -ScriptBlock $runner -ArgumentList (($syncSql -f $S1), $out1, $root)
$j2 = Start-Job -ScriptBlock $runner -ArgumentList (($syncSql -f $S2), $out2, $root)
Wait-Job $j1, $j2 | Out-Null
Remove-Job $j1, $j2

Write-Host "--- session 1 output:"; (Get-Content $out1) | ForEach-Object { "    $_" }
Write-Host "--- session 2 output:"; (Get-Content $out2) | ForEach-Object { "    $_" }

Write-Host "[4/5] verifying the invariant..."
$winners = Invoke-Sql "SELECT count(*) FROM univ.enrolment e JOIN univ.course_offering o ON o.offering_id = e.offering_id WHERE o.course_code='MATH1001' AND o.term='FALL' AND o.acad_year=2026 AND o.section_no=7"
$seats   = Invoke-Sql "SELECT seats_taken FROM univ.course_offering WHERE course_code='MATH1001' AND term='FALL' AND acad_year=2026 AND section_no=7"
$refused = @((Select-String -Path $out1, $out2 -Pattern 'SECTION_FULL' -List)).Count

Write-Host "      enrolments that landed : $winners  (must be 1)"
Write-Host "      seats_taken after      : $seats   (must be 1)"
Write-Host "      sessions refused       : $refused  (must be 1)"

Write-Host "[5/5] verdict..."
if ($winners -eq '1' -and $seats -eq '1' -and $refused -eq 1) {
    Write-Host "PASS - capacity invariant held under real concurrency:"
    Write-Host "      one student got the seat, the other got a clean SECTION_FULL."
    Write-Host "      The FOR UPDATE lock serialized the two writers; the anomaly"
    Write-Host "      prevented is a WRITE SKEW / lost update on section occupancy."
}
else {
    Write-Host "FAIL - the capacity invariant was violated. Investigate before demo day."
    exit 1
}

# cleanup: the fixture is disposable (delete only, never re-insert)
Invoke-Sql $cleanup | Out-Null
Write-Host "fixture cleaned up - database back to its seeded state."
