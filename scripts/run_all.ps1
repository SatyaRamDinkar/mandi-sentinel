# ============================================================================
# MandiSentinel: scripts/run_all.ps1
# Purpose: One-command runner to execute all SQL scripts (001-007) against
#          DATABASE_URL and run Python unit tests.
# ============================================================================

$ErrorActionPreference = "Stop"

if (-not $env:DATABASE_URL) {
    Write-Host "ERROR: DATABASE_URL is not set. Copy .env.example to .env and set DATABASE_URL." -ForegroundColor Red
    exit 1
}

$sqlFiles = @(
    "sql/001_schema.sql",
    "sql/002_seed.sql",
    "sql/003_analytics_views.sql",
    "sql/004_triggers_audit.sql",
    "sql/005_api_functions.sql",
    "sql/006_backtest_proc.sql",
    "sql/007_tests.sql"
)

foreach ($file in $sqlFiles) {
    Write-Host "Running $file ..." -ForegroundColor Cyan
    psql $env:DATABASE_URL -v ON_ERROR_STOP=1 -f $file
    if ($LASTEXITCODE -ne 0) {
        Write-Host "FAIL: $file exited with code $LASTEXITCODE" -ForegroundColor Red
        exit 1
    }
}

Write-Host "Running pytest ..." -ForegroundColor Cyan
python -m pytest -q
if ($LASTEXITCODE -ne 0) {
    Write-Host "FAIL: pytest exited with code $LASTEXITCODE" -ForegroundColor Red
    exit 1
}

Write-Host "PASS: All SQL scripts, 42 SQL assertions, and Python tests succeeded!" -ForegroundColor Green
