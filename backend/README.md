# FootLeague backend

The backend is an ASP.NET Core 10 modular monolith.

```text
src/
  FootLeague.Api/             HTTP endpoints and application startup
  FootLeague.Application/     Use cases and orchestration
  FootLeague.Domain/          Business rules and domain models
  FootLeague.Infrastructure/  PostgreSQL and external infrastructure
tests/
  FootLeague.Tests/           Automated tests
```

Phase 6.1 adds `POST /auth/login` and organizer-scoped `POST /competitions`,
`GET /competitions` and `GET /competitions/{id}`. See the
[Windows runbook](../README.md) for migration and demo account setup.
The database readiness endpoint is:

```text
GET /health
```

It runs `SELECT 1` through Npgsql. Missing configuration or an unavailable
database produces HTTP 503 instead of a false healthy result.

Run from the repository root:

```powershell
$env:ConnectionStrings__Postgres = "Host=localhost;Port=5433;Database=footleague;Username=footleague;Password=footleague_dev_password;Timeout=5;Command Timeout=5"
dotnet run --project backend\src\FootLeague.Api
```
