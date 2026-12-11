# 13b - PL/SQL deep dive: how the business logic moved from Oracle to PostgreSQL

**Goal:** explain, construct by construct, what happened to TimeClock's PL/SQL: what the AI converted on its own,
what GitHub Copilot fixed, what we changed by hand, what behaves differently - and how we proved the result does
the same thing as Oracle.

This is the detail behind [chapter 13](13-oracle-to-postgresql.md), Steps 3-4 and 7. Source files:
[apps/database/oracle/20-plsql.sql](../../apps/database/oracle/20-plsql.sql) (Oracle) and the reviewed routines in
[docs/samples/oracle-conversion](../samples/oracle-conversion/README.md).

## Why PL/SQL is the hard part

Tables, indexes and data move almost mechanically. The business logic does not: in TimeClock the working-time
rules of the hospital - 11 hours of rest between shifts, 48 hours a week, night hours, overtime - live **inside the
database**, in PL/SQL. If a rule changes meaning by one decimal, a nurse is allowed (or refused) a shift she should
not be. So the question is not *"does it compile in PostgreSQL?"* but *"does it decide the same thing?"*.

## What there was to migrate

The schema was built on purpose with the PL/SQL features that usually hurt in a migration:

| Object | Oracle features inside |
|--------|------------------------|
| Package `PKG_TIMECLOCK` (spec + body, **15 members**) | Package constants and a package exception (`PRAGMA EXCEPTION_INIT`), `DETERMINISTIC` functions, cursor `FOR` loops, analytic functions (`LEAD`, `LAG`), `BULK COLLECT` + `FORALL`, `MERGE`, `RAISE_APPLICATION_ERROR`, `NO_DATA_FOUND` handling, `ROWNUM`, `DATE` arithmetic (`* 1440`, `/ 24`), `TRUNC(date, 'IW')`, `COMMIT` inside routines |
| Procedure `LOG_MESSAGE` | `PRAGMA AUTONOMOUS_TRANSACTION` |
| Views `V_ORG_TREE`, `V_EMPLOYEE_WEEK` | `CONNECT BY`, `LEVEL`, `SYS_CONNECT_BY_PATH`, `CONNECT_BY_ISLEAF`; `DECODE`, `SIGN` |
| Materialized view `MV_HOURS_BY_UNIT` | `REFRESH COMPLETE ON DEMAND`, refreshed with `DBMS_MVIEW` |
| 3 triggers, 4 sequences, synonym `CE` | Sequence-fed keys, a synonym the code still uses |
| Scheduler job `JOB_HOURLY_COMPLIANCE` | `DBMS_SCHEDULER`, hourly PL/SQL block |

The package members, grouped by what they do:

| Member | What it does | Called by |
|--------|--------------|-----------|
| `shift_for`, `shift_start` | The 8-day rota (`MMEENN--`): which shift an employee works on a date, and when it starts | Everything below |
| `week_minutes`, `can_work_shift` | **The rule check**: can this employee take this shift without breaking 11 h rest / 48 h week? | Rostering, through the TimeClock API, before assigning a shift |
| `clock` | Records a badge IN/OUT; rejects a duplicate with error `-20002` | Badge terminals, the API (`HTTP 409`) |
| `calc_worked_day`, `recalc_range` | Pairs IN/OUT events, computes worked, night and overtime minutes | The hourly job |
| `check_compliance` | Writes the alerts: short rest, over 48 h, missing clock-out | The hourly job |
| `simulate_terminals` | The lab's badge simulator | Cron on JAVA01 |
| 5 constants, 1 exception | `c_rotation`, `c_epoch`, `c_shift_minutes`, `c_min_rest_h`, `c_max_week_h`, `e_invalid_sequence` | The members |

## How the conversion runs

1. **Microsoft Foundry** hosts the model (`gpt-5.2` here). The VS Code **PostgreSQL extension** (migration project)
   extracts the Oracle schema and sends each object to the model with conversion rules.
2. Every converted object is **compiled in a validation database** (`schema_validation`) before it is marked
   *Converted*. What does not compile, or what the tool cannot vouch for, stays *Not converted*.
3. **GitHub Copilot** works object by object in the Conversion Object Explorer: **Ask** (explain), **Fix** (edit,
   compile and run read-only checks) and **Resolve** (a human marks it reviewed).
4. **Setup** deploys the reviewed objects to the target database, unit by unit.

## Results, step by step

