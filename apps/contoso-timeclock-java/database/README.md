# Database contracts for the Oracle -> PostgreSQL application conversion (chapter 13)

- `postgres/timeclock-schema.sql` - `pg_dump --schema-only -n timeclock` of the deployed target (after the VS Code
  schema conversion, Copilot review and `Complete-TimeclockSchema.ps1`). Package members are routines named
  `pkg_timeclock$<member>`; the Oracle synonym `CE` became the view `timeclock.ce`.
- `oracle/` - the original Oracle schema and PL/SQL (`apps/database/oracle` in `main`).

Schema only - no data. Read by the Modernize CLI through `.github/modernize/oracle-postgres.json`.
