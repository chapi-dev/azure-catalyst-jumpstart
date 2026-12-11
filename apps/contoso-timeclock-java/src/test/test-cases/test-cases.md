# Test Cases

> This document is the **re-frozen behavioral specification** for the Contoso TimeClock database-boundary migration. It captures externally observable behavior from baseline commit `20d09099c92023f7b5b6008b1beb439128548753`. No baseline integration-test code is generated in Phase 1.

## Metadata

| Field | Value |
|---|---|
| Project | Contoso TimeClock 2.3.1 |
| Module | `contoso-timeclock-java` |
| Migration Scope | Migrate the TimeClock Java application database boundary from Oracle to Azure Database for PostgreSQL using offline repository contracts while preserving HTTP, daemon, configuration, username/password authentication, and conflict behavior. |
| Baseline Source | `20d09099c92023f7b5b6008b1beb439128548753` |
| Created At | 2026-12-06 |
| Status | baseline (frozen) |
| Integration Verification Mode | testcontainer; Phase 3 uses a disposable task-owned local PostgreSQL container, the repository target DDL, and synthetic fixtures only |
| Testing Conventions | Maven `src/test`; JUnit Jupiter 5; integration classes use the `*PostMigrationIT` suffix and Maven Failsafe; assertions use JUnit static assertions; JSON fixtures live under `src/test/test-cases/testdata`; HTTP tests launch embedded Tomcat and call network entry points. |

## Existing Test Coverage

The existing integration class below materialized an earlier Java-runtime migration baseline through an Oracle JDBC mock. It covers the same external entry points and categories, but it does not satisfy this task's PostgreSQL TestContainer requirement. The 36 cases below therefore freeze the database-migration contract and require real PostgreSQL JDBC paths in Phase 3 rather than duplicating the earlier mock implementation.

| Entry Point | Existing Test (FQ name) | Categories Covered |
|---|---|---|
| `GET /`, all seven `/api/*` mappings, and `TerminalSyncDaemon#main(String[])` | `com.contoso.timeclock.TimeClockPostMigrationIT` (`tcWeb001` through `tcWeb036`) | happy-path, boundary, special-input, failure; Oracle mock mode only |

## Entry-Point Inventory

| Entry Point | Type | Source (file:symbol) | Covered by |
|---|---|---|---|
| `GET /` | HTTP | `src/main/webapp/index.jsp` | TC-WEB-001–004 |
| `GET /api/health` | HTTP | `com.contoso.timeclock.HealthServlet#doGet` | TC-WEB-005–008 |
| `GET /api/attendance` | HTTP | `com.contoso.timeclock.AttendanceServlet#doGet` | TC-WEB-009–012 |
| `GET /api/compliance` | HTTP | `com.contoso.timeclock.ComplianceServlet#doGet` | TC-WEB-013–016 |
| `POST /api/clock` | HTTP | `com.contoso.timeclock.ClockServlet#doPost` | TC-WEB-017–020 |
| `POST /api/simulate` | HTTP | `com.contoso.timeclock.ClockServlet#doPost` | TC-WEB-021–024 |
| `GET /api/units` | HTTP | `com.contoso.timeclock.ReportServlet#doGet` | TC-WEB-025–028 |
| `GET /api/alerts` | HTTP | `com.contoso.timeclock.ReportServlet#doGet` | TC-WEB-029–032 |
| `main(String[])` | CLI | `com.contoso.timeclock.TerminalSyncDaemon#main` | TC-WEB-033–036 |

## Global Preconditions and Mock Contract

