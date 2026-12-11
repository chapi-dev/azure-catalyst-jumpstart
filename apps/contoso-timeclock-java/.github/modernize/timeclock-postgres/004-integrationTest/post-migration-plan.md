# Post-migration integration-test plan

The frozen specification contains 36 cases. The generated class contains exactly 36
JUnit methods. PostgreSQL is the sole non-mock dependency and is reached through the
JDBC URL supplied in `DB_URL`; credentials are supplied in `DB_USER` and
`DB_PASSWORD`. The test command owns and removes the disposable `postgres:16-alpine`
container and its anonymous volume in a `finally` block.

## TC-to-test mapping

| TC ID | Test Location (class → method) | Declared Entry Point | Trigger Mechanism | Fixtures Loaded | Non-mock Deps Touched | Config Source | Cleanup Path |
|---|---|---|---|---|---|---|---|
| TC-WEB-001 | `TimeClockPostMigrationIT.tcWeb001_renderStaffDashboardHappyPath` | `GET /` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Per-case TRUNCATE; task container removal |
| TC-WEB-002 | `TimeClockPostMigrationIT.tcWeb002_renderEmptyDashboardTablesBoundary` | `GET /` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-003 | `TimeClockPostMigrationIT.tcWeb003_renderUnicodeDashboardSpecialInput` | `GET /` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-004 | `TimeClockPostMigrationIT.tcWeb004_renderDashboardDatabaseErrorFailure` | `GET /` | HTTP client GET while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored in `finally`; same |
| TC-WEB-005 | `TimeClockPostMigrationIT.tcWeb005_reportHealthyServiceHappyPath` | `GET /api/health` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-006 | `TimeClockPostMigrationIT.tcWeb006_reportSeedingStateBoundary` | `GET /api/health` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-007 | `TimeClockPostMigrationIT.tcWeb007_preserveSpecialHealthMetadata` | `GET /api/health` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-008 | `TimeClockPostMigrationIT.tcWeb008_reportDatabaseDownFailure` | `GET /api/health` | HTTP client GET while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-009 | `TimeClockPostMigrationIT.tcWeb009_returnAttendanceSummaryHappyPath` | `GET /api/attendance` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL (`testcontainer`), `timeclock.ce` view | `DB_*` environment | Same |
| TC-WEB-010 | `TimeClockPostMigrationIT.tcWeb010_rejectEmptyEmployeeBoundary` | `GET /api/attendance` | HTTP client GET | HTTP and response fixtures | PostgreSQL observation only | `DB_*` environment | Same |
| TC-WEB-011 | `TimeClockPostMigrationIT.tcWeb011_rejectUnknownUnicodeEmployee` | `GET /api/attendance` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-012 | `TimeClockPostMigrationIT.tcWeb012_mapAttendanceFailure` | `GET /api/attendance` | HTTP client GET while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-013 | `TimeClockPostMigrationIT.tcWeb013_allowCompliantShiftHappyPath` | `GET /api/compliance` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL function SELECT | `DB_*` environment | Same |
| TC-WEB-014 | `TimeClockPostMigrationIT.tcWeb014_rejectMissingComplianceParameters` | `GET /api/compliance` | HTTP client GET | HTTP and response fixtures | PostgreSQL observation only | `DB_*` environment | Same |
| TC-WEB-015 | `TimeClockPostMigrationIT.tcWeb015_returnDeniedSpecialEmployeeShift` | `GET /api/compliance` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL function SELECT | `DB_*` environment | Same |
| TC-WEB-016 | `TimeClockPostMigrationIT.tcWeb016_mapComplianceFailure` | `GET /api/compliance` | HTTP client GET while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-017 | `TimeClockPostMigrationIT.tcWeb017_recordValidClockEventHappyPath` | `POST /api/clock` | HTTP client form POST | HTTP, scenario, seed, response fixtures | PostgreSQL procedure CALL | `DB_*` environment | Same |
| TC-WEB-018 | `TimeClockPostMigrationIT.tcWeb018_rejectInvalidClockSequence` | `POST /api/clock` | HTTP client form POST | HTTP, scenario, seed, response fixtures | PostgreSQL procedure CALL / SQLSTATE U0002 | `DB_*` environment | Same |
| TC-WEB-019 | `TimeClockPostMigrationIT.tcWeb019_recordReservedUnicodeClockText` | `POST /api/clock` | HTTP client form POST | HTTP, scenario, seed, response fixtures | PostgreSQL procedure CALL | `DB_*` environment | Same |
| TC-WEB-020 | `TimeClockPostMigrationIT.tcWeb020_mapClockDependencyFailure` | `POST /api/clock` | HTTP client form POST while role login is disabled | HTTP, scenario, seed, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-021 | `TimeClockPostMigrationIT.tcWeb021_simulateTerminalEventsHappyPath` | `POST /api/simulate` | HTTP client form POST | HTTP, scenario, seed, response fixtures | PostgreSQL function SELECT | `DB_*` environment | Same |
| TC-WEB-022 | `TimeClockPostMigrationIT.tcWeb022_returnZeroSimulatedEvents` | `POST /api/simulate` | HTTP client form POST | HTTP, scenario, response fixtures | PostgreSQL function SELECT | `DB_*` environment | Same |
| TC-WEB-023 | `TimeClockPostMigrationIT.tcWeb023_preserveMultiEventSimulationResult` | `POST /api/simulate` | HTTP client form POST | HTTP, scenario, response fixtures | PostgreSQL function SELECT | `DB_*` environment | Same |
| TC-WEB-024 | `TimeClockPostMigrationIT.tcWeb024_mapSimulatorFailure` | `POST /api/simulate` | HTTP client form POST while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-025 | `TimeClockPostMigrationIT.tcWeb025_returnOrganizationHierarchyHappyPath` | `GET /api/units` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL recursive query | `DB_*` environment | Same |
| TC-WEB-026 | `TimeClockPostMigrationIT.tcWeb026_returnEmptyUnitHierarchy` | `GET /api/units` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Same |
| TC-WEB-027 | `TimeClockPostMigrationIT.tcWeb027_preserveSpecialUnitText` | `GET /api/units` | HTTP client GET | HTTP, scenario, response fixtures | PostgreSQL recursive query | `DB_*` environment | Same |
| TC-WEB-028 | `TimeClockPostMigrationIT.tcWeb028_mapUnitsFailure` | `GET /api/units` | HTTP client GET while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-029 | `TimeClockPostMigrationIT.tcWeb029_returnRecentComplianceAlerts` | `GET /api/alerts` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL query | `DB_*` environment | Same |
| TC-WEB-030 | `TimeClockPostMigrationIT.tcWeb030_returnTodayAlertsForZeroWindow` | `GET /api/alerts` | HTTP client GET | HTTP, scenario, seed, response fixtures | PostgreSQL query | `DB_*` environment | Same |
| TC-WEB-031 | `TimeClockPostMigrationIT.tcWeb031_rejectNonnumericAlertWindow` | `GET /api/alerts` | HTTP client GET | HTTP and response fixtures | PostgreSQL observation only | `DB_*` environment | Same |
| TC-WEB-032 | `TimeClockPostMigrationIT.tcWeb032_mapAlertsFailure` | `GET /api/alerts` | HTTP client GET while role login is disabled | HTTP, scenario, response fixtures | PostgreSQL (`testcontainer`) | `DB_*` environment | Role restored; same |
| TC-WEB-033 | `TimeClockPostMigrationIT.tcWeb033_startDaemonAndSimulate` | `TerminalSyncDaemon.main` | Start packaged Java CLI process | Scenario and process fixtures | PostgreSQL heartbeat + function SELECT | Inherited `DB_*` environment | Process killed in teardown; same |
| TC-WEB-034 | `TimeClockPostMigrationIT.tcWeb034_continueAfterZeroEventSimulation` | `TerminalSyncDaemon.main` | Start packaged Java CLI process | Scenario and process fixtures | PostgreSQL heartbeat + function SELECT | Inherited `DB_*` environment | Same |
| TC-WEB-035 | `TimeClockPostMigrationIT.tcWeb035_reconnectAfterTransientDaemonFailure` | `TerminalSyncDaemon.main` | Start packaged Java CLI process | Scenario and process fixtures | PostgreSQL controlled availability | Inherited `DB_*` environment | Role restored/process killed; same |
| TC-WEB-036 | `TimeClockPostMigrationIT.tcWeb036_retryPersistentDaemonFailure` | `TerminalSyncDaemon.main` | Start packaged Java CLI process | Scenario and process fixtures | PostgreSQL controlled availability | Inherited `DB_*` environment | Role restored/process killed; same |

## Pre-generation trigger audit

| TC range | Trigger pseudocode | Entry Point Type | Violates forbidden patterns? |
|---|---|---|---|
| TC-WEB-001–032 | `HTTP.send(requestFromFrozenFixture)` | HTTP | No — invokes the deployed servlet/JSP mapping outside-in |
| TC-WEB-033–036 | `new ProcessBuilder(java, ..., TerminalSyncDaemon.class).start()` | CLI | No — starts the declared packaged process entry point |

JDBC calls in setup and assertions only seed preconditions or observe postconditions.
They are never used as the test trigger.