| Stage | Result |
|-------|--------|
| First pass (Foundry model) | **26 of 28 objects (92.9%)** - tables, keys, both `CONNECT BY` views, triggers, sequences, the materialized view and the synonym. In the package: **8 of 15 members**; `LOG_MESSAGE` (autonomous transaction) not converted |
| Not supported | The `DBMS_SCHEDULER` job (reported, not converted) |
| Copilot **Fix**, member by member | Starting with `LOG_MESSAGE` (the others call it). On `shift_for` alone it ran **2,382 checks** (fractions, negatives, date boundaries, nulls) |
| Human review | 3 members needed a decision: `shift_for`, `calc_worked_day`, `clock` (below) |
| Final | **28 of 28 converted**, setup deployed **45 objects** (19 routines), 0 failed |

## Construct by construct: Oracle → PostgreSQL

All the PostgreSQL shown here is what runs in Azure (`pg_dump` of the deployed `timeclock` schema).

### Packages

PostgreSQL has no packages. Each member becomes its own routine in the schema, named `package$member`; the package
state becomes functions.

| Oracle | PostgreSQL |
|--------|------------|
| `pkg_timeclock.clock(...)` | `timeclock."pkg_timeclock$clock"(...)` (a `PROCEDURE`, because it commits) |
| `pkg_timeclock.can_work_shift(...)` | `timeclock."pkg_timeclock$can_work_shift"(...)` (a `FUNCTION`) |
| `c_rotation CONSTANT VARCHAR2(8) := 'MMEENN--'` | `timeclock."pkg_timeclock$c_rotation"()` - an `IMMUTABLE` function |
| `e_invalid_sequence EXCEPTION; PRAGMA EXCEPTION_INIT(..., -20002)` | `timeclock."pkg_timeclock$e_invalid_sequence"()` returns `'U0002'` - a custom SQLSTATE |

Consequence for the application: every call changes name and syntax - `{call pkg_timeclock.clock(?,?,?)}` becomes
`CALL timeclock."pkg_timeclock$clock"(?,?,?)` - and that is part of the code migration (chapter 13, Step 7).

> **Lost on the way:** package-level variables (session state) have no direct equivalent. TimeClock has only
> constants, so nothing was lost here; in an estate with package globals, plan for custom GUCs
> (`set_config`/`current_setting`) or a session table.

### Dates and time

Oracle `DATE` holds a time and is arithmetic in days. The conversion maps it to `timestamp` and rewrites the math:

| Oracle | PostgreSQL |
|--------|------------|
| `DATE` | `timestamp without time zone` |
| `(t_out - t_in) * 1440` (minutes) | `extract(epoch FROM (t_out - t_in)) / 60.0` |
| `TRUNC(d) + 7/24` | `date_trunc('day', d) + interval '7 hours'` |
| `TRUNC(d, 'IW')` (ISO week, Monday) | `date_trunc('week', d)` (also Monday) |
| `SYSDATE` | `timeclock.app_now()` - `LOCALTIMESTAMP`, unless a test session pins the clock |

`app_now()` was added during the application conversion so integration tests are deterministic; it is deployed with
the schema (`timeclock-app-support.sql`).

### Single-row queries and `NO_DATA_FOUND`

In Oracle, `SELECT ... INTO` with no row raises `NO_DATA_FOUND`. In PL/pgSQL it does not - unless you say `STRICT`.
The conversion handled both patterns:

```sql
-- can_work_shift: the exception handler must still fire for an unknown employee -> STRICT
SELECT rotation_seq INTO STRICT v_seq FROM timeclock.employees WHERE employee_no = p_employee_no;
...
EXCEPTION WHEN NO_DATA_FOUND THEN RETURN 'UNKNOWN_EMPLOYEE: ' || p_employee_no;

-- clock: "no previous event" is a normal case -> no STRICT, test FOUND
SELECT ce.event_type INTO v_last FROM timeclock.clock_events ce
 WHERE ce.employee_no = p_employee_no ORDER BY ce.event_time DESC LIMIT 1;   -- was: WHERE ROWNUM = 1
IF NOT FOUND THEN v_last := NULL; END IF;
```

### `MERGE` → `INSERT ... ON CONFLICT`

`calc_worked_day` upserts the day's totals. Oracle `MERGE ... USING (SELECT ... FROM dual)` became:

```sql
INSERT INTO timeclock.worked_days AS w (employee_no, work_date, minutes_worked, night_minutes,
                                        overtime_minutes, incomplete_flag, calculated_date)
VALUES (p_employee_no, v_day_start, v_minutes, v_night,
        greatest(0::numeric, v_minutes - c_shift_minutes), v_incomplete, CURRENT_TIMESTAMP)
ON CONFLICT (employee_no, work_date) DO UPDATE SET
  minutes_worked = EXCLUDED.minutes_worked, night_minutes = EXCLUDED.night_minutes,
  overtime_minutes = EXCLUDED.overtime_minutes, incomplete_flag = EXCLUDED.incomplete_flag,
  calculated_date = EXCLUDED.calculated_date;
```

