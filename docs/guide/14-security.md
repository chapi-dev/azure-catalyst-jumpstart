# 14 - Security: before, during and after the migration

**Goal:** use Catalyst's **Security Insights** to see the risk the legacy estate carries, check what the migration to
PaaS removes, and close the gaps **Microsoft Defender for Cloud** finds on the new Azure resources - including the
ones the migration itself brought along.

| Who | Where | What |
|-----|-------|------|
| Security / cloud architect | Azure Catalyst portal > **Decide > Security Insights** | Risks of the on-premises estate, tags for follow-up |
| Security / DBA | Defender for Cloud, SQL vulnerability assessment | Findings on the migrated resources |
| DBA / platform | PowerShell (`scripts/Set-SecurityBaseline.ps1`) | Apply the post-migration baseline |

## Step 1 - Security Insights: the risk on-premises

**Decide > Security Insights** builds on the appliance's software inventory (chapter 03). No agent is needed on the
servers.

![Security Insights](../images/14/01-security-insights.png)

| Area | Finding |
|------|---------|
| Servers | **6 of 6** with security risks: 1 OS out of support, 1 with out-of-support software, 2 with vulnerabilities, **5 without security software**, **5 without patch management** |
| Software | 4 of 54 with risks: 2 out of support, 3 with known vulnerabilities |
| Databases | 1 of 2 instances out of support (SQL Server 2016, chapter 10) |
| Actions | *Tag for Microsoft Defender for Cloud* (1), *Tag for upgrade* (1), *Tag for Azure Update Manager* (5) |

**Servers with security risks** shows the count per server. ORA01 (60) and JAVA01 (23) stand out; JAVA01 runs
**Ubuntu 18.04**, out of support.

![Servers with security risks](../images/14/02-servers-with-risks.png)

**Software with vulnerabilities**: Python 3.6.8 on ORA01 is out of support with **40 CVEs**. SQL Server 2016
Shared Management Objects and Bash also appear.

![Software with vulnerabilities](../images/14/03-software-vulnerabilities.png)

The CVEs come from the National Vulnerability Database, mapped to the discovered version. Seven are *Critical*
(CVSS 9.1-9.8), some more than seven years old:

![Python 3.6 CVEs](../images/14/04-python36-cves.png)

The **Tag for ...** actions write a tag on the affected servers, so the follow-up can be filtered in the inventory,
the assessments and the wave plan. Here *Tag for Microsoft Defender for Cloud* on ORA01 (critical vulnerabilities),
with `SecurityAction : DefenderForCloud`:

![Tag for Defender for Cloud](../images/14/05-tag-for-defender.png)

> **Preview finding.** JAVA01's server detail says *Complete insights could not be generated* and lists 0 software
> items. The summary still counts it (OS out of support). TimeClock's Tomcat was stopped at the cutover (chapter 13),
> so do not rely on per-server details for servers you have already retired.

## Step 2 - What the move to PaaS removes

Most of those risks belong to **operating systems and software we no longer run**. Modernizing to PaaS removes them
instead of patching them:

| On-premises risk | After the migration |
|------------------|---------------------|
| Ubuntu 18.04 (JAVA01), Windows Server 2016 (SQL01, WEB01), Oracle Linux 8 (ORA01) to patch | No OS to manage: App Service, Container Apps, SQL MI, PostgreSQL flexible server |
| SQL Server 2016 out of support (ESU from July 2026) | SQL MI, always up to date (chapter 10) |
| Python 3.6 with 40 CVEs on the database server | Gone with ORA01 - PostgreSQL is managed (chapter 13) |
| Java 8 + log4j 1.x + 107 CVEs in TimeClock's libraries | Java 21, log4j 2, 0 CVEs at build time (chapter 12) |
| No security software / patch management on 5 servers | Defender for Cloud plans on every target (Step 4) |
| SQL logins and passwords in config files (`contoso_app`, `/etc/contoso/timeclock.properties`) | **Managed identities**: Rostering -> SQL MI, TimeClock -> PostgreSQL; SQL MI is Entra-only |

## Step 3 - Identity and network: what is already in place

Earlier chapters built the targets with these controls; nothing to add here:

| Control | Where |
|---------|-------|
| Entra-only authentication on SQL MI | `New-MigrationTarget.ps1` (chapter 09) |
| Rostering -> SQL MI with its managed identity | `Deploy-Rostering.ps1` (chapter 11) |
| TimeClock -> PostgreSQL with its managed identity (Azure Identity JDBC plugin) | `Deploy-TimeClock.ps1` (chapter 13) |
| SQL MI in a delegated subnet, public endpoint only open during admin scripts | `Test-SqlMigration.ps1`, `Deploy-Rostering.ps1` |
| PostgreSQL private endpoint in the application VNet | `Deploy-TimeClock.ps1` |
| HTTPS only, TLS 1.2, FTPS disabled on App Service | `Deploy-Rostering.ps1` |

## Step 4 - Defender for Cloud on the migrated resources

The subscription has the Defender plans for the target services on (*Standard*): Servers P2, **SQL**,
**open-source relational databases**, **App Service**, **Storage**, **Containers**, Key Vault, Resource Manager,
AI and CSPM. Defender found **122 open recommendations** in `rg-catjs-migrated`:

```powershell
# Resource Graph, open recommendations in the migrated resource group by type and severity
$q = "securityresources | where type == 'microsoft.security/assessments' | where id contains '/resourcegroups/rg-catjs-migrated/' | where properties.status.code == 'Unhealthy' | extend sev=tostring(properties.metadata.severity), rt=tostring(split(tostring(properties.resourceDetails.Id),'/')[7]) | summarize n=count() by rt, sev"
az graph query -q $q -o table   # on Windows az.cmd splits at '|': run it in Cloud Shell, or call the CLI's python.exe -m azure.cli
```

| Group | Count | Examples |
|-------|-------|----------|
| **Container image packages** (TimeClock image, reported for the registry and for the running app) | 48 + 48 | `openssl`, `libc6`, `curl`, `zlib1g`, `netty-codec-http2` (42 High each) |
| **Exposure** | 10 | Container Apps public and without authentication; ACR, Foundry and storage without private link / network rules; PostgreSQL public access |
| **PostgreSQL configuration** | 6 | pgaudit, log retention, connection throttling, Entra-only authentication, geo-redundant backup |
| **SQL Managed Instance** | 9 | vulnerability assessment findings (below) |
| **App Service** | 1 | diagnostic logs |

The SQL vulnerability assessment (**express configuration**, no storage account) was switched on automatically by
Defender for SQL. Its first scan of the migrated databases found **17 findings**. Several are **migration debt**:
they came with the backup.

| Finding | Database | Why it is there |
|---------|----------|-----------------|
| VA1219 *Transparent data encryption should be enabled* (Medium) | both | Restored from an unencrypted SQL Server 2016 backup - TDE is on by default only for *new* databases |
| VA1244 *Orphaned users should be removed* (Medium) | both | `contoso_app`, the on-premises SQL login's user; SQL logins do not exist on an Entra-only MI |
| VA1245 *Database owner should match master* (High) | both | The owner SID is the on-premises one |
| VA1094 *Permissions granted directly to principals* (Low) | ContosoRoster | Grants of the orphaned `contoso_app` |
| VA1264 / VA1283 *Auditing of logins / at least 1 active audit* (Low) | master | No server audit yet |

## Step 5 - Apply the baseline

```powershell
./scripts/Set-SecurityBaseline.ps1
```

Idempotent. It only changes settings that do not break the lab:

| Resource | Change |
|----------|--------|
| SQL MI | `ALTER DATABASE ... SET ENCRYPTION ON` (TDE); drop orphaned SQL users; `ALTER AUTHORIZATION ON DATABASE` to the MI admin login; server audit `catjs-audit` to Log Analytics (logins, principal/role/permission and schema changes); re-scan |
| PostgreSQL | `pgaudit` preloaded (one restart), `pgaudit.log = ROLE,DDL,MISC`, `log_statement_once = ON`, log retention 7 days, connection throttling, server logs to Log Analytics |
| App Service (Rostering) | HTTP, console and application logs to the file system and Log Analytics |

