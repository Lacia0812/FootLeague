# Local PostgreSQL

PostgreSQL runs in Docker Compose with a named volume and a real container
health check.

Run from the repository root:

```powershell
Copy-Item infra\.env.example infra\.env
docker compose --env-file infra\.env -f infra\compose.yaml up -d
docker compose --env-file infra\.env -f infra\compose.yaml ps
```

`infra\.env` is ignored by Git. `infra\.env.example` contains development-only
example values and may be committed.

Stop the container while retaining data:

```powershell
docker compose --env-file infra\.env -f infra\compose.yaml down
```