- Tests run from an immutable deployment of the migrated application; no request may use an in-module servlet/helper directly as the entry point.
- Phase 3 applies the authoritative repository PostgreSQL DDL to a disposable local PostgreSQL TestContainer and loads only the synthetic records in `testdata/seed-data/oracle-baseline.json`; the legacy fixture name records the source contract and does not authorize an Oracle connection.
- Scenario outcomes in `testdata/mock-scenarios/oracle-mock.json` are offline source-behavior evidence. Phase 3 must reproduce those outcomes through PostgreSQL seed state, routine calls, SQLSTATE `U0002`, or controlled container availability; it must not install or invoke the Oracle mock.
- Configuration is supplied through environment/platform configuration by the migrated implementation and is never committed as a credential. `testdata/configuration/baseline-environment.json` records the legacy file, build, dependency, packaging, and logging contract.
- Response JSON key/value shape, status, and content type are exact values from `testdata/expectations/http-responses.json`; JSON property order is not significant.
- PostgreSQL TestContainer settings and lifecycle constraints are frozen in `testdata/configuration/postgresql-testcontainer.json`. Verification records SQL statements, routine calls, row mutations, and process output without contacting Oracle, Azure, customer, or production systems.

## Test Cases

### TC-WEB-001 — Render the staff dashboard — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-001 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `GET /` (`src/main/webapp/index.jsp`) |
| Description | The welcome page renders dashboard sections from four representative staff records and associated hours and alerts. |

**Trigger** — Send `index.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; baseline rows are from `testdata/seed-data/oracle-baseline.json`; application time is fixed to 2026-12-02.

**Expected Response** — Exact contract `index.normal` in `testdata/expectations/http-responses.json`: status 200 and the enumerated HTML markers with no database error.

**Resource Verification** — The mock observes exactly one successful read of department staffing, one read of hours by unit, and one read of alerts; no mutation statement or PL/SQL call is observed.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-002 — Render empty dashboard tables — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-002 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `GET /` (`src/main/webapp/index.jsp`) |
| Description | The welcome page renders all three table headings when the three dashboard queries return zero rows. |

**Trigger** — Send `index.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `empty`; application time is fixed to 2026-12-02.

**Expected Response** — Exact contract `index.empty` in `testdata/expectations/http-responses.json`: status 200, three headings, no database error.

**Resource Verification** — The mock observes all three dashboard SELECT boundaries and reports zero returned rows for each; no table receives a mutation.

**Negative Verification** — No HTML data row is emitted for `org_units`, `mv_hours_by_unit`, or `compliance_alerts`; no PL/SQL procedure is invoked.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-003 — Render Unicode and reserved HTML characters — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-003 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `GET /` (`src/main/webapp/index.jsp`) |
| Description | Dashboard database text containing Unicode and ampersands is emitted with the same literal scriptlet/JSP rendering behavior as the baseline. |

**Trigger** — Send `index.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `specialText`; rows include `Núria García`, unit `Unit Ω & Critical`, and `Zoë O'Neil`, with Unicode records based on `testdata/seed-data/oracle-baseline.json`.

**Expected Response** — Exact contract `index.special` in `testdata/expectations/http-responses.json`: status 200 and the literal Unicode/ampersand fragments emitted by the baseline JSP.

**Resource Verification** — The mock returns the special-text rows once and records no write to employee, alert, unit, or hours data.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-004 — Render dashboard database error — failure

| Field | Value |
|---|---|
| ID | TC-WEB-004 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `GET /` (`src/main/webapp/index.jsp`) |
| Description | Oracle unavailability is exposed as the legacy inline database-error message without terminating the HTML page. |

**Trigger** — Send `index.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable` and fails the first dashboard read.

**Expected Response** — Exact contract `index.failure` in `testdata/expectations/http-responses.json`: status remains 200 with the deterministic database-error message.

**Resource Verification** — The mock records one failed Oracle read and zero successful dashboard results.

**Negative Verification** — No partial dashboard data row is emitted and no Oracle write or PL/SQL mutation call occurs.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-005 — Report healthy Oracle-backed service — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-005 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/health` (`com.contoso.timeclock.HealthServlet#doGet`) |
| Description | Health reports UP with employee count, clock-event count, and Oracle container name. |

**Trigger** — Send `health.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal` and returns the three scalar values in that scenario.

**Expected Response** — Exact contract `health.up` in `testdata/expectations/http-responses.json`: status 200 and the UP body.

**Resource Verification** — The mock records one employees count, one clock-events count, and one `SYS_CONTEXT` call; no rows are mutated.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-006 — Report seeding state for zero employees — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-006 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/health` (`com.contoso.timeclock.HealthServlet#doGet`) |
| Description | A zero employee count maps to HTTP 503 and status SEEDING while retaining all health fields. |

