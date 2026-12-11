# Post-migration verification summary

## Result

**Status: failed**

The frozen baseline was byte-identical to baseline commit `a50f324`. The
`postgres:16-alpine` decision in the frozen infrastructure table was honored.
All 36 generated `TimeClockPostMigrationIT` methods reached the embedded Tomcat
application and the real PostgreSQL JDBC driver. Twenty-nine passed and seven
failed against the frozen response contract.

The initial run exposed migration defects in dashboard SQL, timestamp typing,
the simulator routine, hierarchy aggregation, SQLSTATE/message compatibility,
dependency-error compatibility, and deterministic time handling. Those defects
were handed to the migration engineer and fixed in production artifacts. The
final run isolated seven remaining frozen-contract conflicts.

## Runtime Execution Evidence

The verification runner performed these operations in one PowerShell
`try/finally` block:

1. `docker run -d --rm --name <task-guid> -e POSTGRES_DB=timeclock -e POSTGRES_USER=timeclock_it -e POSTGRES_PASSWORD=<generated-synthetic-secret> -P postgres:16-alpine`
2. `Get-Content -Raw database/postgres/timeclock-schema.sql | docker exec -i <task-guid> psql -v ON_ERROR_STOP=1 -U timeclock_it -d timeclock`
3. Set only:
   - `DB_URL=jdbc:postgresql://127.0.0.1:32768/timeclock?options=-c%20timeclock.app_now=2026-12-02T23:15:00`
   - `DB_USER=timeclock_it`
   - `DB_PASSWORD=<generated-synthetic-secret>`
4. `mvn clean verify`
5. `docker rm -f -v <task-guid>` in `finally`

Final Failsafe result for module `contoso-timeclock`:

| Tests run | Failures | Errors | Skipped |
|---:|---:|---:|---:|
| 36 | 7 | 0 | 0 |

Executed `*PostMigrationIT` method count **36** equals the **36** `TC-*`
cases planned in `post-migration-plan.md`. No method was skipped. The task-owned
container `timeclock-it-004-58ce3a7d` and its anonymous volume were removed.
A subsequent `docker ps -a --filter name=timeclock-it-004-` returned no
containers.

## Dependency-mode evidence

All TC-WEB-001 through TC-WEB-036 used the one frozen
`PostgreSQL TestContainer` decision:

| TC IDs | Actual mode | Runtime evidence | Authentication |
|---|---|---|---|
| TC-WEB-001–032 | `testcontainer` | HTTP request to embedded Tomcat; production `Db.open()` used PostgreSQL JDBC against `postgres:16-alpine` at the mapped loopback endpoint | Synthetic local username/password from `DB_USER`/`DB_PASSWORD` |
| TC-WEB-033–036 | `testcontainer` | Real `TerminalSyncDaemon.main` child process; `SELECT 1` heartbeat and `pkg_timeclock$simulate_terminals` function path against the same container | Inherited synthetic `DB_*` values |

There were no `real` Azure dependencies and no mocks/test doubles. Failure
injection disabled PostgreSQL role login while retaining an already-open
control connection, then restored login in `finally`. This exercised production
connection-failure handling without contacting any external database.

## Passing and failing cases

Passing: TC-WEB-001–006, TC-WEB-008, TC-WEB-010–012, TC-WEB-014,
TC-WEB-016–022, TC-WEB-024–026, TC-WEB-028, TC-WEB-030–036.

Failing:

| TC | Frozen expectation | Observed PostgreSQL behavior / conflict |
|---|---|---|
| TC-WEB-007 | Special health metadata uses container `FREE-PDB_1` | PostgreSQL has no per-scenario legacy container metadata; response was `FREEPDB1` |
| TC-WEB-009 | `hoursThisWeek=32.5` | Frozen seed contains 990 minutes in the ISO week, yielding 16.5 hours; all visible seeded days total only 23.5 hours |
| TC-WEB-013 | EMP-1001 M shift returns `OK` | Frozen seed lacks required rotation metadata; derived rotation produced `REST_11H` |
| TC-WEB-015 | EMP-1019 N shift returns `REST_11H` | Frozen seed lacks required rotation metadata; derived rotation produced `OK` |
| TC-WEB-023 | Special simulator returns five events | Trigger and PostgreSQL state are identical to the normal scenario, which deterministically returns three |
| TC-WEB-027 | Hierarchy response contains only the Unicode child row | The outside-in endpoint correctly returns the full hierarchy, including root and other departments |
| TC-WEB-029 | Seven-day alert response omits the 2026-11-26 alert | With frozen application time 2026-12-02, the seeded 2026-11-26 alert is inside the seven-day predicate and is returned |

These are not assertions that can be loosened without changing the frozen
contract. Resolving them requires a re-freeze that supplies missing PostgreSQL
precondition data or corrects internally inconsistent expectations. No frozen
file was modified.

## Artifacts

- Plan: `004-integrationTest/post-migration-plan.md`
- Generated tests: `src/test/java/com/contoso/timeclock/TimeClockPostMigrationIT.java`
- Failsafe report: `target/failsafe-reports/TEST-com.contoso.timeclock.TimeClockPostMigrationIT.xml`