Output in this lab:

```text
==> SQL MI: TDE, orphaned users, database owner, server audit (temporary public endpoint, your IP only)
    ContosoRoster: encrypted=1, orphaned users dropped: contoso_app, owner=CloudSA...
    ContosoRosterArchive: encrypted=1, orphaned users dropped: contoso_app, owner=CloudSA...
    server audit catjs-audit -> Log Analytics (SQLSecurityAuditEvents)
==> SQL vulnerability assessment (express): re-scan
    master: 6 finding(s)
    ContosoRoster: 1 finding(s)
    ContosoRosterArchive: 1 finding(s)
==> PostgreSQL psql-catjs-...: pgaudit, logging, connection throttling
    restarting (pgaudit preload)
==> App Service app-catjs-rostering-...: diagnostic logs
```

SQL vulnerability findings: **17 -> 8**. Both applications still answer afterwards (Rostering 200 on every page,
TimeClock `/api/health` UP with 120 employees).

![Defender for SQL on the MI](../images/14/06-sqlmi-defender.png)
![SQL vulnerability assessment after the baseline](../images/14/07-sql-va-after.png)

The 8 that remain need a decision, not a script:

- **master** (VA1046, VA1047, VA1053, VA1054, VA2103, VA2114) - logins and permissions created by the managed
  service and the Entra admin. Review them, then **Approve as baseline** in the portal, so later scans only report
  changes.
- **VA2109** in both databases - Rostering's managed identity in `db_datareader`/`db_datawriter`. That access is
  intended (chapter 11): add it to the baseline.

Defender for Cloud re-evaluates its recommendations within 24 hours. The SQL vulnerability findings update with the
re-scan.

## Step 6 - What is left (and why the lab keeps it)

| Recommendation | Fix | Why not in the lab script |
|----------------|-----|---------------------------|
| TimeClock image packages (`openssl`, `libc6`, `netty-*` ...) | Rebuild the image to pick up the base image's updates (`./scripts/Deploy-TimeClock.ps1`); update `azure-identity-extensions` / netty in the TimeClock branch - a good task for the modernization agent's CVE fix (chapter 12) | Code change on the app branch |
| Container Apps public, no authentication | TimeClock's API is only called by Rostering: use an **internal** Container Apps environment in the VNet, or turn on built-in authentication | Needs a new (internal) environment |
| ACR, Foundry, storage without private link | Private endpoints + disable public network access | `az acr build` and the lab tools on your PC use the public endpoints |
| PostgreSQL: public access, password authentication on | `az postgres flexible-server update -g <rg> -n <pg> --password-auth Disabled --public-access Disabled` | The validation scripts of chapter 13 use the admin password over the firewall |
| PostgreSQL geo-redundant backup | Chosen at creation | Cost; not needed for a lab |

Run the last two once the lab is finished, or design them in from the start in a real migration.

## Step 7 - Audit trail

SQL MI audit events go to the Log Analytics workspace of the migrated resource group:

```kusto
AzureDiagnostics
| where Category == "SQLSecurityAuditEvents"
| project TimeGenerated, action_name_s, server_principal_name_s, database_name_s, client_ip_s, succeeded_s
| order by TimeGenerated desc
```

> **Check the audit is running** (on the MI): `SELECT name, status_desc FROM sys.dm_server_audit_status;` shows
> `catjs-audit STARTED`. In this lab the first SQL audit events had not reached Log Analytics 45 minutes after the
> audit was started, while PostgreSQL logs arrived within minutes - allow for ingestion delay before you conclude it
> does not work.

PostgreSQL `pgaudit` lines arrive in the same workspace (category `PostgreSQLLogs`, `AUDIT:` in `Message`).

> **Finding - `MISC` is noisy behind a connection pool.** Defender asks for `pgaudit.log` to include `MISC`. With
> TimeClock's connection pool, every connection reset is logged: `AUDIT: SESSION,...,MISC,DISCARD ALL` - about 1,600
> lines in the first half hour, almost all of them `DISCARD ALL`. Keep `ROLE,DDL` for the audit trail and decide on
> `MISC` with the log volume (and Log Analytics cost) in mind.