**Trigger** — Send `health.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `empty`.

**Expected Response** — Exact contract `health.seeding` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The health query returns exact counts 0 and 0 and container `FREEPDB1`; no resource is mutated.

**Negative Verification** — The response must not use status UP and no readiness side channel may be created.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-007 — Preserve special health metadata — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-007 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/health` (`com.contoso.timeclock.HealthServlet#doGet`) |
| Description | Health returns the exact Oracle container identifier and count values even when the identifier contains reserved characters. |

**Trigger** — Send `health.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `specialText`; counts are 4 employees and 9 events and container is `FREE-PDB_1`.

**Expected Response** — Exact contract `health.special` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The mock records the three health scalar reads and zero writes.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-008 — Report Oracle dependency down — failure

| Field | Value |
|---|---|
| ID | TC-WEB-008 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/health` (`com.contoso.timeclock.HealthServlet#doGet`) |
| Description | Oracle connection failure maps to HTTP 503, status DOWN, and the exact deterministic dependency error. |

**Trigger** — Send `health.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable` and fails `GET /api/health` on connection open.

**Expected Response** — Exact contract `health.down` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed connection attempt is observed and no scalar SELECT completes.

**Negative Verification** — No `status=UP`, employee count, clock-event count, or container field is returned; no resource is mutated.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-009 — Return employee attendance summary — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-009 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/attendance?employee=EMP-1001` (`com.contoso.timeclock.AttendanceServlet#doGet`) |
| Description | A known employee receives profile, weekly hours, latest status, four worked-day records, and matching recent alert records. |

**Trigger** — Send `attendance.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; employee and resource state comes from `testdata/seed-data/oracle-baseline.json`; application time is fixed to 2026-12-02.

**Expected Response** — Exact contract `attendance.normal` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The mock observes employee/profile, worked-days, and alerts reads for `EMP-1001`; returned arrays contain exactly four worked-day records and one alert.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-010 — Reject an empty employee — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-010 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/attendance?employee=` (`com.contoso.timeclock.AttendanceServlet#doGet`) |
| Description | An explicitly empty employee parameter is rejected before Oracle access. |

**Trigger** — Send `attendance.empty` from `testdata/inputs/http-requests.json`.

**Preconditions** — No Oracle state is required; mock may be configured `normal` and must record access.

**Expected Response** — Exact contract `attendance.empty` in `testdata/expectations/http-responses.json`: HTTP 400 and `employee is required`.

**Resource Verification** — No employee, worked-day, or alert data is read.

**Negative Verification** — No Oracle connection is opened, no resource is written, and no employee response fields are returned.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-011 — Reject an unknown Unicode employee — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-011 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/attendance?employee=EMP-Ü&1` (`com.contoso.timeclock.AttendanceServlet#doGet`) |
| Description | A syntactically accepted Unicode/reserved-character identifier that has no employee row maps to the exact 404 body. |

**Trigger** — Send `attendance.special` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; employee `EMP-Ü&1` is absent while four baseline employees exist.

**Expected Response** — Exact contract `attendance.unknown` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The mock records one employee lookup with the original decoded value `EMP-Ü&1` and returns zero rows.

**Negative Verification** — No worked-days or alerts query is issued and no resource is mutated.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-012 — Map attendance dependency failure — failure

| Field | Value |
|---|---|
| ID | TC-WEB-012 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/attendance?employee=EMP-1001` (`com.contoso.timeclock.AttendanceServlet#doGet`) |
| Description | An Oracle failure during attendance lookup maps to HTTP 500 and the dependency error body. |

**Trigger** — Send `attendance.failure` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable` and fails after the request accepts the employee parameter.

**Expected Response** — Exact contract `attendance.failure` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed Oracle access is recorded and no attendance collection is returned.

**Negative Verification** — No partial profile, worked-days, or alerts fields are emitted and no resource is written.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-013 — Allow a compliant shift — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-013 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/compliance?employee=EMP-1001&date=2026-12-03&shift=M` (`com.contoso.timeclock.ComplianceServlet#doGet`) |
| Description | The Oracle compliance function result OK is returned as an allowed shift with echo fields. |

