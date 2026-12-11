# 05 - Discover the Oracle database (TimeClock)

**Goal:** discover and assess the Oracle database behind Contoso TimeClock (ORA01, schema `TIMECLOCK`) so we can
plan its modernization to Azure Database for PostgreSQL / Azure HorizonDB.

**Time:** 1-2 hours. **Prerequisite:** [chapter 02](02-deploy-hyperv-appliance.md). **Status of the feature:** Oracle
discovery and assessment is in **preview** (Dec 2026).

> **What this chapter really shows.** The documentation lists three ways to discover Oracle: the VMware appliance,
> the **physical appliance** and the **Azure Catalyst Collector**. In this lab the physical appliance never
> installed its Oracle component, so we switched to the Collector, which worked. Both paths are documented
> below, so you can see what to expect and why the guide ends up using a second project.

---

## Step 1 - Prepare the Oracle discovery account (done by the jumpstart)

The jumpstart already created the least-privileged common user `C##CATALYST` in the CDB
(`apps/database/oracle/00-users.sql`):

```sql
CREATE USER C##CATALYST IDENTIFIED BY "<lab password>" CONTAINER=ALL;
GRANT CREATE SESSION, SELECT_CATALOG_ROLE, SELECT ANY DICTIONARY TO C##CATALYST CONTAINER=ALL;
ALTER USER C##CATALYST SET CONTAINER_DATA=ALL CONTAINER=CURRENT;   -- see all PDBs
```

Check it from the Hyper-V host (`ssh labadmin@192.168.100.32`):

```bash
echo 'SELECT name, open_mode FROM v$pdbs;' | sqlplus -s 'C##CATALYST/<lab password>@//localhost:1521/FREE'
```

## Step 2 - First attempt: the physical appliance (APPL02)

The Oracle discovery guide says: generate a key for **Physical or other**, install the appliance, add the
**Oracle database credentials** and start discovery.

1. Project > **Discover** > *Are your servers virtualized?* **Physical or other (AWS, GCP, Xen, etc.)**.

   > **Pick the scenario before generating the key.** The portal remembers the last scenario: our first key
   > was generated for Hyper-V by mistake. Reusing the same appliance name reuses that Hyper-V site, so use a new
   > name (we used `ORAAPPL02`).

   ![Key for a physical appliance](../images/05/01-generate-key-physical.png)

2. On APPL02 (`mstsc /v:192.168.100.11`), PowerShell as Administrator:

   ```powershell
   cd C:\AzureCatalystAppliance
   .\AzureMigrateInstaller.ps1     # 3 Physical > 1 Azure Public > 2 private endpoint > Y
   ```

   ![Installer: physical, public cloud, private endpoint](../images/05/03-installer-physical-private.png)

3. Register the appliance with the key (connectivity and time sync green over the private endpoint):

   ![Physical appliance configuration manager](../images/05/04-config-manager-physical.png)

**Result: no *Oracle* credential type.** Neither the server nor the database credential lists offer Oracle. The
appliance logs explain why (`C:\ProgramData\Microsoft Azure\Logs\AutoUpdate\AgentUpdater.log` and
`C:\ProgramData\Microsoft Azure\Config\AutoUpdater.json`):

| Evidence | Meaning |
|----------|---------|
| Update catalog lists `amoraclesvc 2.0.03582.586` | The Oracle agent exists |
| `amoraclesvc service does not exist`, `IsUpdateAttempted: False` | The auto-updater never installs it on this appliance |
| `appliance.json` has `SQLArtifactsDeployed`, `MySQLArtifactsDeployed`, `WebAppArtifactsDeployed`, no Oracle | Oracle artifacts are not deployed |
| No Oracle-related preview feature in `Microsoft.Migrate` / `Microsoft.OffAzure` | Nothing to enable on the subscription |

The Hyper-V appliance (APPL01) behaves the same way.

## Step 3 - The Azure Catalyst Collector

The **Collector** is the offline discovery tool: it scans locally and exports a ZIP that you import into a project.
Its package ships the Oracle agent.

> **The Collector needs its own project.** On a project already connected to an appliance the portal says:
> *Discover using Azure Migrate Collector is disabled for this project as it is already connected to an Azure
> Migrate appliance... Create a new migration journey for using Azure Migrate Collector discovery.*
>
> ![Collector blocked on an appliance project](../images/05/05-collector-blocked-appliance-project.png)

