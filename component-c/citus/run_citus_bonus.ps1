# ============================================================================
# Optional Citus bonus — one-command runner (Windows / PowerShell)
#
#   powershell -ExecutionPolicy Bypass -File component-c\citus\run_citus_bonus.ps1
#
# Starts the isolated Citus profile, registers the workers, copies the real
# 162,871-row enrolment table from Component A, distributes it, and captures
# single-node vs distributed timings.  The default PostgreSQL data is not
# modified.
# ============================================================================
$ErrorActionPreference = "Stop"

$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
$compose = Join-Path $root "docker-compose.yml"
$out = Join-Path $root "component-c\citus\measurements"
New-Item -ItemType Directory -Force -Path $out | Out-Null

Write-Host "[Citus] starting the profiled cluster..."
docker compose -f $compose --profile citus up -d

Write-Host "[Citus] waiting for the coordinator..."
$ready = $false
for ($i = 0; $i -lt 60; $i++) {
    docker compose -f $compose exec -T citus pg_isready -U postgres -d advdb 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 3
}
if (-not $ready) { throw "Citus coordinator did not become ready" }

Write-Host "[Citus] registering workers and creating the un-indexed table..."
docker compose -f $compose exec -T citus psql -U postgres -d advdb -f /citus-bonus/setup.sql

Write-Host "[Citus] dumping the real enrolment rows from Component A..."
$dump = Join-Path $env:TEMP "citus-enrolment.sql"
cmd /c "docker compose -f `"$compose`" exec -T postgres pg_dump -U student -d advdb --data-only --table=univ.enrolment --no-owner --no-privileges > `"$dump`""
docker cp $dump univ-citus:/tmp/enrolment.sql | Out-Null

Write-Host "[Citus] loading rows into the coordinator..."
docker compose -f $compose exec -T citus psql -U postgres -d advdb -f /tmp/enrolment.sql

Write-Host "[Citus] distributing univ.enrolment by offering_id (8 shards)..."
docker compose -f $compose exec -T citus psql -U postgres -d advdb -f /citus-bonus/distribute.sql

Write-Host "[Citus] capturing single-node baseline..."
docker compose -f $compose exec -T postgres psql -U student -d advdb `
    -f /component-c-pg/citus/single_node.sql `
    | Tee-Object -FilePath (Join-Path $out "single_node.txt")

Write-Host "[Citus] capturing distributed timings..."
docker compose -f $compose exec -T citus psql -U postgres -d advdb `
    -f /citus-bonus/distributed.sql `
    | Tee-Object -FilePath (Join-Path $out "distributed.txt")

Remove-Item -LiteralPath $dump -Force -ErrorAction SilentlyContinue
Write-Host "[Citus] done. Summarise the medians in component-c\citus\results.md."
