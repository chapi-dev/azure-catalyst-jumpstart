# Oracle to PostgreSQL - reviewed routines (chapter 13)

The three `PKG_TIMECLOCK` members the conversion tool left as *Not converted*, after review. Compare them with the
files the tool generates in `.github/postgres-migrations/<project>/.../postgres_ddl` on your run.

| File | Original problem | Correction |
|------|------------------|------------|
| `pkg_timeclock_shift_for.sql` | Called `pkg_timeclock_c_epoch()` / `pkg_timeclock_c_rotation()` - the generated constant functions use `$` | Correct names (manual), then Copilot **Fix** kept numeric arithmetic and truncates only the final index (fractional `rotation_seq`) |
| `pkg_timeclock_calc_worked_day.sql` | Duplicated the package constant | Reads `pkg_timeclock$c_shift_minutes()`; `MERGE` became `INSERT ... ON CONFLICT` |
| `pkg_timeclock_clock.sql` | Depended on `LOG_MESSAGE` (not yet converted); `RAISE_APPLICATION_ERROR(-20002)` | SQLSTATE `U0002`, the code the tool assigned to `e_invalid_sequence` |

Behavior checks run in `schema_validation` (test rows removed afterwards): rotation over 8 days = `MMEENN--`; a night
shift 22:00-07:30 = 570 minutes, 480 night, 90 overtime; a duplicate `OUT` is rejected with `U0002`.

> Behavior change: Oracle's `LOG_MESSAGE` used `PRAGMA AUTONOMOUS_TRANSACTION`, so the `WARN` row survived the
> rejected clock event. In PostgreSQL it is rolled back with the exception. Keep it (the application logs the error)
> or log outside the transaction (for example with `dblink`) if the audit trail must survive.
