# Infra Decision Table

> This document is part of the **frozen baseline bundle**. It records the external-dependency strategy that Phase 3 must reuse without re-deciding.

## Metadata

| Field | Value |
|---|---|
| Project | Contoso TimeClock 2.3.1 |
| Module | `contoso-timeclock-java` |
| Migration Scope | Migrate the TimeClock Java application database boundary from Oracle to Azure Database for PostgreSQL using offline repository contracts while preserving HTTP, daemon, configuration, username/password authentication, and conflict behavior. |
| Integration Test Environment | testcontainer |
| Created At | 2026-12-06 |
| `infra/` Snapshot | No provisioned resource is used; task requires a disposable local PostgreSQL container. |
| User/Task Confirmation | Task explicitly requires PostgreSQL verification in TestContainer mode and prohibits contacting Oracle, PostgreSQL, Azure, customer, or production systems during baseline setup. |
| Status | baseline (frozen) |

## Decision Table

| Dependency | Infra Match | Decision | Auth Method | Reason |
|---|---|---|---|---|
| PostgreSQL TestContainer (`postgres:16-alpine`, database `timeclock`) | No | testcontainer | username-password | PostgreSQL has a supported standard container image, and the task explicitly selects a disposable task-owned local Docker container instead of provisioned `infra/`. |

## Frozen TestContainer Contract

- Phase 1 does not start Docker and does not contact any database or cloud endpoint.
- Phase 3 creates one task-owned disposable PostgreSQL container from `postgres:16-alpine`, applies the repository's authoritative `database/postgres/timeclock-schema.sql`, and loads only synthetic data derived from `testdata/seed-data/oracle-baseline.json`.
- Phase 3 injects the container JDBC URL, synthetic username, and synthetic password through `DB_URL`, `DB_USER`, and `DB_PASSWORD`; credentials are never written to test source or committed.
- Phase 3 exercises application HTTP and daemon entry points through the real PostgreSQL JDBC driver. It does not mock servlets, `Db.open`, JDBC statements, or PostgreSQL routines.
- Invalid clock sequencing is induced through synthetic state and must surface from SQLSTATE `U0002` as the frozen HTTP 409 conflict behavior.
- Dependency-unavailable cases use controlled TestContainer lifecycle/fault injection and must not contact any external PostgreSQL service.
- Phase 3 removes the task-created container and volumes after verification, including after a failed test run.

## Confirmation

The caller's task details are the required environment-mode confirmation. No additional interactive confirmation was necessary.