It needs a unique key on `(employee_no, work_date)` - the primary key `pk_worked_days` of the source schema, so the conversion could rely on it.

### `BULK COLLECT` + `FORALL` → one set-based statement

Oracle's rule 1 in `check_compliance` loaded the alerts into a collection and inserted them with `FORALL`. PL/pgSQL
has no bulk binding; the conversion did the better thing in PostgreSQL - a single `INSERT ... SELECT`:

```sql
INSERT INTO timeclock.compliance_alerts (employee_no, alert_date, rule_code, detail)
SELECT q.employee_no, date_trunc('day', q.event_time), 'REST_11H',
       'Only ' || round(extract(epoch FROM (q.event_time - q.prev_out)) / 3600.0, 1) || 'h rest before clock-in at '
       || to_char(q.event_time, 'YYYY-MM-DD HH24:MI')
  FROM (SELECT ce.employee_no, ce.event_type, ce.event_time,
               lag(CASE WHEN ce.event_type = 'OUT' THEN ce.event_time END)      -- was: LAG(DECODE(...))
                 OVER (PARTITION BY ce.employee_no ORDER BY ce.event_time) AS prev_out
          FROM timeclock.clock_events ce) q
 WHERE q.event_type = 'IN' AND q.prev_out IS NOT NULL
   AND extract(epoch FROM (q.event_time - q.prev_out)) / 3600.0 < c_min_rest_h
   AND q.event_time >= v_from_day AND q.event_time < v_to_excl;
```

### Errors: `RAISE_APPLICATION_ERROR` → SQLSTATE

```sql
-- Oracle
RAISE_APPLICATION_ERROR(-20002, 'Invalid sequence: ' || p_employee_no || ' is already clocked ' || LOWER(p_event_type));
-- PostgreSQL
RAISE EXCEPTION 'Invalid sequence: % is already clocked %', p_employee_no, lower(p_event_type) USING ERRCODE = 'U0002';
```

The Java code that turned error `20002` into `HTTP 409` now checks the SQLSTATE: `"U0002".equals(e.getSQLState())`.

### `CONNECT BY` → `WITH RECURSIVE`

```sql
-- Oracle
SELECT ..., LEVEL AS depth, SYS_CONNECT_BY_PATH(code, '/') AS path, CONNECT_BY_ISLEAF AS is_leaf
  FROM org_units START WITH parent_id IS NULL CONNECT BY PRIOR unit_id = parent_id;

-- PostgreSQL (deployed view, shortened)
WITH RECURSIVE org_tree AS (
  SELECT ou.*, 1 AS depth, ARRAY[ou.unit_id] AS path_ids, '/' || ou.code AS path
    FROM timeclock.org_units ou WHERE ou.parent_id IS NULL
  UNION ALL
  SELECT c.*, p.depth + 1, p.path_ids || c.unit_id, p.path || '/' || c.code
    FROM timeclock.org_units c JOIN org_tree p ON p.unit_id = c.parent_id
   WHERE NOT (c.unit_id = ANY (p.path_ids)))                  -- cycle guard, like Oracle's NOCYCLE
SELECT ..., CASE WHEN EXISTS (SELECT 1 FROM timeclock.org_units ch WHERE ch.parent_id = t.unit_id ...)
                 THEN 0 ELSE 1 END AS is_leaf
  FROM org_tree t;
```

`LEVEL` became a counter, `SYS_CONNECT_BY_PATH` a concatenated path, `CONNECT_BY_ISLEAF` an `EXISTS`, and the
converter added a cycle guard Oracle's version did not have.

### Smaller mappings

| Oracle | PostgreSQL |
|--------|------------|
| `NVL(a, b)` | `COALESCE(a, b)` |
| `DECODE(SIGN(x), 1, 'OVER_48H', ...)` | `CASE WHEN x > 0 THEN 'OVER_48H' ... END` |
| `NUMBER`, `VARCHAR2` | `numeric`, `varchar` |
| `FROM dual` | No `FROM` |
| Synonym `CE` | View `timeclock.ce` over `clock_events` |
| Trigger filling the key from a sequence | `BEFORE INSERT` trigger function with `nextval('timeclock.seq_clock')` - kept as is; an `IDENTITY` column would be the idiomatic PostgreSQL choice |
| Materialized view + `DBMS_MVIEW.REFRESH` | `CREATE MATERIALIZED VIEW` + `REFRESH MATERIALIZED VIEW` |
| `DETERMINISTIC` | `IMMUTABLE` (pure functions) or `STABLE` (they read tables) |