**Trigger** — Send `compliance.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; function key `EMP-1001|2026-12-03|M` returns `OK`.

**Expected Response** — Exact contract `compliance.allowed` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The mock records one `pkg_timeclock.can_work_shift` call with the exact three parameters and no write.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-014 — Reject missing compliance parameters — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-014 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/compliance?employee=EMP-1001&date=2026-12-03` (`com.contoso.timeclock.ComplianceServlet#doGet`) |
| Description | Omission of shift is rejected before opening an Oracle connection. |

**Trigger** — Send `compliance.missing` from `testdata/inputs/http-requests.json`.

**Preconditions** — No Oracle state is required.

**Expected Response** — Exact contract `compliance.missing` in `testdata/expectations/http-responses.json`.

**Resource Verification** — No Oracle connection is opened and no compliance function is called.

**Negative Verification** — No `allowed` or `result` field is emitted and no resource is mutated.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-015 — Return a denied special employee shift — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-015 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/compliance?employee=EMP-1019&date=2026-12-03&shift=N` (`com.contoso.timeclock.ComplianceServlet#doGet`) |
| Description | A non-OK compliance function result is preserved verbatim and maps `allowed` to false. |

**Trigger** — Send `compliance.special` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; function result for `EMP-1019|2026-12-03|N` is `REST_11H`.

**Expected Response** — Exact contract `compliance.denied` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The mock records one function call with the exact employee, date, and `N` shift and zero writes.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-016 — Map compliance dependency failure — failure

| Field | Value |
|---|---|
| ID | TC-WEB-016 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/compliance?employee=EMP-1001&date=2026-12-03&shift=M` (`com.contoso.timeclock.ComplianceServlet#doGet`) |
| Description | Oracle failure during the compliance check maps to HTTP 500 and the exact dependency error. |

**Trigger** — Send `compliance.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable`.

**Expected Response** — Exact contract `compliance.failure` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed compliance-function attempt is recorded and no result is produced.

**Negative Verification** — No `allowed` or `result` field is emitted and no compliance state is written.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-017 — Record a valid clock event — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-017 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/clock` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | A valid badge terminal IN event is accepted, persisted through the Oracle procedure, and logged. |

**Trigger** — Send `clock.normal` from `testdata/inputs/http-requests.json` with URL-encoded form body.

**Preconditions** — Oracle mock uses `normal` and the employee exists; mock starts with four clock events.

**Expected Response** — Exact contract `clock.recorded` in `testdata/expectations/http-responses.json`.

**Resource Verification** — Exactly one `pkg_timeclock.clock(EMP-1001,T-ED,IN)` call completes and the mock clock-event collection gains exactly one `IN` event for that employee and terminal.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-018 — Reject an invalid clock sequence — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-018 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/clock` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | Oracle user error 20002 maps invalid IN/OUT sequencing to HTTP 409 and REJECTED. |

**Trigger** — Send `clock.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `invalidClockSequence` and raises error code 20002 from `pkg_timeclock.clock`.

**Expected Response** — Exact contract `clock.rejectedSequence` in `testdata/expectations/http-responses.json`.

**Resource Verification** — The mock records one procedure attempt and leaves clock-event count unchanged at four.

**Negative Verification** — No clock event is inserted, no RECORDED body is returned, and no acceptance log line is emitted.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-019 — Record reserved and Unicode terminal text — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-019 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/clock` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | A valid event whose terminal contains Unicode and an ampersand is passed unchanged to Oracle and recorded. |

**Trigger** — Send `clock.special` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `specialText`; `EMP-2042` exists; procedure accepts terminal `T-Ω & 1`.

**Expected Response** — Exact contract `clock.special` in `testdata/expectations/http-responses.json`.

**Resource Verification** — Exactly one procedure call contains terminal `T-Ω & 1` byte-for-byte and exactly one clock event for `EMP-2042` with type `OUT` is added.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-020 — Map clock dependency failure — failure

