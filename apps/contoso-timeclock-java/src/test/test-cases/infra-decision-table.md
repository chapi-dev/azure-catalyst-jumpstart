# Infra Decision Table

> This document is part of the **frozen baseline bundle**. It records the external-dependency verification strategy for Phase 3. The migration retains Oracle; verification uses a deterministic mock and does not provision Azure infrastructure.

## Metadata

| Field | Value |
|---|---|
| Project | Contoso TimeClock 2.3.1 |
| Module | `contoso-timeclock-java` |
| Migration Scope | Migrate Java 8 Tomcat/Oracle TimeClock to Java 21 Azure Container Apps while retaining Oracle, console logging, environment configuration, and container packaging. |
| Integration Test Environment | mock |
| Created At | 2026-12-02 |
| `infra/` Snapshot | repository infra exists but contains no documented Oracle TIMECLOCK dependency for this run |
| User/Task Confirmation | Task explicitly requires Oracle mock-mode verification and no Azure resource provisioning. |
| Status | baseline (frozen) |

## Decision Table

| Dependency | Infra Match | Decision | Auth Method | Reason |
|---|---|---|---|---|
| Oracle TIMECLOCK schema (`ora01.contoso.local:1521/FREEPDB1` at baseline) | No | mock | n/a | No matching Oracle endpoint or credentials are documented in `infra/`, and the task explicitly confirms mock mode without Azure provisioning. |

## Mock Boundary Contract

- Mock at the database/JDBC boundary, not at servlet or helper boundaries; every HTTP and CLI trigger still executes through the deployed application's real entry point.
- Support deterministic connection failures, query result sets, and PL/SQL outcomes from `testdata/mock-scenarios/oracle-mock.json`.
- Seed rows are externalized in `testdata/seed-data/oracle-baseline.json`.
- Record all connection attempts, statement executions, procedure calls, and mutations so negative verification is observable.
- Never embed or return a real Oracle password; tests use synthetic mock credentials or a non-secret local test configuration injected by the test harness.
- Do not provision or look up Azure resources for this baseline or its Phase 3 verification.

## Frozen-Decision Confirmation

No interactive question tool was available in the current environment. The caller already supplied the required confirmation through the task: Oracle is an existing external dependency, verification must use mock mode, and Azure resources must not be provisioned. Therefore the row above is finalized as `mock`.
