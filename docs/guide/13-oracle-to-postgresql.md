# 13 - Oracle to Azure Database for PostgreSQL

**Goal:** move the TIMECLOCK Oracle database (schema + data) to **Azure Database for PostgreSQL flexible server**,
as recommended by the Azure Catalyst assessment (chapter 05), using Microsoft's AI-assisted tooling: the
**schema conversion** in the VS Code PostgreSQL extension and **Azure Database Migration Service** for the data.
Then the TimeClock code moves from Oracle to PostgreSQL (chapter 12 branch) and runs in Azure.

## Decision - which PostgreSQL

| | **Azure Database for PostgreSQL flexible server** | Azure HorizonDB |
|--|--|--|
| Recommended by | **The Azure Catalyst assessment** (103.71 USD/month, chapter 05) | - (newer, AI-ready PostgreSQL service) |
| Region | **Spain Central** - next to SQL MI and Rostering | Not in Spain Central (Sweden Central, West Europe...) |
| Schema conversion (VS Code + Foundry) | Yes | Yes |
| Data migration (DMS, offline) | Yes | Yes |

The lab follows the assessment: **flexible server in Spain Central**. Every step below also works with HorizonDB
(same tooling); only the region and the endpoint change.

## What the source contains

Schema **TIMECLOCK** in the pluggable database **FREEPDB1** (Oracle Database 23ai Free) - a realistic mix of
Oracle-only features for the conversion to deal with:

| Objects | Oracle features to convert |
|---------|---------------------------|
| 7 tables, 2 indexes, 4 sequences, 3 `BEFORE INSERT` triggers | Sequence + trigger identity pattern |
| Package `pkg_timeclock` (spec + body), procedure `log_message` | `BULK COLLECT`, `FORALL`, `MERGE INTO`, `PRAGMA AUTONOMOUS_TRANSACTION`, `DBMS_*` |
| Views `v_org_tree`, `v_employee_week` | `CONNECT BY` hierarchy, `DECODE`, `NVL`, `ROWNUM` |
| Materialized view `mv_hours_by_unit`, synonym `ce`, scheduler jobs | Refresh, synonyms, `DBMS_SCHEDULER` |
| 25 x `SYSDATE` | Date/time semantics |

Source scripts: [apps/database/oracle](../../apps/database/oracle).

## The AI behind the schema conversion - deploy the model first

The automated conversion is **not** done by your local GitHub Copilot session. The extension uses two different AI
services, and **the conversion one must be deployed in your subscription before you start**:

| What | AI used | Requirement |
|------|---------|-------------|
| **Bulk conversion** - extract the Oracle DDL, convert every object, compile it in the validation database, produce the conversion report | **Microsoft Foundry**, deployment of **`gpt-5.2`** | Documented requirement of the tool ([AI model requirements](https://learn.microsoft.com/azure/postgresql/migrate/oracle-conversions-schema/schema-conversions-tutorial#ai-model-requirements)) - no other model is offered in the wizard |
| **Ask / Fix** - explain or correct one object in Conversion Object Explorer | **GitHub Copilot** (your normal sign-in) | Copilot license |

Signing in to Copilot does not configure Foundry, and a Foundry key does not sign you in to Copilot. Recommendations:

- **Deploy `gpt-5.2` in a Microsoft Foundry (AI Services) resource** - deployment type **GlobalStandard**; this lab
  uses `aif-catjs-<nnnn>` in Sweden Central, deployment name `gpt-52`, capacity 100K TPM (a rate limit, not a
  fixed cost). Check model availability per region:
  `az cognitiveservices model list -l <region> --query "[?model.name=='gpt-5.2']"`.
- **Use Microsoft Entra ID, not keys**: give your account the **Foundry User** role on the resource. In the wizard
  select Entra ID authentication. (Key-based auth is often disabled by tenant policy.)
- **Endpoint**: the resource endpoint, e.g. `https://aif-catjs-<nnnn>.cognitiveservices.azure.com/` - not a project
  URL, no inference route or `api-version`.
- **Cost**: tokens only - for a schema this size, cents. No charge for the extension itself.
- **Data handling**: the Oracle DDL (not row data) is sent to your own Foundry deployment; review the
  [data-handling FAQ](https://learn.microsoft.com/azure/postgresql/migrate/oracle-conversions-schema/schema-conversions-faq).

> **Without Foundry?** You can convert the DDL scripts with GitHub Copilot or the modernization agent alone, but you
> lose discovery, compile validation against PostgreSQL, the conversion report and Conversion Object Explorer.

## Step 1 - Create the target (scripted)

```powershell
./scripts/New-PostgresTarget.ps1
```

| Created | Details |
|---------|---------|
| Flexible server `psql-catjs-<nnnn>` | PostgreSQL 17, **Burstable B2s** (Spain Central offers B1ms/B2s in the Burstable tier), 32 GB, Entra ID + password authentication |
| Databases | `timeclock` (target) and `schema_validation` (empty, owned by the conversion tool - it drops and recreates matching schemas) |
| Firewall | Your public IP and the lab NAT gateway IP |
| Private endpoint | In the lab VNet (`vnet-catjs`, Sweden Central) + `privatelink.postgres.database.azure.com` zone - private path for DMS |
| Microsoft Foundry | `aif-catjs-<nnnn>`, deployment `gpt-52` (`gpt-5.2`), **Foundry User** for you |
| Oracle reachable from Azure | Port forward on the Hyper-V host `10.10.1.4:1521 -> ORA01 192.168.100.32:1521` + NSG rule for 1521 from the VNet |
| DMS network access | Network Contributor on `vnet-catjs` and Private DNS Zone Contributor on the PostgreSQL zone for the *Azure OSS Database Migration Service* and *... Network Integration* principals (private connectivity) |
| Oracle grants for `timeclock` | `SELECT_CATALOG_ROLE`, `SELECT ANY DICTIONARY`, `SYS.ARGUMENT$`, `V$RESOURCE_LIMIT` (conversion tool Discovery) and `FLASHBACK ANY TABLE`, `EXECUTE ON SYS.DBMS_FLASHBACK` (DMS snapshot reads - required even for the schema owner); new labs get them from `00-users.sql` |

Then enable the PostgreSQL extensions the conversion tool recommends (it checks for them in the validation step):

```powershell
./scripts/Enable-PostgresExtensions.ps1
```

It allowlists `orafce`, `uuid-ossp`, `pgcrypto`, `pg_trgm`, `tablefunc`, `fuzzystrmatch`, `postgis`,
`postgis_topology`, `postgis_tiger_geocoder`, `pg_partman`, `pg_stat_statements`, `plpgsql_check`, `dblink` and
`pg_cron` (`azure.extensions`), sets `cron.database_name = timeclock` (restart only when it changes) and creates them
in `schema_validation` and `timeclock`. `orafce` supplies Oracle-compatible functions for converted code; `pg_cron`
replaces the `DBMS_SCHEDULER` job.

The admin password is saved to `~/.azure-catalyst-jumpstart/postgres.json` (never committed); endpoints are added to
`migration-target.json`.

## Step 2 - Conversion workstation inside the "datacenter"

The conversion tool must reach the Oracle source, the validation database and Foundry. ORA01 only exists inside the
nested lab network, so - as in a real project - run Visual Studio Code on a machine in the datacenter: the
**Hyper-V host**, through Azure Bastion.

```powershell
./scripts/Install-ConversionWorkstation.ps1
```

It installs VS Code, the PostgreSQL extension (shortcut *VS Code - Oracle conversion* on the host desktop) and the
`psql` 17 client the deployment step needs (plus the Visual C++ runtime it depends on). Open the shortcut through
Bastion and sign in to GitHub Copilot and Azure in VS Code.

### Connect the tool

1. Open the folder `C:\Lab\oracle-conversion` in VS Code and **Trust** it (Restricted Mode blocks the extension).
2. PostgreSQL panel > **Add connection** `pg-validation` to the flexible server, database `schema_validation`,
   user `pgadmin` (password in `LAB-CONNECTIONS.txt` on the host desktop) > **Test** > **Save & Connect**.

   ![PostgreSQL connection](../images/13/02-pg-validation-connection.png)

   ![Connected - timeclock and schema_validation databases](../images/13/03-pg-connected-databases.png)

3. **Migrations > + Create Migration Project**, name `timeclock-oracle-to-pg`. The tool lists what it needs:
   Oracle connection, schemas, a Foundry endpoint and an existing PostgreSQL connection.

   ![Migration project setup](../images/13/04-migration-project-setup.png)

4. **Connect to Oracle**: host `192.168.100.32`, port `1521`, service `FREEPDB1`, user `timeclock`, lab password >
   **Load Schemas** > `TIMECLOCK`.

   ![Oracle connected, TIMECLOCK schema](../images/13/06-oracle-connected-schema.png)

   > `ORA-01017: invalid credential` here usually means a trailing space was pasted with the password - use the eye
   > icon to check it.

### Discovery

**Next: Discovery** checks the source permissions and inventories the schema before extracting any DDL: 38 objects
discovered, 27 to be extracted, 11 excluded, 0 invalid.

The first run showed 1/5 permission checks: an application schema owner normally has no dictionary access.
`New-PostgresTarget.ps1` grants them (see Step 1); click **Refresh Discovery** after running it.

![Discovery - permission checks passed](../images/13/08-discovery-5of5.png)

**Supported object types** - what gets converted and what does not:

![Discovery - object types](../images/13/09-discovery-object-types.png)

| Result | Objects |
|--------|---------|
| To be extracted (27) | 7 tables, 5 foreign keys, 2 views (`CONNECT BY`), 2 indexes, `PKG_TIMECLOCK`, 1 procedure, 3 triggers, 4 sequences, 1 materialized view, 1 synonym |
| Excluded (11) | 9 indexes and 1 table that Oracle creates itself (primary/unique key indexes, the materialized view container table) - they come back with the constraints and the materialized view |
| Not supported (1) | The `DBMS_SCHEDULER` job - recreated with `pg_cron` after the conversion |

Tick *I have reviewed the objects...* and continue.

### Schema validation database

The tool compiles every converted object in an empty database before you deploy anything. It supports both
**Azure HorizonDB** (selected by default) and **Azure Database for PostgreSQL flexible server**.

![Validation target type](../images/13/10-validation-target-type.png)

Select **flexible server** > connection `pg-validation` > **Load Databases** > `schema_validation`. The checks run
automatically: server compatibility passes; the extension check lists 13 recommended extensions.

![Missing extensions](../images/13/12-validation-missing-extensions.png)

You can continue without them, but converted code that relies on them (for example `orafce` functions) would need
manual changes. Run `./scripts/Enable-PostgresExtensions.ps1` (Step 1) and click **Check again**. Tick the
acknowledgment - matching schemas in `schema_validation` are dropped and recreated on every run.

![All extensions installed](../images/13/13-validation-all-installed.png)

### Microsoft Foundry model

The tool recommends 500K TPM; the lab's 100K deployment is enough for this schema (a few minutes). Use
**Microsoft Entra ID** - no API key:

| Field | Value |
|-------|-------|
| Model name | `gpt-5.2` |
| Endpoint | `foundryEndpoint` from `migration-target.json` |
| Authentication | Microsoft Entra ID, your account, your tenant (needs the **Foundry User** role - Step 1) |
| Deployment name | `gpt-52` (the deployment, not the model) |

**Test Microsoft Foundry Connection** > **Create Migration Project**.

![Foundry test OK](../images/13/15-foundry-test-ok.png)

The project offers **Schema Conversion** and **Application Migration (Preview)** (converts SQL embedded in
application code - used later for TimeClock).

![Project created](../images/13/16-project-created.png)

## Step 3 - Convert

**Start Conversion** runs extraction and the AI conversion, compiling every object in `schema_validation`. Result for
TimeClock: **26 of 28 objects converted (92.9%)** in a few minutes - tables, foreign keys, the `CONNECT BY` views,
triggers, sequences, the materialized view and the synonym.

![Conversion report](../images/13/17-conversion-report.png)

![Objects by type](../images/13/18-report-objects-by-type.png)

PostgreSQL has no packages: each package member becomes its own routine (`pkg_timeclock$clock`), constants become
`IMMUTABLE` functions and the package exception becomes a SQLSTATE. 8 of the 15 `PKG_TIMECLOCK` members converted on
the first pass; `LOG_MESSAGE` (autonomous transaction) did not.

![Package members](../images/13/19-report-pkg-members.png)

> **PL/SQL in detail:** construct-by-construct mapping, the members a human decided, what *Converted* did not
> catch and how equivalence was proven: [13b - PL/SQL deep dive](13b-plsql-deep-dive.md).

## Step 4 - Review with Copilot: Ask, Fix, Resolve

The HTML report is read-only. Go back to the project > **Review conversion summary** > **Conversion object
explorer** - every object has **Ask** (explain), **Fix** (Copilot corrects, compiles and checks it) and, when not
converted, **Resolve** (you mark it converted after review).

![Conversion summary](../images/13/21-conversion-summary.png)

![Conversion object explorer](../images/13/22-conversion-object-explorer.png)

1. Expand **PKG_TIMECLOCK** (`>`) and run **Fix** on each **member**, starting with `LOG_MESSAGE` (others call it).
   Fix on the package row itself does nothing - there is no single PostgreSQL object to validate.

   ![Package members with Fix](../images/13/26-package-members-fix.png)

2. When Fix asks for the validation database, a picker opens **at the top of the window**: select
   `pg-validation / schema_validation`. Fix waits there until you choose.
3. Fix runs an agent with the extension's migration tools: it reads the conversion notes, edits the generated file,
   compiles it and runs read-only checks. For `shift_for` it ran **2,382 checks** (fractions, negatives, date
   boundaries, nulls) and improved the manual correction.

   ![Fix on shift_for](../images/13/29-fix-shift-for-copilot-ok.png)

4. Fix leaves an object *Not converted* when it cannot prove the behavior matches Oracle. Review it (or test it) and
   click **Resolve**. Resolve also moves the reviewed file out of `postgres_ddl/_drafts`.

The three routines that needed review, the corrections and the behavior tests are in
[docs/samples/oracle-conversion](../samples/oracle-conversion/README.md). Result: **28 of 28 converted**.

![All converted](../images/13/31-all-converted.png)

> **Behavior change to accept:** Oracle's `LOG_MESSAGE` used an autonomous transaction, so its `WARN` row survived
> a rejected clock event; in PostgreSQL it is rolled back with the exception.

## Step 5 - Deploy to the target database

**Conversion summary** > **Setup instruction** generates `setup/` (`setup.ps1`, `setup.sh`, instructions) next to
`convert/` in the project folder. It deploys unit by unit, each in its own transaction, keeps a journal so it can be
resumed, and writes reports.

![Setup instructions](../images/13/33-setup-instructions.png)

In a VS Code terminal on the host:

```powershell
$env:Path += ';C:\Tools\pgsql\bin'   # only if psql is not found (PATH changed after the session started)
cd "C:\Lab\oracle-conversion\.github\postgres-migrations\timeclock-oracle-to-pg\artifacts\oracle\TIMECLOCK\setup"
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -DbHost <postgresFqdn> -User pgadmin -DatabaseMode existing -Dbname timeclock
```

> If setup stops with *the DDL package changed after setup was generated*, the setup folder predates your
> **Resolve** edits: rename `setup/` (no deployment has run, so there is no journal to keep), click **Refresh** and
> **Setup instruction** again.

Result: **exit code 0, 45 objects deployed, 0 not deployed** - 7 tables, 4 sequences, 11 indexes, 3 views (one
replaces the synonym), the materialized view, 19 routines and 3 triggers.

![Setup deployed](../images/13/35-setup-deployed.png)

Then the post-deployment steps the tool leaves to you:

```powershell
./scripts/Complete-TimeclockSchema.ps1
```

| Step | Why |
|------|-----|
| `ALTER DATABASE timeclock SET search_path = "$user", timeclock, public, ...` | Converted code names objects without the schema, as Oracle did; in *existing* mode setup prints the statement instead of running it |
| `timeclock.job_hourly_compliance()` + `pg_cron` job every hour | Replaces the Oracle `DBMS_SCHEDULER` job `JOB_HOURLY_COMPLIANCE` (not converted): recalculates two days, checks compliance, refreshes `mv_hours_by_unit`. It is a procedure because the routines commit - a top-level `CALL` allows it |

## Step 6 - Migrate the data with Azure Database Migration Service

The conversion tool moves structure only (*"It doesn't migrate table rows"*). Data goes with **DMS**, offline: a
point-in-time snapshot, so every writer stops first - the cutover window of a real migration.

### Freeze the source

```powershell
./scripts/Start-OracleDataCutover.ps1 -ResetTarget
```

| Action | Where |
|--------|-------|
| Stop TimeClock (`tomcat8`) and the badge terminal simulator | JAVA01 |
| Disable `JOB_HOURLY_COMPLIANCE` (database and listener stay up - DMS reads from them) | ORA01 |
| Pause the `pg_cron` job, empty the target tables (`-ResetTarget`) | PostgreSQL |
| Print Oracle row counts to compare after the copy | both |

Source counts in this lab: `clock_events` 11,010, `worked_days` 5,532, `employees` 120, `app_log` 116,
`compliance_alerts` 100, `org_units` 9, `badge_terminals` 7. `-Undo` restarts the Oracle side if you abandon.

> Leave the wave step *Mark unsupported workloads as migrated outside...* in **Needs action** until Oracle, Rostering
> and TimeClock all run in Azure - approving it now would record a migration that has not happened yet.

### Create the migration service

Portal > **Azure Database Migration Service** > **Create** > Source **Oracle**, Target **Azure Database for
PostgreSQL** > **Database Migration Service**. Resource group `rg-catjs-migrated`, region **Sweden Central** (DMS for
Oracle is not offered in Spain Central; the lab VNet with Oracle and the PostgreSQL private endpoint is in Sweden
Central), name `dms-catjs-oracle`.

![DMS created](../images/13/36-dms-created.png)

**Start migrations** > Oracle, *On-premises server*, flexible server, **Offline**.

![Migration scenario](../images/13/37-dms-scenario.png)

**Network** > **Private access**: VNet `vnet-catjs` (Sweden Central), private DNS zone
`privatelink.postgres.database.azure.com`, **Use source network settings** for the target (same VNet) >
**Set up runtime**. Keep the tab open.

![Network](../images/13/38-dms-network.png)

> *The migration runtime could not be provisioned* - the portal shows nothing else. The migration resource has the
> cause (`az rest --method get --url .../databaseMigrationServices/dms-catjs-oracle/migrations?api-version=2026-11-01-preview`):
> *could not read virtual network ... (access denied)*. DMS peers its runtime network with yours using the
> **Azure OSS Database Migration Service Network Integration** and **Azure OSS Database Migration Service**
> first-party principals - not the classic *Azure Database Migration Service* one - which need **Network Contributor** on the VNet and
> **Private DNS Zone Contributor** on the zone. `New-PostgresTarget.ps1` grants both (Step 1); then retry.

![Runtime failed](../images/13/39-dms-runtime-failed.png)

When the runtime is ready (about 5 minutes; an idle runtime is deprovisioned after a while, so do not stop halfway):

![Runtime ready](../images/13/40-dms-runtime-ok.png)

| Tab | Value |
|-----|-------|
| **Source** | Host `10.10.1.4` (the Hyper-V host forwards 1521 to ORA01), port `1521`, service `FREEPDB1`, user `timeclock`, **TCP** (the lab Oracle has no TCPS listener - use TCPS in production) |
| **Target** | Spain Central, `psql-catjs-2954`, user `pgadmin` (password login, not the Entra admin) - resolves to the private endpoint |
| **Schemas** | `TIMECLOCK` -> database `timeclock`, schema `timeclock` |
| **Settings** | `azure.migration_truncate_target_tables` = **On** (a retry does not duplicate rows) |

![Source connected](../images/13/41-dms-source-ok.png)

![Target connected](../images/13/42-dms-target-ok.png)

![Schema mapping](../images/13/43-dms-schemas.png)

**Review** > **Migrate**. DMS first runs pre-migration validations. The blocker in this lab was
`FlashbackPrivilegeCheck` (fixed in Step 1); the warnings to note: sequences are not synchronized, materialized views
do not refresh themselves, time zone regions are not preserved.

Result: **Succeeded in 1 min 40 s** - 10 of 10 instance validations, the `TIMECLOCK` data copied in **10 seconds**, then indexes rebuilt.

![Migration started](../images/13/45-dms-started.png)

![Migration succeeded - 1 min 40 s, 10 of 10 validations, data copied in 10 s](../images/13/46-dms-succeeded.png)

### Validate and finish the cutover

```powershell
./scripts/Test-OracleDataMigration.ps1
```

| Table | Oracle | PostgreSQL |
|-------|-------:|-----------:|
| `clock_events` | 11,010 | 11,010 |
| `worked_days` | 5,532 | 5,532 |
| `employees` | 120 | 120 |
| `app_log` | 116 | 116 |
| `compliance_alerts` | 100 | 100 |
| `org_units` | 9 | 9 |
| `badge_terminals` | 7 | 7 |

It also moves each sequence past the highest migrated key (`seq_clock` -> 12,560 - otherwise the next clock event
collides with a migrated one), refreshes `mv_hours_by_unit` (54 rows, same as Oracle) and resumes the `pg_cron` job.
Oracle stays frozen: the application moves to PostgreSQL next.

## Step 7 - TimeClock application code to PostgreSQL (Modernize CLI)

The database is on PostgreSQL; the application still speaks Oracle: the `ojdbc8` driver, `jdbc:oracle:` URLs,
`SYSDATE` / `ROWNUM` / `CONNECT BY` / `dual`, calls to `pkg_timeclock.clock`, and `ORA-20002` mapped to HTTP 409.
The **Modernize CLI** (the modernization agent of chapter 12) has an Oracle-to-PostgreSQL application task,
`migration-oracle-to-postgresql-app-java` (preview). It works offline from the source code plus optional DDL
"contracts", and validates against **disposable PostgreSQL containers** (Docker) with synthetic data - never against
the real database.

Prerequisites on the workstation: Modernize CLI, JDK 21 + Maven, **Node.js 22+**, **Docker** running.

### Prepare the branch and the contracts

Work on a new branch from the modernized TimeClock (a separate worktree keeps `main` free for docs):

```powershell
git worktree add -b modernize/timeclock-postgres ..\catjs-timeclock-pg origin/modernize/timeclock
```

Give the agent the deployed target schema and the original Oracle source, in `apps/contoso-timeclock-java`:

| File | Content |
|------|---------|
| `database/postgres/timeclock-schema.sql` | `pg_dump --schema-only -n timeclock` of the deployed database (a `postgres:17` container runs `pg_dump`) - 40 objects incl. `pkg_timeclock$<member>` routines and the `ce` view |
| `database/oracle/10-schema.sql`, `20-plsql.sql` | Original Oracle schema and PL/SQL |
| `.github/modernize/oracle-postgres.json` | `{"postgres-ddl-folder": "database\\postgres", "oracle-ddl-folder": "database\\oracle", "oracle-schema": "TIMECLOCK", "options": ["tests"]}` |

Commit before assessing - conversion requires a clean, committed baseline.

### Assess (Full analysis)

The Oracle-to-PostgreSQL assessment only runs with **Full analysis** (`analysisCoverage: full`):

```powershell
"analysisCoverage: full" | Set-Content assess-full.yml
modernize assess --source apps\contoso-timeclock-java --assess-config assess-full.yml --format markdown `
  --delegate local --no-tty --model gpt-5.6-sol `
  --prompt "Assess Oracle-to-PostgreSQL application-code migration readiness."
```

Open *Oracle to PostgreSQL App Readiness* (`externals/oracle-to-postgresql-app-assessment/index.md` in the report).
The first run listed 14 Oracle hotspots in 34 files - half of them in `src/test/test-cases/testdata/source-snapshot`,
a frozen copy of the Java 8 source that the chapter 12 baseline task left behind (it also produced false *Java 8 end of
support* findings). With the copy removed (the original is in `main`): **8 hotspots in 22 files** - `pom.xml`,
`Db.java`, the servlets, the daemon, `index.jsp` and the test mock. The PostgreSQL contract resolved the tables; it
reports `pkg_timeclock.clock` and `dual` as absent from the snapshot, which is exactly what the conversion must change.

> The report still says *incomplete static scope; do not start conversion* because of one file it cannot classify,
> `.dockerignore` (no extension). Review it manually - it has no database code - and continue.

### Plan and execute

The request states the mapping rules the schema conversion established, so the agent does not have to guess them:

```powershell
modernize plan create $request --source apps\contoso-timeclock-java --language java `
  --plan-name timeclock-postgres --assess-file-path <report>\index.md --delegate local --no-tty --model gpt-5.6-sol
```

> `$request`: migrate with the offline application adapter and the DDL contracts; `pkg_timeclock.<member>` is now
> `timeclock."pkg_timeclock$<member>"` (procedures with `CALL`, functions with `SELECT`); `ORA-20002` is SQLSTATE
> `U0002` and must still return HTTP 409; the synonym `CE` is the view `timeclock.ce`; keep `DB_URL` / `DB_USER` /
> `DB_PASSWORD`; allow disposable local PostgreSQL containers; no live databases, no authentication changes, no
> unrelated upgrades.

| Task | What it does |
|------|--------------|
| 001 setupBaseline | Freezes current behavior (HTTP endpoints, clock, compliance, reports, daemon) as test cases |
| 002 transform | `migration-oracle-to-postgresql-app-java`: driver, SQL, routine calls, error mapping, tests |
| 003 security | CVE scan of the new dependencies (PostgreSQL JDBC) |
| 004 integrationTest | Runs the baseline against a disposable PostgreSQL container loaded with the contract DDL |

```powershell
modernize plan execute --source apps\contoso-timeclock-java --language java --plan-name timeclock-postgres `
  --delegate local --no-tty --model gpt-5.6-sol
```

### Results (about 1 h 30 min, GPT-5.6 Sol)

| Task | Result |
|------|--------|
| 001 setupBaseline | Success - 36 behavioral cases frozen (all endpoints + the terminal daemon) |
| 002 transform | Success - commit `190ce67`, 13 files; two consistency reviews: 0 critical, 0 major |
| 003 security | Success - PostgreSQL JDBC `42.7.8` -> `42.7.12` (2 CVEs), 0 known CVEs left |
| 004 integrationTest | **Failed - 29 of 36** against a disposable `postgres:16-alpine` container |

What the conversion did (`git show 190ce67`):

| Oracle | PostgreSQL |
|--------|------------|
| `ojdbc8`, `oracle.jdbc.driver.OracleDriver` | `org.postgresql:postgresql`, `org.postgresql.Driver` |
| `{call pkg_timeclock.clock(?, ?, ?)}` | `CALL timeclock."pkg_timeclock$clock"(?, ?, ?)` |
| `{? = call pkg_timeclock.simulate_terminals}` | `SELECT timeclock."pkg_timeclock$simulate_terminals"()` |
| `e.getErrorCode() == 20002` -> 409 | `"U0002".equals(e.getSQLState())` -> 409 |
| `START WITH ... CONNECT BY PRIOR ... ORDER SIBLINGS BY`, `LEVEL`, `SYS_CONNECT_BY_PATH` | `WITH RECURSIVE` with a level, a path and a sort array that keeps sibling order |
| `SYSDATE`, `TRUNC(SYSDATE) - 14`, `ROWNUM <= 200`, `DECODE`, `LPAD`, `FROM dual` | `CURRENT_TIMESTAMP`, `date_trunc('day', ...) - INTERVAL '14 days'`, `LIMIT 200`, `CASE`, `repeat`, no `FROM` |

### Review the agent's work - do not ship it blindly

The 7 failures are not conversion defects. They come from the **synthetic baseline** task 001 invented without an
Oracle database to observe: TC-009 expects 32.5 hours from seed data that adds up to 16.5; TC-013/015 lack the
rotation data they depend on; TC-023 expects 5 simulator events in a scenario identical to one that returns 3;
TC-027/029 expect results that contradict their own preconditions.

Trying to satisfy those expectations, task 004 also made two changes a reviewer must reject or fix:

| Change | Problem | Decision |
|--------|---------|----------|
| `Db.compatibilityMessage()` returns literal `ORA-12541` / `ORA-20002` texts; `/api/health` returns a hard-coded `FREEPDB1` | Fakes Oracle behavior on PostgreSQL to match frozen strings | Return the real PostgreSQL messages and `current_database()`; update the expectations instead |
| New function `timeclock.app_now()` (a settable clock for deterministic tests), used by the application SQL and added to the contract DDL | The application now depends on an object **not deployed** in Azure | Deploy it with the schema (it returns `LOCALTIMESTAMP` unless the session sets `timeclock.app_now`) or revert to `LOCALTIMESTAMP` |

Lesson: an AI-generated baseline is only as good as its evidence. For behavior equivalence, compare against the real
system instead - the next step runs the legacy TimeClock (Oracle) and the converted TimeClock (PostgreSQL) on the same
migrated data and compares responses.

The branch is `modernize/timeclock-postgres`.

### Fix what the review found

On `modernize/timeclock-postgres`, commit *review of the PostgreSQL conversion*:

| Fix | Detail |
|-----|--------|
| Real errors | `Db.errorMessage()` returns the first line of the PostgreSQL error (`ERROR: Invalid sequence: EMP-1001 is already clocked in`, `FATAL: role ... is not permitted to log in`) - no Oracle texts, no `Where:` context lines; `/api/health` reports `current_database()` |
| Deployable contract | `timeclock.app_now()` stays (deterministic tests) and is deployed with the schema: `apps/database/postgres/timeclock-app-support.sql`, applied by `Complete-TimeclockSchema.ps1` |
| A real bug | `pkg_timeclock$simulate_terminals` failed at run time in Azure (`record "e" is not assigned yet` - the loop variable shadowed the table alias). The schema conversion marked it *Converted* because it compiled; the agent's integration tests caught it |
| Re-frozen baseline | Expectations that contradicted their own fixtures (TC-009 hours, TC-013/015 rest rule, TC-023 events, TC-027 hierarchy, TC-029 window) and the Oracle error texts. Test names now say what they check |

`apps/contoso-timeclock-java/run-integration-tests.ps1` runs the suite on a disposable **postgres:17** (the Azure
version) with the contract loaded: **36 of 36 pass**.

### Side-by-side with Oracle on the real data

Synthetic tests prove the application talks to PostgreSQL; they cannot prove it behaves like Oracle. The source is
frozen and DMS copied the same data, so run the business logic **in both databases** and compare:

```powershell
./scripts/Compare-OracleToPostgres.ps1
```

For all 120 employees: `week_minutes` on three dates, `can_work_shift` for the M/E/N shifts on two dates, the 8-day
rotation from `shift_for`; plus the `CONNECT BY` view `v_org_tree` and the weekly aggregates of `v_employee_week`.

First run: every decision matched, but **94 employees differed** - Oracle prints `only 8h rest` / `47h already
worked`, PostgreSQL `8.0h` / `47.0h` (`NUMBER` to text drops trailing zeros; `numeric` keeps its scale). A
user-visible difference no test had caught. `can_work_shift` now formats through `timeclock.ora_number_to_text`
(a helper a Copilot **Fix** had created in `schema_validation` but that was never deployed).

Second run: **1,263 values compared, 0 differences.**

## Step 8 - Deploy TimeClock to Azure Container Apps

### Passwordless first

The application read `DB_PASSWORD`. Rostering (chapter 11) reaches SQL MI with its managed identity; TimeClock does
the same with PostgreSQL through the **Azure Identity JDBC plugin** (`com.azure:azure-identity-extensions`): the
plugin gets a Microsoft Entra token for the container's identity and uses it as the password.
`Db.java` now accepts a missing `DB_PASSWORD` when `DB_URL` names the plugin (commit *passwordless PostgreSQL with a
managed identity*; the 36 tests still pass in password mode).

### Deploy (scripted)

```powershell
./scripts/Deploy-TimeClock.ps1
```

| Step | What it creates |
|------|-----------------|
| Network | `snet-aca` (delegated to `Microsoft.App/environments`) in `vnet-catjs-migrated`; a PostgreSQL private endpoint in `snet-workloads` (`10.20.1.4`) |
| DNS | Its **own** `privatelink.postgres.database.azure.com` zone in `rg-catjs-migrated`, linked only to the migrated VNet |
| Image | Azure Container Registry (Basic) + `az acr build` of `apps/contoso-timeclock-java` from `origin/modernize/timeclock-postgres` (temporary worktree, no local Docker) |
| Runtime | Container Apps environment `cae-catjs` (workload profiles, VNet-integrated) and `ca-catjs-timeclock`: system identity, AcrPull through the identity, external HTTPS ingress on 8080 |
| Configuration | `DB_URL=jdbc:postgresql://<server>:5432/timeclock?sslmode=require&authenticationPluginClassName=com.azure.identity.extensions.jdbc.postgresql.AzurePostgresqlAuthenticationPlugin`, `DB_USER=ca-catjs-timeclock` - no secret |
| Database access | `pgaadauth_create_principal_with_oid` (run as you, the server's Entra admin, with an Entra token) + `GRANT` on schema `timeclock` (tables, sequences, functions, procedures) |
| Rostering | `TimeClockApiBase` of the Rostering web app now points at the new TimeClock |

Result:

```text
/api/health: {"status":"UP","employees":120,"clockEvents":11010,"container":"timeclock"}
/api/units:  9 org units      /: 200
```

The TimeClock dashboard, now on Container Apps and PostgreSQL - same pages, same data:

![TimeClock on Azure Container Apps](../images/13/47-timeclock-aca-dashboard.png)

`/api/compliance?employee=EMP-1002&date=2026-12-03&shift=N` returns `MAX_48H: 40.8h already worked in that week` -
the same answer Oracle gave in the side-by-side comparison.

> **Two private endpoints, one zone name.** The lab VNet (Sweden Central) already had a private endpoint and a
> `privatelink.postgres.database.azure.com` zone (for DMS). Adding the new endpoint to the same zone kept the lab
> address (`10.10.2.10`) - unreachable from the migrated VNet: *The connection attempt failed*. Unpeered VNets
> each need their own zone, and a VNet can link only one zone with that name.

> **`&` in arguments on Windows.** `az` is `az.cmd`; `cmd.exe` treats the `&` in `DB_URL` as a command separator.
> The script calls the Azure CLI's Python directly.

### End to end

Rostering's staff profile (`/Staff?emp=EMP-1001`) shows the rota from **SQL Managed Instance** and, under
*Time & attendance*, the worked days and hours from **TimeClock on Container Apps** - reading the data migrated from
Oracle in **Azure Database for PostgreSQL**. Every hop uses a managed identity; no password is stored anywhere.

```text
Browser -> Rostering (App Service, .NET 10) --MI--> SQL MI          (rota, leave)
                     \-> TimeClock (Container Apps, Java 21) --MI--> PostgreSQL  (attendance)
```

![Rostering staff profile - rota from SQL MI, attendance from TimeClock](../images/13/50-rostering-staff-emp1019.png)

The rest of Rostering, unchanged for its users:

![Weekly roster](../images/13/49-rostering-weekly-roster.png)

![Coverage](../images/13/51-rostering-coverage.png)

> The section title still says *TimeClock / Oracle* - a hard-coded label in the Rostering page.

With TimeClock and its data in Azure, the wave can be closed: [chapter 09, Step 8](09-waves-and-execution-plan.md#step-8---mark-the-workloads-migrated-outside-the-plan)
marks the workloads migrated outside the execution plan and signs off the wave (9 of 9 steps). Security hardening of
PostgreSQL and the container image follows in [chapter 14](14-security.md).