| Field | Value |
|---|---|
| ID | TC-WEB-020 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/clock` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | A non-20002 Oracle error maps to HTTP 500 and REJECTED. |

**Trigger** — Send `clock.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable` and raises error code 12541.

**Expected Response** — Exact contract `clock.failure` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed clock procedure attempt is recorded and event count remains four.

**Negative Verification** — No clock event is created and no successful clock log line is emitted.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-021 — Simulate terminal events — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-021 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/simulate` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | The simulator invokes the Oracle function and returns the exact generated event count. |

**Trigger** — Send `simulate.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal` and `pkg_timeclock.simulate_terminals` returns 3; four events exist before the call.

**Expected Response** — Exact contract `simulate.normal` in `testdata/expectations/http-responses.json`.

**Resource Verification** — Exactly one simulator function call occurs and the mock clock-event collection grows by exactly three; console includes `Terminal simulator recorded 3 events`.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-022 — Return zero simulated events — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-022 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/simulate` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | A simulator no-op is still a successful HTTP response containing event count zero. |

**Trigger** — Send `simulate.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `empty` and `pkg_timeclock.simulate_terminals` returns 0.

**Expected Response** — Exact contract `simulate.zero` in `testdata/expectations/http-responses.json`.

**Resource Verification** — Exactly one simulator function call occurs and clock-event count is unchanged.

**Negative Verification** — No clock event is added and the response must not be classified as failure.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-023 — Preserve a multi-event simulator result — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-023 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/simulate` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | A bodyless simulator invocation with a five-event special Oracle result returns that count without coercion. |

**Trigger** — Send `simulate.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `specialText`; simulator return value is 5; request body remains empty.

**Expected Response** — Exact contract `simulate.special` in `testdata/expectations/http-responses.json`.

**Resource Verification** — Exactly one function call occurs, five events are added, and no employee, unit, or alert record changes.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-024 — Map simulator dependency failure — failure

| Field | Value |
|---|---|
| ID | TC-WEB-024 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `POST /api/simulate` (`com.contoso.timeclock.ClockServlet#doPost`) |
| Description | Oracle simulator failure maps to HTTP 500 and the exact dependency error. |

**Trigger** — Send `simulate.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable` and fails the simulator function.

**Expected Response** — Exact contract `simulate.failure` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed function attempt is recorded.

**Negative Verification** — No clock event is added, no `events` field is returned, and no success log line is emitted.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-025 — Return the organization hierarchy — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-025 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/units` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | The units endpoint returns hierarchical labels, levels, paths, and staff counts for four representative units. |

**Trigger** — Send `units.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal` with `orgUnits` and four employees from `testdata/seed-data/oracle-baseline.json`.

**Expected Response** — Exact contract `units.normal` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One hierarchical units SELECT completes, returns exactly four rows in sibling-name order, and no resource is mutated.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-026 — Return an empty unit hierarchy — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-026 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/units` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | An Oracle result with zero units maps to HTTP 200 and an empty JSON array. |

**Trigger** — Send `units.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `empty`.

**Expected Response** — Exact contract `units.empty` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One hierarchy SELECT returns zero rows and no resource is written.

**Negative Verification** — No placeholder unit row, null body, or error body is emitted.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-027 — Preserve special unit text — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-027 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/units` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | Unicode and an ampersand in a unit code, label, and path are serialized without loss or HTML interpretation. |

**Trigger** — Send `units.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `specialText` and returns the single special unit row represented by the `units.special` expectation.

**Expected Response** — Exact contract `units.special` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One hierarchy SELECT returns one row whose three text fields equal the expectation; no write occurs.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-028 — Map units dependency failure — failure

| Field | Value |
|---|---|
| ID | TC-WEB-028 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/units` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | Oracle hierarchy failure maps to HTTP 500 and the exact dependency error. |

**Trigger** — Send `units.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable` and fails the hierarchy query.

**Expected Response** — Exact contract `units.failure` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed hierarchy query is recorded and no unit rows are returned.

**Negative Verification** — No partial array, empty-success body, or mutation is emitted.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-029 — Return recent compliance alerts — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-029 |
| Category | happy-path |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/alerts?days=7` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | A seven-day window returns the exact three qualifying representative alerts in descending date and employee order. |

**Trigger** — Send `alerts.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; application date is 2026-12-02; seed rows are from `testdata/seed-data/oracle-baseline.json`.