Contoso treats the TimeClock database as a separate **data modernization** project.

1. **Create project**: resource group `rg-azcatalyst-project`, project `azure-catalyst-jumpstart-oracle`,
   geography **Europe**, a **new** artifact storage account (`saazcatalystora`), connectivity **Public endpoint**
   (the Collector never talks to Azure; the ZIP is uploaded from the portal).

   ![Create the Oracle project](../images/05/06-create-oracle-project.png)

2. Project > **Discover** shows the Collector flow: download, collect, import.

   ![Collector discovery page](../images/05/07-collector-discover-page.png)

3. Install the Collector on APPL02. It replaces the appliance installed in step 2 (take a VM checkpoint first):

   ```powershell
   # On the Hyper-V host
   Checkpoint-VM -Name APPL02 -SnapshotName 'before-collector'
   # On APPL02, PowerShell as Administrator
   curl.exe -L -o C:\CatalystCollector\collector.zip https://aka.ms/Migrate/DownloadCollector
   Get-FileHash C:\CatalystCollector\collector.zip     # compare with the hash published in the docs
   Expand-Archive C:\CatalystCollector\collector.zip C:\CatalystCollector\x
   cd C:\CatalystCollector\x
   .\AzureMigratecollector.ps1                          # F = fresh install
   ```

   The Collector installs and starts `amoraclesvc` and `ampgsqlsvc` (Oracle and PostgreSQL discovery).

4. Open **Azure Migrate appliance configuration manager** (desktop shortcut), fabric **Physical**:

   | Section | Value |
   |---------|-------|
   | Server credentials | **Linux Server (Password based)** `linuxguests` / `labadmin` |
   | Discovery source | **Linux Server** `192.168.100.32` (ORA01) mapped to `linuxguests` - *Validation successful* (SSH 22) |
   | Step 3 - database credentials | **Oracle Server (Password based)** `oracletimeclock` / `C##CATALYST` |

   ![Oracle credential type](../images/05/08-collector-oracle-credential-type.png)

   ![Oracle credential saved](../images/05/09-collector-oracle-credential-saved.png)

5. **Start data collection**. The progress includes *Oracle deep discovery data collection*:

   ![Collector data collection](../images/05/10-collector-data-collection.png)

It took about **10 minutes** for one server. Summary:

| Item | Result |
|------|--------|
| Server configuration, software inventory | 1 of 1 machines, coverage 100% |
| Servers ready for dependency data | 1 of 1 |
| **Oracle instances data collected** | **1** |
| **Oracle instances with database details** | **1 of 1** |
| SQL Server, MySQL, PostgreSQL, file shares, NAS | 0 / skipped (none on ORA01) |

![Collector completed](../images/05/11-collector-completed.png)

**Step 1.2: Collect continuous data (optional)** adds server **dependency** and **performance** data, collected for
24 hours. The assessment can then size the target on real usage instead of configuration only. We started it for
the record and exported the first ZIP straight away (configuration-based); re-export after 24 hours for a
performance-based assessment. Dependencies of ORA01 are already covered by APPL01 in the main project.

![Continuous data collection](../images/05/11b-collector-continuous.png)

## Step 4 - Export and import

