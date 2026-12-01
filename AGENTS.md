# FootLeague agent guide

## Project scope

FootLeague is a modular monolith for organizing multi-format football leagues.
The setup phase must not add business features or depend on external football APIs,
prebuilt scheduling engines, or OR-Tools.

Primary stack:

- Web Admin: Next.js App Router, React 19, TypeScript, Astryx.
- Backend: ASP.NET Core 10 Web API.
- Database: PostgreSQL.
- Scheduling engine: project-owned C# implementation in a later phase.
- Mobile: Flutter in a later phase.

## Agent ownership

- Codex is the primary engineering agent. It owns architecture, backend, database,
  scheduling, tests, code review, final validation, and user communication.
- Antigravity owns bounded Web UI, Astryx, layout, responsive design, and later
  Flutter UI tasks when explicitly delegated.
- Never let two agents edit the same file concurrently without separate Git worktrees.
- Never delegate secrets, credentials, production data, or unauthorized external effects.
- Codex reviews all delegated output and remains responsible for the final result.

## Engineering principles

### Think before coding

- Read the relevant code and instructions before editing.
- State material assumptions and tradeoffs; ask when ambiguity changes the outcome.
- Do not invent requirements or silently choose among conflicting interpretations.

### Simplicity first

- Implement only what the current requirement needs.
- Prefer direct, readable, testable code over speculative abstractions.
- Keep the system a modular monolith unless the user explicitly changes that decision.

### Surgical changes

- Touch only files needed for the task and preserve the surrounding style.
- Do not refactor, reformat, or remove unrelated code.
- Clean up only artifacts made obsolete by the current change.

### Goal-driven execution

- Use: Understand -> Plan -> Implement -> Test -> Review.
- Define verifiable success criteria before multi-step implementation.
- Run proportional tests, lint, builds, and diagnostics before reporting completion.
- Report decisions, tradeoffs, and evidence; do not expose private chain-of-thought.

## Safety

- Do not commit secrets or `.env` files.
- Do not push, force-reset, or delete existing project data without explicit approval.
- Inspect Git status before and after material changes.
