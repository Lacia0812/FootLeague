# OpenAPI contract

`openapi.json` is the exchange contract consumed by the Dart DTO generator. P01 defines only liveness and readiness; no business endpoints are simulated.

After an intentional API change, run `npm run build` at the root, then `npm run contract -w @footleague/api` and `python scripts/generate_dart_contract.py`. Review the OpenAPI diff before accepting a breaking change. `npm test` compares the running NestJS document to this file; `python scripts/generate_dart_contract.py --check` detects Dart drift. The small P01 generator supports required enum strings and object references and fails on unsupported schemas; extend or replace it deliberately when new contract types require it.

DTO generation does not create authorization or official business logic in Dart. Server-side validation, versioning and idempotency are added in the assigned feature stages under ADR-003.