### `DBMS_SCHEDULER` → `pg_cron`

Not converted by the tool. `Complete-TimeclockSchema.ps1` recreates it: the job's PL/SQL block becomes a procedure,
scheduled with `pg_cron` (enabled by `Enable-PostgresExtensions.ps1`):

```sql
CREATE OR REPLACE PROCEDURE timeclock.job_hourly_compliance() LANGUAGE plpgsql AS $$
BEGIN
  CALL timeclock."pkg_timeclock$recalc_range"(timeclock.app_now() - interval '2 days', timeclock.app_now());
  CALL timeclock."pkg_timeclock$check_compliance"(timeclock.app_now() - interval '2 days', timeclock.app_now());
  REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit;
END $$;

SELECT cron.schedule('job_hourly_compliance', '0 * * * *', 'CALL timeclock.job_hourly_compliance()');
```

It is a procedure called at top level because the routines `COMMIT` - PostgreSQL only allows transaction control
there.

### Transactions: the one real behavior change

Two Oracle habits do not exist in PostgreSQL:

1. **Autonomous transactions.** `LOG_MESSAGE` used `PRAGMA AUTONOMOUS_TRANSACTION`, so its log row was committed
   even if the caller failed. In PostgreSQL it is a normal function: when `clock` rejects a duplicate badge, the
   `WARN` row is **rolled back with the error**. We accepted it (the application logs the error itself). If the
   audit trail must survive, write it outside the transaction (`dblink` to the same database, or the extension
   `pg_background` where available).
2. **Committing from anywhere.** Oracle's function `simulate_terminals` called the procedure `clock`, which commits.
   A PostgreSQL function cannot run a procedure that commits, so the converted `simulate_terminals` **inserts the
   events itself**. Its own check (`v_last`) already prevents duplicates, so the result is the same.

## The three members a human decided

The files, with the Oracle source as a comment, are in
[docs/samples/oracle-conversion](../samples/oracle-conversion/README.md).

| Member | What was wrong | What we did |
|--------|----------------|-------------|
| `shift_for` | Called `pkg_timeclock_c_epoch()` - the constant functions are named with `$` | Fixed the names by hand; Copilot **Fix** then kept numeric arithmetic and truncated only the final index, so a fractional `rotation_seq` behaves like Oracle |
| `calc_worked_day` | Re-declared the package constant instead of reading it | Reads `pkg_timeclock$c_shift_minutes()`; `MERGE` → `INSERT ... ON CONFLICT` |
| `clock` | Depended on `LOG_MESSAGE` (not converted yet) and on error `-20002` | SQLSTATE `U0002`, the code the tool assigned to `e_invalid_sequence` |

`shift_for` side by side:

```sql
-- Oracle
RETURN SUBSTR(c_rotation, MOD(MOD(TRUNC(p_date) - c_epoch + p_rotation_seq, 8) + 8, 8) + 1, 1);

-- PostgreSQL
v_idx := trunc(mod(mod((date_trunc('day', p_date)::date - timeclock."pkg_timeclock$c_epoch"()::date)
                       + p_rotation_seq, 8) + 8, 8) + 1)::int;
RETURN substr(timeclock."pkg_timeclock$c_rotation"(), v_idx, 1);
```

## What "Converted" did not catch

Compiling is not the same as behaving the same. Three findings came **after** every object said *Converted*:

| Finding | How it showed up | Fix |
|---------|------------------|-----|
| `simulate_terminals` failed at run time: `record "e" is not assigned yet` - the loop variable `e` shadowed the table alias `e` | It compiled, so it was *Converted*; the integration tests the modernization agent wrote failed on it | Loop variable renamed (`employee_row`), redeployed with `timeclock-app-support.sql` |
| `can_work_shift` said `only 8.0h rest`, Oracle `only 8h rest` (and `47.0h` vs `47h`) | `Compare-OracleToPostgres.ps1`: same decision for every employee, different text for **94** of them. Oracle `NUMBER`-to-text drops trailing zeros; `numeric` keeps its scale | Messages go through `timeclock.ora_number_to_text()` (a helper Copilot **Fix** had written in the validation database but setup never deployed) |
| The `WARN` row of a rejected badge is no longer kept | Reading the conversion notes on `LOG_MESSAGE` | Accepted, documented (see *Transactions*) |

One review note that is not a bug: the converted `check_compliance` re-declares the 11 h / 48 h limits as local
constants instead of calling `pkg_timeclock$c_min_rest_h()` / `c_max_week_h()`. Same values today, two places to
change tomorrow - worth a follow-up.

