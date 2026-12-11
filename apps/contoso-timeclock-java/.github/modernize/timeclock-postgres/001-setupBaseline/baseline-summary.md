# Baseline Summary — 001-setupBaseline

## Result

- **Task:** Freeze the current TimeClock behavior and test evidence before changing the database boundary.
- **Module:** `contoso-timeclock-java`
- **Baseline source:** `20d09099c92023f7b5b6008b1beb439128548753`
- **Frozen bundle:** `src/test/test-cases/`
- **Migration scope:** Oracle JDBC/application SQL to Azure Database for PostgreSQL, preserving HTTP, daemon, configuration, username/password authentication, and conflict behavior.
- **Status:** frozen after validation on 2026-12-06.

## Module Scoping

| Module | Decision | Reason |
|---|---|---|
| `contoso-timeclock-java` | in scope | Its JSP, five servlets, and terminal daemon directly open JDBC connections and execute Oracle-specific SQL or routines at the database boundary being migrated. |

This Maven project is a single module. No sibling module was eligible for a separate baseline bundle.

## Entry-Point Inventory

| Entry Point | Type | Source |
|---|---|---|
| `GET /` | HTTP | `src/main/webapp/index.jsp` |
| `GET /api/health` | HTTP | `HealthServlet#doGet` |
| `GET /api/attendance` | HTTP | `AttendanceServlet#doGet` |
| `GET /api/compliance` | HTTP | `ComplianceServlet#doGet` |
| `POST /api/clock` | HTTP | `ClockServlet#doPost` |
| `POST /api/simulate` | HTTP | `ClockServlet#doPost` |
| `GET /api/units` | HTTP | `ReportServlet#doGet` |
| `GET /api/alerts` | HTTP | `ReportServlet#doGet` |
| `TerminalSyncDaemon#main(String[])` | CLI | `TerminalSyncDaemon#main` |

Each entry point has one happy-path, one boundary, one special-input, and one failure case in the frozen specification.

## Existing Integration-Test Inventory and Conventions

`com.contoso.timeclock.TimeClockPostMigrationIT` contains 36 JUnit Jupiter cases (`tcWeb001`–`tcWeb036`) from an earlier Java-runtime migration. It launches embedded Tomcat, sends real HTTP requests, launches the daemon as a process, reads JSON fixtures from `src/test/test-cases/testdata`, and uses an Oracle JDBC mock. It covers all nine entry points across the four categories, but it does not satisfy this task's requirement to exercise real PostgreSQL JDBC paths in TestContainer mode.

Binding conventions for Phase 3:

- Maven test layout under `src/test/java`.
- JUnit Jupiter 5 with static JUnit assertions.
- Integration-test suffix `*PostMigrationIT`, executed by Maven Failsafe.
- Embedded Tomcat for HTTP entry points and process execution for the daemon.
- External JSON/SQL fixtures under the frozen `src/test/test-cases/testdata/` bundle.
- No direct servlet/helper invocation and no Oracle JDBC mock in the PostgreSQL verification class.

## Test-Case Counts

| Module | Existing-covered | New frozen contract | Happy path | Boundary | Special input | Failure | Total |
|---|---:|---:|---:|---:|---:|---:|---:|
| `contoso-timeclock-java` | 36 (Oracle-mock mode) | 36 (PostgreSQL TestContainer verification contract) | 9 | 9 | 9 | 9 | 36 |

The new frozen contract preserves the external scenarios while changing the Phase 3 dependency strategy from an Oracle mock to a disposable PostgreSQL TestContainer.

## Test Data

- `configuration/baseline-environment.json`
- `configuration/postgresql-testcontainer.json`
- `expectations/http-responses.json`
- `expectations/process-observations.json`
- `inputs/http-requests.json`
- `mock-scenarios/oracle-mock.json` — offline source-behavior evidence only; not a Phase 3 infrastructure choice
- `seed-data/oracle-baseline.json` — synthetic source-contract records loaded into PostgreSQL equivalents in Phase 3
- `source-snapshot/Dockerfile`
- `source-snapshot/pom.xml`
- `source-snapshot/src/main/**`
- `source-snapshot/source-manifest.sha256`

The source snapshot contains the project-root build/container files and complete production `src/main/` tree. It excludes test code, build output, credentials, and repository metadata.

## Infrastructure Decision

| Dependency | Infra Match | Decision | Auth Method | Reason |
|---|---|---|---|---|
| PostgreSQL TestContainer (`postgres:16-alpine`, database `timeclock`) | No | testcontainer | username-password | PostgreSQL has a supported standard container image, and the task explicitly selects a disposable task-owned local Docker container instead of provisioned infrastructure. |

Phase 1 did not start Docker or contact Oracle, PostgreSQL, Azure, customer, or production systems. Phase 3 must apply the authoritative repository PostgreSQL DDL, load synthetic data, inject runtime credentials through `DB_URL`, `DB_USER`, and `DB_PASSWORD`, exercise real JDBC paths, and remove the task-owned container and volumes after the run.

## Freeze Validation

- All 36 IDs are unique and match `TC-WEB-NNN`.
- Every case has a valid category, exact entry point, concrete trigger, preconditions, exact response contract, resource verification, and existing data references.
- Every failure/no-op case contains negative verification.
- Every cataloged entry point has happy-path and failure coverage.
- Representative fixture collections contain four organization units, four employees, four clock events, four worked days, four alerts, and four hours-by-unit records.
- No secret or connection string is stored in the frozen bundle.
- The source snapshot SHA-256 manifest matches all 13 snapshotted files.
- The banned vague phrases are absent from test-case outcomes.

## Success Criteria

| Criterion | Command | Result |
|---|---|---|
| `passBuild` | `mvn -B -ntp -DskipTests package` | passed — WAR packaged successfully |
| `passUnitTests` | `mvn -B -ntp test` | passed — Maven unit-test phase completed successfully (no unit tests were discovered; the existing `*PostMigrationIT` class is reserved for Failsafe integration verification) |

The complete `src/test/test-cases/` directory is now **FROZEN**. Any required change requires an explicit unfreeze, amendment, re-validation, and re-freeze cycle.
