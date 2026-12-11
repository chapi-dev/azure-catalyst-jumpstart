# 10 - SQL Server -> Azure SQL Managed Instance

**Goal:** understand **why** Rostering's databases go to **Azure SQL Managed Instance** (and not Azure SQL Database or
a VM), check what the migration delivered table by table, and finish the post-migration work.

| Who | Where | What |
|-----|-------|------|
| DBA / cloud architect | Azure Catalyst portal > **Plan > Assessments** | Read the SQL assessment, choose the target |
| DBA | PowerShell (`scripts/Test-SqlMigration.ps1`) | Validate source vs. target, raise the compatibility level |

The migration itself runs in the wave's **execution plan** (backups to Blob Storage, Database Migration Service,
sign-off) - see [chapter 09, Steps 5-7](09-waves-and-execution-plan.md#step-5---prepare-the-sql-migration-target-and-backups).
This chapter covers the decision before it and the validation after it.

## The source

Discovered by the appliance on SQL01 (chapter 03): one instance `MSSQLSERVER`, **SQL Server 2016 Express**
(13.3.6404.1), two user databases.

| Database | Size | Contents |
|----------|------|----------|
| `ContosoRoster` | 80 MB | 7 tables (staff, departments, shifts, leave, swaps, audit), 6 procedures, 2 views, 1 function, 1 trigger |
| `ContosoRosterArchive` | 16 MB | `ArchivedAssignments` - old shifts moved out by a procedure |

The two databases are coupled: the view `dbo.vw_AllAssignmentsWithArchive` and the archive procedure in
`ContosoRoster` use three-part names (`ContosoRosterArchive.dbo.ArchivedAssignments`), and so does the
application's dashboard query.

## Step 1 - The SQL assessment

**Plan > Assessments** > `estate-assessment` > **View path details** (PaaS preferred). The SQL instance goes to
**Azure SQL MI** with a *Replatform* strategy:

![PaaS path - workloads](../images/10/01-paas-path-workloads.png)

**SQL instances to Azure SQL MI** - the key facts:

- **Support status: Out of support.** SQL Server 2016 extended support ended on **14 July 2026**; staying means
  paying Extended Security Updates (year 1 until July 2027). A strong reason to move now.
- **Recommended configuration:** NextGen General Purpose, Gen5, **4 vCores**, 32 GB - **219 USD/month**
  (compute 204 + security 15).
- **Top warning:** *Trace flags not supported in Azure SQL Managed Instance were found* (1).

![SQL instances to Azure SQL MI](../images/10/02-sql-to-sqlmi.png)

Select **MSSQLSERVER** for the instance details and the per-database view (size, CPU, IO, compatibility level 130):

![Instance summary](../images/10/03-instance-summary.png)
![User databases](../images/10/04-user-databases.png)

## Step 2 - Why Managed Instance

The **Readiness** tab compares the three possible targets for the same instance:

![Readiness per target](../images/10/05-readiness-per-target.png)

| Target | Readiness | Issues / warnings | Cost / month (assessment) |
|--------|-----------|-------------------|---------------------------|
| Azure SQL Database | Ready with conditions | **3 issues**, 1 warning | 262 USD (2 x Hyperscale, 2 vCores) |
| **Azure SQL Managed Instance** | **Ready - recommended** | 1 warning | **219 USD** |
| SQL Server on Azure VM | Ready | - | 47 USD (D2ads_v5) + licence and operations |

Select the issues number for Azure SQL Database:

![Azure SQL Database issues](../images/10/06-sqldb-issues.png)

- **Cross-database queries are not supported in Azure SQL Database** (`ContosoRoster`). This is the deciding
  issue: the archive view, the archive procedure and the app all query the second database. On SQL Database you
  would have to merge the databases or rewrite the queries with elastic queries. **SQL MI keeps both databases in
  one instance, so three-part names work unchanged.**
- **Service Broker is not supported in Azure SQL Database** (both databases). Here it is only the flag
  `is_broker_enabled = 1` that SQL Server sets on new databases - the app has no queues or services. Worth
  checking in a real estate before dismissing it.
- **Trace flags** (warning, also for MI): global trace flags enabled on SQL01 that MI does not support. List them
  with `DBCC TRACESTATUS(-1)` on the source and find out why they were set - a warning, not a blocker.

**SQL Server on a VM** is the cheapest line on paper, but you keep patching, backups, high availability and the
SQL licence. The PaaS-preferred path (chapter 06) chooses **MI**: no code change, managed service, and Entra ID
authentication with managed identities (chapter 11).

> **Cost in this lab.** The MI uses the **free offer** (`--pricing-model Freemium`, chapter 09 Step 5): General
> Purpose, 4 vCores, 64 GB, **720 vCore-hours per month free** for 12 months, one per subscription. The overview
> shows what is left - 576 hours here, renewing in 25 days. **Stop the instance when you are not using it**
> (`az sql mi stop -g rg-catjs-migrated --mi <mi>`); a stopped free MI does not consume hours.

![SQL MI overview - free offer](../images/10/07-sqlmi-overview.png)

## Step 3 - Migrate (chapter 09)

The execution plan does the migration: full backups `WITH CHECKSUM` uploaded to Blob Storage
(`./scripts/Backup-SqlToAzure.ps1`), DMS offline restore into the MI (about 2 minutes per database), and a human
sign-off. Both databases appear on the MI:

![Databases on the MI](../images/10/08-sqlmi-databases.png)

## Step 4 - Validate source vs. target

Do not approve the sign-off (or decommission SQL01) on "the step succeeded" alone. Compare both sides:

```powershell
./scripts/Test-SqlMigration.ps1
```

It reads SQL01 through the Hyper-V host (no inbound access needed) and the MI through its public endpoint, opened
for your IP only during the check and always closed again. Result in this lab:

```text
Database             Check                        SQL01 SqlMI Match
--------             -----                        ----- ----- -----
ContosoRoster        compatibility_level          130   130    True
ContosoRoster        objects:SQL_SCALAR_FUNCTION  1     1      True
ContosoRoster        objects:SQL_STORED_PROCEDURE 6     6      True
ContosoRoster        objects:SQL_TRIGGER          1     1      True
ContosoRoster        objects:USER_TABLE           7     7      True
ContosoRoster        objects:VIEW                 2     2      True
ContosoRoster        rows:dbo.AuditLog            9059  9059   True
ContosoRoster        rows:dbo.Departments         6     6      True
ContosoRoster        rows:dbo.LeaveRequests       16    16     True
ContosoRoster        rows:dbo.ShiftAssignments    6325  6325   True
ContosoRoster        rows:dbo.ShiftSwapRequests   0     0      True
ContosoRoster        rows:dbo.ShiftTypes          3     3      True
ContosoRoster        rows:dbo.Staff               120   120    True
ContosoRoster        service_broker               1     1      True
ContosoRosterArchive compatibility_level          130   130    True
ContosoRosterArchive objects:USER_TABLE           1     1      True
ContosoRosterArchive rows:dbo.ArchivedAssignments 1271  1271   True
ContosoRosterArchive service_broker               1     1      True

    cross-database view dbo.vw_AllAssignmentsWithArchive on the MI: 7596 rows
Data and objects match.
```

16,800 rows and 18 objects identical, and the cross-database view returns 7,596 rows (6,325 current + 1,271
archived) - the query Azure SQL Database could not run. The script exits with code 1 if any row or object count
differs; the usual cause is the legacy app still writing to SQL01 after the backup - stop it before the final
backup.

## Step 5 - After the migration

**Compatibility level.** A restore keeps the source level - **130** (SQL Server 2016) - so the databases do not
use the newer query optimizer yet. Once the application is tested, raise it:

```powershell
./scripts/Test-SqlMigration.ps1 -CompatibilityLevel 160
```

Rostering (`/`, `/Staff`, `/Coverage`, `/AssignShift`) still answers 200 afterwards, and a second check shows
`compatibility_level 130 -> 160`. In production, capture a Query Store baseline first, then compare.

**Already in place from earlier chapters:**

| Item | Where |
|------|-------|
| Entra-only authentication (no SQL logins) | MI created with `--enable-ad-only-auth` (chapter 09) |
| App connects with its managed identity; server login for the cross-database query | `Deploy-Rostering.ps1` (chapter 11) |
| Private access only - public endpoint disabled except during admin scripts | `snet-sqlmi`, `Test-SqlMigration.ps1` / `Deploy-Rostering.ps1` close it |
| Automated backups, patching | Included in the service |

> **Not inherited: encryption.** New databases on the MI are encrypted with TDE by default, but a database
> **restored** from an unencrypted SQL Server backup stays *not encrypted* - and keeps its on-premises SQL users and
> owner. Chapter 14 finds this with the SQL vulnerability assessment and fixes it (`Set-SecurityBaseline.ps1`).

**Decommission.** SQL01 stays running in this lab (the datacenter is kept for testing). In a real migration: keep a
final backup, set the source databases `READ_ONLY`, then retire the server once the business signs off.
