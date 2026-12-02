# Public platform and tournament regressions

Requires .NET 10 SDK, Node.js 22+, Docker Desktop and the PostgreSQL container from
`infra/compose.yaml` (`footleague-postgres`). No existing users, leagues, IDs or
files outside the clone are required. Stop a running API debugger before building
on Windows, because it locks DLLs in `bin/Debug`.

From the repository root, PowerShell:

```powershell
docker compose --env-file infra/.env -f infra/compose.yaml up -d
Set-Location apps/web-admin
npm ci
npx playwright install chromium
npm run lint
npm run build
Set-Location ../..
powershell -NoProfile -File backend/tests/smoke-public-platform.ps1
# Reuse the test run above. Without this variable, the browser test creates its own data.
$env:FOOTLEAGUE_FIXTURE_MANIFEST = (Resolve-Path backend/tests/.artifacts/fixture.json).Path
node backend/tests/platform-browser.cjs
```

Prepare `infra/.env` from `infra/.env.example` as described in the main README.
If Chrome is already installed, `$env:PLAYWRIGHT_CHANNEL = 'chrome'` reuses it
instead of the bundled Chromium. The Playwright dependency is declared and locked
in `apps/web-admin`; `npm run test:platform` there also runs the browser script.
`FOOTLEAGUE_POSTGRES_CONTAINER` can select a different existing container.

The API runner builds the backend, restores the EF tool, creates a random
`footleague_smoke_*` database, applies migrations, creates isolated users and uses
real registration/approval APIs. The browser runner starts its own web server
against that API and stops only its own web process when finished. Both scripts
resolve paths from their location and work outside the repository working directory.

API checks: draft-team privacy for two managers; reverse tied ordering in management,
public standings and qualifiers; extra-time/shootout fields and two-leg aggregates;
clearing stale shootouts and rejecting downstream conflicts atomically; public
publication/privacy and score-refresh regression. Browser checks include the real
cards/details, narrow layout, management tables and HLV roster.

Artifacts are under `backend/tests/.artifacts/` (Git ignored). `fixture.json` contains
generated test credentials, API port, process ID and dynamic fixture IDs; do not
commit it. API/browser verification reports and screenshots do not contain credentials.
The isolated API and database remain available for Android inspection. To stop the
test API, use its recorded PID after confirming it is still that test process.
No existing database is deleted or migrated by these scripts.