## How we proved it does the same thing

Four layers, each catching what the previous one could not:

| Layer | What it checks | Result |
|-------|----------------|--------|
| 1. Copilot **Fix** checks | Each routine compiles and returns sensible values on edge cases (validation database) | 2,382 checks on `shift_for` |
| 2. Behavior checks | Known cases run in `schema_validation`: 8-day rotation = `MMEENN--`; a 22:00-07:30 night shift = 570 min, 480 night, 90 overtime; a duplicate `OUT` is rejected with `U0002` | Pass |
| 3. Integration tests | 36 API scenarios against a disposable `postgres:17` with the deployed contract (`run-integration-tests.ps1`) | 36 of 36 - and they found the `simulate_terminals` bug |
| 4. **Side by side with Oracle** | `Compare-OracleToPostgres.ps1` runs the same logic in both databases on the same migrated data: `week_minutes` (3 dates), `can_work_shift` (M/E/N on 2 dates), the 8-day `shift_for` rotation for all 120 employees, plus `v_org_tree` and `v_employee_week` | First run: 94 text differences (formatting). After the fix: **1,263 values compared, 0 differences** |

Data equivalence is checked separately (`Test-OracleDataMigration.ps1`): row counts per table after DMS, sequences
moved past the highest key, `mv_hours_by_unit` refreshed (54 rows, as in Oracle).

Layer 4 is the one that matters: only comparing against the real Oracle, on real data, proves equivalence. Tests
written by an AI without Oracle to observe can only prove the code is consistent with itself.

## For a real PL/SQL estate

What TimeClock exercised, and what to look for first in a customer's code:

| Area | Risk | Approach |
|------|------|----------|
| Packages with **global variables** | Session state has no direct equivalent | Custom GUCs or a session table; redesign if the state is shared |
| **Autonomous transactions** | Logs and audits rolled back | `dblink` / `pg_background`, or move logging to the application |
| `COMMIT` inside functions, nested calls | Not allowed in PostgreSQL functions | Procedures called at top level; restructure call chains |
| `DBMS_*` / `UTL_*` (`UTL_FILE`, `UTL_HTTP`, `DBMS_LOB`, `DBMS_JOB`, `DBMS_SCHEDULER`, mail) | No equivalent or partial (`orafce` covers some) | `pg_cron`, Azure services (Storage, Functions, Logic Apps), application code |
| Dynamic SQL (`EXECUTE IMMEDIATE`, `DBMS_SQL`) | Strings the converter cannot see into | `EXECUTE format(...)`; test every path |
| Exceptions and error codes | Applications match Oracle error numbers | Map to SQLSTATEs; change the application in the same release |
| `DATE`, `NUMBER`, empty string = `NULL` | Silent differences in results and text | Side-by-side comparison on real data |
| Performance | Row-by-row loops, hints, optimizer differences | Set-based rewrites (as `BULK COLLECT` → `INSERT ... SELECT`); compare plans and timings |

The recipe that worked here, in order:

1. Let the **Foundry** model convert everything (92.9% on the first pass).
2. Use **Copilot Fix** member by member, starting with the routines the others call.
3. **Review** what Fix cannot prove, and **Resolve** it consciously - including behavior changes you accept.
4. Deploy, then run the **application's tests** against PostgreSQL.
5. **Compare against Oracle on real data** before cutover - and fix what only that comparison finds.

## Files

| File | What |
|------|------|
| [apps/database/oracle/20-plsql.sql](../../apps/database/oracle/20-plsql.sql) | The original PL/SQL |
| [docs/samples/oracle-conversion](../samples/oracle-conversion/README.md) | The three reviewed members, with the Oracle source |
| [apps/database/postgres/timeclock-app-support.sql](../../apps/database/postgres/timeclock-app-support.sql) | Post-conversion fixes deployed with the schema (`app_now`, `simulate_terminals`, `ora_number_to_text`, `can_work_shift`, the job procedure) |
| [scripts/Complete-TimeclockSchema.ps1](../../scripts/Complete-TimeclockSchema.ps1) | `search_path`, `pg_cron` job, app-support SQL |
| [scripts/Compare-OracleToPostgres.ps1](../../scripts/Compare-OracleToPostgres.ps1) | The side-by-side comparison |
| [scripts/Test-OracleDataMigration.ps1](../../scripts/Test-OracleDataMigration.ps1) | Row counts, sequences, materialized view after DMS |
| Branch `modernize/timeclock-postgres`, `apps/contoso-timeclock-java/database/postgres/timeclock-schema.sql` | `pg_dump` of the deployed schema |