1. **Step 2: Export collected data** > **Export**. The ZIP is saved to `C:\ProgramData\Microsoft Azure\OfflineData\`.
2. Open the Azure portal **on APPL02** (it has internet access) > project `azure-catalyst-jumpstart-oracle` >
   **Discover** > **Browse** the ZIP > **Import** (up to 30 minutes; wait ~45 minutes before assessing).

The first export (configuration + Oracle details, before continuous collection) is a **130 KB** ZIP named
`Azure-Migrate-Discovery-<date>.zip`:

![Select the ZIP](../images/05/12a-select-zip.png)

![Importing](../images/05/12-import.png)

The import completed in about **2 minutes**. Wait up to 5 minutes before creating assessments or business cases:

![Import completed](../images/05/12b-import-completed.png)
## Step 5 - The Oracle inventory

Project `azure-catalyst-jumpstart-oracle` > **Discover > All inventory** shows the server **and** the database
instance nested under it:

| Workload | Category | Type |
|----------|----------|------|
| `ora01.contoso.local` (192.168.100.32, Oracle Linux) | Server | Linux server |
| `ora01:1521` | Database | **Oracle server** |

![Oracle inventory](../images/05/13-oracle-inventory.png)

Open `ora01:1521` > **User databases**: the pluggable database **FREEPDB1** (962 MB), which holds the `TIMECLOCK`
schema. The root container (`CDB$ROOT`) and `PDB$SEED` are not counted as user databases.

![Oracle user databases](../images/05/14-oracle-user-databases.png)

Note the extra **Decide** entries this project shows: *Software recommendations*, *Security Insights* and
*Decision briefings*.

## Step 6 - Let the Catalyst agent build the migration journey

Opening the **Catalyst agent** on the Oracle project (*migration journey*) created, without further input, a
complete first plan:

- an assessment **`estate-assessment`** with a **PaaS preferred** path,
- a **wave plan**,
- a landing zone design **`PL-Zone`**,

all linked as *Related artifacts* of the assessment.

| Workload to Azure service mapping | Source | Target | Strategy |
|-----------------------------------|--------|--------|----------|
| Servers to Azure VM (lift and shift) | 1 server (ORA01) | Azure VM | Rehost |
| **Oracle instances to Azure Database for PostgreSQL** | 1 Oracle instance | Azure Database for PostgreSQL | **Refactor** |

Monthly cost estimate **693.15 USD**, emissions **5.69 kgCO2e** (configuration-based, before performance data).

![Agent-generated estate assessment](../images/05/15-estate-assessment-paas.png)

> The breadcrumb showed the main project name while displaying the Oracle project's assessment (navigation
> history). Check the project selector if you work with both projects at the same time.
>
> The target offered is **Azure Database for PostgreSQL**. Azure HorizonDB is not (yet) an assessment target;
> we use it as the destination in the conversion chapter.
## Step 7 - Continuous collection and a performance-based assessment

The 24-hour **continuous collection** (Step 1.2 in the Collector) finished with:

- **Server performance data collection completed** - 286 of 288 five-minute data points.
- *Server dependency data collection failed (timed out before the agent reported completion)* - not a blocker here:
  the dependency map comes from the appliance in the main project (chapter 03).

![Continuous collection result](../images/05/16-continuous-collection-result.png)

**Export** (Step 2) writes a new `Azure-Migrate-Discovery-<date>.zip` to `C:\ProgramData\Microsoft Azure\OfflineData`.
Unlike the first export, it contains `server\machineperfutilization.json` with the CPU/memory time series, plus
`oraclestatic.json` and the logs. Import it into `azure-catalyst-jumpstart-oracle` as in Step 4.

> If **Export** seems to do nothing, refresh the page (F5) - the page can stay in the *finished with errors* state.

> **Scripted path.** After **Export**, `./scripts/Export-CollectorData.ps1` copies the newest ZIP from APPL02 to
> your Downloads folder (requires `New-MigrationTarget.ps1`, chapter 09). See [Automation](../automation.md).

Then **Create assessment** > `ora01:1521`, **Performance-based**, Spain Central, Production (savings: 3 years
reserved, Hybrid Benefit, Defender, landing zones included):

![Assessment settings](../images/05/17-oracle-perf-assessment-review.png)

| | Configuration-based (agent, Step 6) | **Performance-based (24 h)** |
|--|--|--|
| Recommended target | Azure Database for PostgreSQL | Azure Database for PostgreSQL |
| Readiness | Ready | **Ready with conditions** |
| Monthly cost - PostgreSQL | 693.15 USD (server + instance) | **103.71 USD** (compute 88.17, security 15, storage 0.55) |
| Monthly cost - Oracle on Azure VM | - | 2,580.36 USD |

Right-sizing on real utilization cuts the PostgreSQL estimate by **85%**, and keeping Oracle on an Azure VM would
cost **25 times more** (licensing and the VM size Oracle needs). That is the business argument for chapter 13.

![Performance-based Oracle assessment](../images/05/18-oracle-perf-assessment.png)

Next: the business case ([chapter 06](06-business-case.md)) compares the paths, and [chapter 13](13-oracle-to-postgresql.md)
converts and migrates this database to Azure Database for PostgreSQL.