**Expected Response** — Exact contract `alerts.normal` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One alerts query uses parameter 7 and returns exactly three rows; no resource is mutated.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-030 — Return today's alerts for zero-day window — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-030 |
| Category | boundary |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/alerts?days=0` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | A zero-day lookback is accepted and includes only the one alert dated on the fixed current day. |

**Trigger** — Send `alerts.zero` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `normal`; application date is 2026-12-02.

**Expected Response** — Exact contract `alerts.zero` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One alerts query uses integer parameter 0 and returns exactly one row dated 2026-12-02.

**Negative Verification** — No alert before 2026-12-02 is returned and no write occurs.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/seed-data/oracle-baseline.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-031 — Reject a nonnumeric alert window — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-031 |
| Category | special-input |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/alerts?days=seven` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | Nonnumeric days fails Java integer parsing and maps through the servlet catch block to the exact HTTP 500 error. |

**Trigger** — Send `alerts.special` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle connection can be opened in `normal` mode; no database statement is reached after parsing fails.

**Expected Response** — Exact contract `alerts.invalidDays` in `testdata/expectations/http-responses.json`.

**Resource Verification** — At most one connection open is observed; no alerts SELECT is executed and no resource is mutated.

**Negative Verification** — No alert array is returned and no default seven-day query is executed.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-032 — Map alerts dependency failure — failure

| Field | Value |
|---|---|
| ID | TC-WEB-032 |
| Category | failure |
| Entry Point Type | HTTP |
| Entry Point | `GET /api/alerts?days=7` (`com.contoso.timeclock.ReportServlet#doGet`) |
| Description | Oracle alerts-query failure maps to HTTP 500 and the exact dependency error. |

**Trigger** — Send `alerts.normal` from `testdata/inputs/http-requests.json`.

**Preconditions** — Oracle mock uses `databaseUnavailable`.

**Expected Response** — Exact contract `alerts.failure` in `testdata/expectations/http-responses.json`.

**Resource Verification** — One failed alerts query is recorded and no alert row is returned.

**Negative Verification** — No partial alert array and no resource mutation occur.

**Data References** — `testdata/inputs/http-requests.json`; `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/http-responses.json`.

---

### TC-WEB-033 — Start the terminal sync daemon and simulate — happy-path

| Field | Value |
|---|---|
| ID | TC-WEB-033 |
| Category | happy-path |
| Entry Point Type | CLI |
| Entry Point | `com.contoso.timeclock.TerminalSyncDaemon#main(String[])` |
| Description | The daemon starts, opens Oracle, executes a heartbeat, simulates on its initial tick, and remains running. |

**Trigger** — Start the process with no arguments using the migrated packaged entry point for `TerminalSyncDaemon`, capture stdout/stderr, and advance the testable sleep/clock by one 30-second interval.

**Preconditions** — Oracle mock uses `normal`; sleep is controlled by the verification harness so the case does not wait in real time.

**Expected Response** — Exact process contract `daemon.happy` in `testdata/expectations/process-observations.json`; no CLI exit is observed before test teardown.

**Resource Verification** — At least one connection, one `SELECT 1 FROM dual`, and one simulator call are observed; exactly three mock events are added.

**Negative Verification** — No reconnect-delay log is emitted and the daemon does not exit with a failure code.

**Data References** — `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/process-observations.json`.

---

### TC-WEB-034 — Continue after a zero-event simulation tick — boundary

| Field | Value |
|---|---|
| ID | TC-WEB-034 |
| Category | boundary |
| Entry Point Type | CLI |
| Entry Point | `com.contoso.timeclock.TerminalSyncDaemon#main(String[])` |
| Description | The daemon treats a simulator return value of zero as success and continues running. |

**Trigger** — Start `TerminalSyncDaemon` with no arguments and advance one controlled 30-second interval.

**Preconditions** — Oracle mock uses `empty` and the simulator returns 0; process sleep is controlled by the harness.

**Expected Response** — Exact process contract `daemon.zero` in `testdata/expectations/process-observations.json`.

