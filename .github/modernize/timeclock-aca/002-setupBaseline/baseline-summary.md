# Task 002 — Setup Baseline

finalStatus: "success"

successCriteriaStatus:
  passBuild: true
  passUnitTests: true

summary: "Froze a mock-mode behavioral baseline for Contoso TimeClock at commit 238fd7c79acef9ed49bab78393a100c998fac175, including 36 externally observable cases, deterministic Oracle fixtures, an immutable 13-file source snapshot, build/configuration contracts, and the Oracle infrastructure decision; the baseline snapshot built successfully and contains no pre-existing unit tests."

## Baseline Identity and Scope

- Task ID: `002-setupBaseline`
- Baseline commit: `238fd7c79acef9ed49bab78393a100c998fac175`
- Module: `apps/contoso-timeclock-java`
- Frozen behavior bundle: `apps/contoso-timeclock-java/src/test/test-cases/`
- Migration scope: Java 8 Tomcat/Oracle TimeClock to Java 21 Azure Container Apps while retaining Oracle, console logging, environment configuration, and container packaging.
- No production source file was modified.
- No Azure resource was requested, looked up, or provisioned.

## Module Scoping Decision

| Module | Decision | Reason |
|---|---|---|
| `contoso-timeclock-java` | in scope | Directly owns all HTTP/JSP/process entry points and directly accesses the Oracle TIMECLOCK dependency being retained across migration. |

## Frozen Source Snapshot

`src/test/test-cases/testdata/source-snapshot/` contains all 13 tracked files from the caller-provided baseline commit: `pom.xml`, eight Java sources, Log4j configuration, web descriptor, JSP welcome page, and the database properties template. A blob-for-blob SHA comparison against commit `238fd7c79acef9ed49bab78393a100c998fac175` passed with zero missing or mismatched files.

## Entry-Point Inventory

| Entry Point | Source | Behavior Captured |
|---|---|---|
| `GET /` | `src/main/webapp/index.jsp` | Dashboard HTML, empty data, Unicode/reserved text, dependency failure |
| `GET /api/health` | `HealthServlet#doGet` | UP, SEEDING, special metadata, DOWN |
| `GET /api/attendance` | `AttendanceServlet#doGet` | Attendance summary, empty input, unknown Unicode employee, Oracle failure |
| `GET /api/compliance` | `ComplianceServlet#doGet` | Allowed/denied shift, missing input, Oracle failure |
| `POST /api/clock` | `ClockServlet#doPost` | Recorded event, sequence conflict, Unicode terminal, Oracle failure |
| `POST /api/simulate` | `ClockServlet#doPost` | Positive, zero, five-event, failure simulator outcomes |
| `GET /api/units` | `ReportServlet#doGet` | Normal, empty, special-text, failed hierarchy |
| `GET /api/alerts` | `ReportServlet#doGet` | Normal, zero-day, nonnumeric, failed alert query |
| `main(String[])` | `TerminalSyncDaemon#main` | Start/heartbeat/simulate, zero-result, transient reconnect, persistent failure |

## Existing Integration Tests and Conventions

- Existing unit tests: 0.
- Existing integration/E2E tests: 0.
- Existing fixture layout: none.
- Existing test framework: none.
- Binding project convention retained: Maven Java test sources live under `src/test`.
- No existing test is duplicated or marked `covered-by-existing`.

## Test Case Counts

| Category | Existing-covered | New frozen cases |
|---|---:|---:|
| happy-path | 0 | 9 |
| boundary | 0 | 9 |
| special-input | 0 | 9 |
| failure | 0 | 9 |
| **Total** | **0** | **36** |

Each of the nine entry points has one happy-path and one failure case, with representative employee, unit, event, worked-day, and alert data bounded to four records per entity.

## Test Data Inventory

- `testdata/configuration/baseline-environment.json` — build, runtime, configuration, Oracle, logging, and packaging contract.
- `testdata/seed-data/oracle-baseline.json` — four units, four employees, four clock events, four worked-day rows, four alerts, and four hours-by-unit records.
- `testdata/inputs/http-requests.json` — exact HTTP method/path/header/query/form request records.
- `testdata/mock-scenarios/oracle-mock.json` — normal, empty, special-text, invalid sequence, unavailable database, and transient daemon failure modes.
- `testdata/expectations/http-responses.json` — exact statuses, content types, JSON bodies, and HTML markers.
- `testdata/expectations/process-observations.json` — console/process and Oracle-call contracts for the daemon.
- `testdata/source-snapshot/` — 13 exact baseline-commit files.

## Infrastructure Decision Table

| Dependency | Infra Match | Decision | Auth Method | Reason |
|---|---|---|---|---|
| Oracle TIMECLOCK schema (`ora01.contoso.local:1521/FREEPDB1` at baseline) | No | mock | n/a | No matching Oracle endpoint/credentials are documented in `infra/`, and the task explicitly requires mock mode without Azure provisioning. |

Mocking is at the Oracle database/JDBC boundary so Phase 3 still drives real HTTP and CLI entry points. Connection attempts, statements, procedures, result sets, and mutations are observable. No credential is stored in test source or fixtures.

## Validation Results

- Baseline source extracted from the supplied commit was built in an isolated temporary directory with Maven 3.9.15 and JDK 21 while honoring the frozen Java 8 source/target POM.
- Command: `mvn -B -ntp test`
- Build result: `BUILD SUCCESS`.
- Unit-test result: pass; Surefire reported `No tests to run` because the baseline intentionally has zero test sources.
- Six JSON fixture files parsed successfully.
- 36 unique test IDs and 36 cases passed structural validation.
- Category count: 9 each for happy-path, boundary, special-input, and failure.
- All `testdata/` references resolve.
- Every case includes category, exact entry point, trigger, preconditions, expected response, resource verification, and data references.
- Every failure case contains negative verification.
- No banned hand-waving phrase was found.
- Source snapshot blob comparison: 13 files checked, 0 mismatch, 0 missing.

## Freeze Declaration

`apps/contoso-timeclock-java/src/test/test-cases/` is **FROZEN**. It must not be modified, renamed, moved, deleted, or extended outside a new explicit unfreeze/amend/revalidate/refreeze cycle. Phase 3 must consume the bundle as-is and create append-only `*PostMigrationIT` tests outside this folder.