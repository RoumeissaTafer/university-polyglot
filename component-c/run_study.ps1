# ============================================================================
# Component C — reproducible before/after runner (Windows / PowerShell)
#
#   powershell -ExecutionPolicy Bypass -File component-c\run_study.ps1
#
# Prerequisite: a FRESH database, i.e. `docker compose down -v` then
# `docker compose up -d`, with the demo finished and no Component-C index
# present.  The script refuses to run if indexes.sql was already applied.
# ============================================================================
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$out  = Join-Path $root "component-c\measurements"
New-Item -ItemType Directory -Force -Path $out | Out-Null

Write-Host "[C] checking that the un-tuned baseline still exists..."
$existing = docker compose -f (Join-Path $root "docker-compose.yml") exec -T postgres `
    psql -U student -d advdb -tAc `
    "SELECT count(*) FROM pg_indexes WHERE schemaname='univ' AND indexname LIKE 'idx_%';"
if (($existing | Out-String).Trim() -ne "0") {
    Write-Host "[C] Component-C indexes already exist ($existing)."
    Write-Host "    Reset first: docker compose down -v && docker compose up -d"
    exit 1
}

Write-Host "[C] capturing BEFORE plans -> component-c\measurements\before.txt"
docker compose -f (Join-Path $root "docker-compose.yml") exec -T postgres `
    psql -U student -d advdb -f /component-c-pg/before.sql `
    | Tee-Object -FilePath (Join-Path $out "before.txt")

Write-Host "[C] measuring write cost before indexes -> write_before.txt"
docker compose -f (Join-Path $root "docker-compose.yml") exec -T postgres `
    psql -U student -d advdb -f /component-c-pg/write_cost.sql `
    | Tee-Object -FilePath (Join-Path $out "write_before.txt")

Write-Host "[C] creating indexes..."
docker compose -f (Join-Path $root "docker-compose.yml") exec -T postgres `
    psql -U student -d advdb -f /component-c-pg/indexes.sql `
    | Tee-Object -FilePath (Join-Path $out "indexes.txt")

Write-Host "[C] capturing AFTER plans -> component-c\measurements\after.txt"
docker compose -f (Join-Path $root "docker-compose.yml") exec -T postgres `
    psql -U student -d advdb -f /component-c-pg/after.sql `
    | Tee-Object -FilePath (Join-Path $out "after.txt")

Write-Host "[C] measuring write cost after indexes -> write_after.txt"
docker compose -f (Join-Path $root "docker-compose.yml") exec -T postgres `
    psql -U student -d advdb -f /component-c-pg/write_cost.sql `
    | Tee-Object -FilePath (Join-Path $out "write_after.txt")

Write-Host "[C] done. Summarise the measured runs in component-c\results.md."