**Resource Verification** — One connection, one heartbeat, and one simulator call are observed; clock-event count remains zero.

**Negative Verification** — No failure/reconnect message is logged and the process remains running.

**Data References** — `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/process-observations.json`.

---

### TC-WEB-035 — Reconnect after a transient daemon failure — special-input

| Field | Value |
|---|---|
| ID | TC-WEB-035 |
| Category | special-input |
| Entry Point Type | CLI |
| Entry Point | `com.contoso.timeclock.TerminalSyncDaemon#main(String[])` |
| Description | The daemon logs a deterministic transient Oracle failure, waits 60 seconds, reconnects, and remains running. |

**Trigger** — Start `TerminalSyncDaemon` with no arguments; advance the controlled clock by the recorded 60-second retry delay after the first failed open.

**Preconditions** — Oracle mock uses `transientDaemonFailure`; exactly the first connection fails and the second uses normal mode.

**Expected Response** — Exact process contract `daemon.reconnect` in `testdata/expectations/process-observations.json`.

**Resource Verification** — At least two connection attempts are recorded, the second succeeds, and a heartbeat is observed after reconnect.

**Negative Verification** — The daemon does not exit after the transient failure and does not log `Connected to TIMECLOCK` before the second attempt.

**Data References** — `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/process-observations.json`.

---

### TC-WEB-036 — Retry continuously when Oracle remains unavailable — failure

| Field | Value |
|---|---|
| ID | TC-WEB-036 |
| Category | failure |
| Entry Point Type | CLI |
| Entry Point | `com.contoso.timeclock.TerminalSyncDaemon#main(String[])` |
| Description | Persistent Oracle unavailability is logged with a 60-second retry contract and does not terminate the daemon. |

**Trigger** — Start `TerminalSyncDaemon` with no arguments and advance two controlled 60-second retry intervals.

**Preconditions** — Oracle mock uses `databaseUnavailable` for every connection attempt; process sleep is controlled by the harness.

**Expected Response** — Exact process contract `daemon.persistentFailure` in `testdata/expectations/process-observations.json`; no process exit occurs before test teardown.

**Resource Verification** — At least two failed connection attempts are observed with 60,000 ms scheduled between them.

**Negative Verification** — No successful connection, heartbeat, simulator call, or clock event occurs; the application must not exit with a failure code during the observed retry window.

**Data References** — `testdata/mock-scenarios/oracle-mock.json`; `testdata/expectations/process-observations.json`.

---

## Required Field Checklist (Freeze Gate)

- [x] **ID** is unique and formatted `TC-WEB-NNN`.
- [x] **Category** is one of `happy-path`, `boundary`, `special-input`, `failure`.
- [x] **Entry Point Type** is consistently `HTTP` or `CLI`.
- [x] **Entry Point** is an exact HTTP mapping or production-code method.
- [x] **Trigger** identifies a concrete request fixture/record or process invocation.
- [x] **Preconditions** enumerate state and mock mode.
- [x] **Expected Response** references an exact status/body or process observation contract.
- [x] **Resource Verification** identifies a query, procedure, row, count, or observable process call.
- [x] **Negative Verification** is present for every failure and every skip/no-op boundary.
- [x] **Data References** are complete and all cited files exist.

## Coverage Gate

- [x] Every cataloged entry point has one `happy-path` case.
- [x] Every cataloged entry point has one `failure` case.
- [x] Every entry point has all four coverage categories where observable; simulator and daemon special cases exercise distinct Oracle outputs/recovery rather than synthetic protocol payloads.
- [x] Representative entity fixtures contain four organization-unit records, four employees, four clock events, four worked-day records, and four alerts.
- [x] The 36 cases contain no banned hand-waving phrases and no inline credentials or secret values.

## Snapshot Manifest

The project production source state at baseline commit `20d09099c92023f7b5b6008b1beb439128548753` is frozen under `testdata/source-snapshot/`. It includes root `pom.xml` and `Dockerfile` plus the complete `src/main/` tree. `testdata/source-snapshot/source-manifest.sha256` records a SHA-256 digest for every snapshot file.
