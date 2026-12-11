# 09 - Migration waves and the execution plan

**Goal:** turn the plan into execution. Commit waves from the wave plan, build a clean wave for the Contoso hospital
workloads, assign each workload a target and a migration method, and let Azure Catalyst generate an **execution
plan** (runbook) that orchestrates the migration.

## Step 1 - Application design: where each workload goes

**Plan > Application design** (assessment `estate-assessment`, path *PaaS preferred*) is the target map of the
estate:

| Workload | Target | Strategy |
|----------|--------|----------|
| Network components | Azure networking services (6) | Replatform |
| APPL01, APPL02 | Azure Arc | **Retain** - effect of the `AzM_MigrationIntent=Retain` tag (chapter 03) |
| Oracle instance | Azure Database for PostgreSQL | Refactor |
| SQL Server instance | **Azure SQL Managed Instance** | Replatform |
| Web apps (2) | App Service Code | Replatform - with the **8 code changes** from chapter 07 |

No server is rehosted as a VM: with *PaaS preferred* each server disappears once its workload moves to PaaS. Note
that the SQL target is **SQL MI, not Azure SQL Database** - consistent with the cross-database query found in the
Rostering code review (chapter 11).

![Application design](../images/08/01-application-design.png)

## Step 2 - Commit the proposed waves (and why we rebuilt them)

**Plan > Wave plan** > **Review and commit waves** materializes the proposed waves. With `estate-assessment` the
plan has one wave, 14 workloads, **484.36 USD/month**; the platform landing zone with hub networking and firewall is
estimated separately at **3,894.95 USD/month**.

![Wave plan from the estate assessment](../images/09/01-wave-plan-estate.png)
![Review and commit waves](../images/09/02-commit-waves.png)

The committed wave appears in **Execute > Waves** as *Pending configuration*:

![Waves](../images/09/03-waves-pending-config.png)

Its **execution plan** has 9 steps in 3 groups, but **only SQL is automated** (setup, validate backups and
connectivity, create the SQL MI, start migration, sign-off). Everything else is grouped as *unsupported workloads
migrated outside the Execution Plan*:

![Execution plan - only SQL automated](../images/09/04-execution-plan-sql-only.png)

The wave also included the **appliance's own web apps** (*Microsoft Azure Appliance Configuration Manager*,
*Default Web Site* on APPL01/APPL02) and missed `timeclock` (it is only in the web app assessment). Because a
committed wave cannot be re-planned from the wave plan CSV (*Configure > Configure waves*, Step 4: *workloads in
committed waves remain unchanged*), we **deleted it and created a clean wave from inventory**.

![Configure waves with a CSV](../images/09/05-configure-waves-csv.png)

## Step 3 - Create the wave from inventory

**Execute > Waves > Create wave > From inventory**:

![Create wave options](../images/09/06-create-wave-menu.png)

- **Wave name:** `wave1-contoso-hospital`
- **Planned start date:** today
- **Add workloads** (grouped by server) - select **8**: `JAVA01` + `timeclock`, `ORA01` + `ora01:1521`, `SQL01` +
  `MSSQLSERVER`, `WEB01` + `ContosoRostering`. Leave out **APPL01**, **APPL02** and WEB01's empty
  **Default Web Site**.

![Create wave form](../images/09/07-create-wave-form.png)
![Select workloads](../images/09/08-select-workloads.png)
![Ready to create](../images/09/09-create-wave-ready.png)

Catalyst expands `MSSQLSERVER` into its two databases, so the wave shows **9 workloads**, all *Pending
configuration* and without target or method yet:

![Wave overview](../images/09/10-wave-overview.png)

## Step 4 - Assign targets and migration methods (CSV)

**Configure settings** works with a file: export the current settings (a ZIP with the CSV and a README listing the
supported combinations), edit `Target Service` and `MigrationMethod`, upload, validate, save.

![Configure workload settings](../images/09/11-configure-workload-settings.png)

1. **Export file** - the browser saves `dl-<id>.zip`.
2. Fill the CSV with the script (matches rows by workload name, so it works in any subscription):

   ```powershell
   ./scripts/Set-WaveWorkloadSettings.ps1 -Path "$env:USERPROFILE\Downloads\dl-<id>.zip"
   ```

   | Workload | Target Service | MigrationMethod | Why |
   |----------|----------------|-----------------|-----|
   | ContosoRoster, ContosoRosterArchive | `SqlMI` | `AzureDatabaseMigrationService` | Automated by the execution plan |
   | ora01:1521 | `FlexServerPG` | `Others` | Migrated outside the plan (chapter 13), tracked manually |
   | ContosoRostering | `AzureAppService` | `Others` | Deploy the code modernized by the cloud agent (chapter 11) |
   | timeclock | `ContainerApps` | `Others` | Deploy the code modernized locally (chapter 12) |
   | WEB01, SQL01, JAVA01, ORA01 | `None` | `NotApplicable` | Decommissioned after cut-over |

   Reference copies: [sample CSV](../samples/waves/wave1-contoso-hospital-Configuration.sample.csv) (IDs
   anonymized) and the [README exported by the portal](../samples/waves/workload-configuration-README.md) with all
   supported combinations.

3. **Browse** > select `<wave>-Configuration.csv` (not the ZIP) > **Validate file** > **Save settings**.

![Validating the settings file](../images/09/12-validate-settings.png)

> **Finding - Oracle DMS is not supported in execution plans.** The exported README lists
> `Oracle` > `FlexServerPG` > `AzureDatabaseMigrationService` as a supported combination, but validation rejects it
> and offers an **errors CSV** to download
> ([sample](../samples/waves/validation-error-oracle-dms.sample.csv)):
>
> *This Target Service and MigrationMethod combination is not supported for Execution Plans. [...] Set
> MigrationMethod to Others to bring this workload into the Execution Plan, perform the migration outside of the
> Execution Plan, and track its execution in the Execution Plan through manual updates.*
>
> The README combinations are valid for the workload; the execution plan only automates a subset (today: SQL Server
> to Azure SQL with DMS). The script therefore uses `Others` for Oracle.

Validation succeeds and the wave shows a target and a method for every workload - 5 *Not started*, the 4 servers
*Not Applicable*:

![Validation successful](../images/09/13-validation-ok.png)
![Wave configured](../images/09/14-wave-configured.png)

4. **Execution plan > Regenerate plan** - settings are not applied to the plan until it is regenerated. The plan
   keeps 9 steps, but *Mark unsupported workloads as migrated outside the Execution Plan* now covers only **3**
   workloads (Rostering, TimeClock, Oracle) instead of 9.

![Regenerated execution plan](../images/09/15-execution-plan-regenerated.png)

## Step 5 - Prepare the SQL migration target and backups
> **Scripted path.** Steps 5 and 6 are automated - see [Automation](../automation.md):
> `./scripts/New-MigrationTarget.ps1` (target RG, VNet, SQL MI free offer, backup storage, all project identity
> permissions; prints the execution plan parameters) and `./scripts/Backup-SqlToAzure.ps1`. The commands below
> explain what they do.


The plan migrates SQL Server with **Azure Database Migration Service from full backups in Azure Blob Storage**
(log replay into SQL Managed Instance). Prepare both before configuring parameters.

**Target resource group and network** (Spain Central, isolated from the lab address space):

```powershell
$rg = 'rg-catjs-migrated'
az group create -n $rg -l spaincentral
az network vnet create -g $rg -n vnet-catjs-migrated -l spaincentral --address-prefixes 10.20.0.0/16 `
  --subnet-name snet-workloads --subnet-prefixes 10.20.1.0/24
# SQL MI needs a dedicated, delegated subnet with an NSG and a route table
az network nsg create -g $rg -n nsg-sqlmi -l spaincentral
az network route-table create -g $rg -n rt-sqlmi -l spaincentral
az network vnet subnet create -g $rg --vnet-name vnet-catjs-migrated -n snet-sqlmi --address-prefixes 10.20.8.0/24 `
  --delegations Microsoft.Sql/managedInstances --network-security-group nsg-sqlmi --route-table rt-sqlmi
```

**SQL Managed Instance with the free offer.** The plan can create the MI itself (*targetResourceAction = Create*,
with SKU, vCores, storage, VNet), but it has no option for the **free offer** - it would deploy a paid instance.
Create it beforehand with `--pricing-model Freemium` (General Purpose, 4 vCores, free for 12 months, one per
subscription) and Entra-only authentication, then let the plan **Validate** it:

```powershell
$me  = az ad signed-in-user show --query "{id:id,upn:userPrincipalName}" -o json | ConvertFrom-Json
$sub = az network vnet subnet show -g $rg --vnet-name vnet-catjs-migrated -n snet-sqlmi --query id -o tsv
az sql mi create -g $rg -n sqlmi-catjs-<nnnn> -l spaincentral --subnet $sub --pricing-model Freemium `
  --edition GeneralPurpose --family Gen5 --capacity 4 --storage 64GB --license-type BasePrice `
  --enable-ad-only-auth --external-admin-principal-type User --external-admin-name $me.upn `
  --external-admin-sid $me.id --assign-identity --no-wait
```

The first MI in a new subnet takes **from 30 minutes to a few hours** - start it early.

**Backup storage** - same region as the target, **one container per database**:

```powershell
$sa = "sacatjsmigbak<nnnn>"
az storage account create -g $rg -n $sa -l spaincentral --sku Standard_LRS --kind StorageV2 `
  --min-tls-version TLS1_2 --allow-blob-public-access false
az storage container create --account-name $sa -n contosoroster
az storage container create --account-name $sa -n contosorosterarchive
```

**Full backups with CHECKSUM** on SQL01, copied to the host and uploaded with a short-lived SAS (all through the
control plane with `Invoke-HostScript`, see [scripts/LabCli.psm1](../../scripts/LabCli.psm1)). On SQL01:

```sql
BACKUP DATABASE [ContosoRoster]        TO DISK = N'C:\Backups\ContosoRoster.bak'        WITH CHECKSUM, INIT, FORMAT;
BACKUP DATABASE [ContosoRosterArchive] TO DISK = N'C:\Backups\ContosoRosterArchive.bak' WITH CHECKSUM, INIT, FORMAT;
```

Result: `contosoroster/ContosoRoster.bak` (6 MB) and `contosorosterarchive/ContosoRosterArchive.bak` (3 MB).

**Permissions for the project's managed identity** (the execution plan runs as the Catalyst project identity):

```powershell
$mi = az resource show --ids <migrate-project-resource-id> --query identity.principalId -o tsv
az role assignment create --assignee-object-id $mi --assignee-principal-type ServicePrincipal `
  --role "Storage Blob Data Contributor" --scope <backup-storage-account-id>
# SQL Migration Setup checks access at SUBSCRIPTION scope (a resource-group assignment is not enough)
az role assignment create --assignee-object-id $mi --assignee-principal-type ServicePrincipal `
  --role Contributor --scope /subscriptions/<target-subscription-id>
# The plan grants the SQL MI read access to the backups -> it must be able to write role assignments there
az role assignment create --assignee-object-id $mi --assignee-principal-type ServicePrincipal `
  --role "Role Based Access Control Administrator" --scope <backup-storage-account-id>
# (optional, what that step creates) SQL MI system identity reads the backups
az role assignment create --assignee-object-id <sql-mi-principal-id> --assignee-principal-type ServicePrincipal `
  --role "Storage Blob Data Reader" --scope <backup-storage-account-id>
```

## Step 6 - Configure the execution plan parameters

**Execution plan > Configure parameters** lists every input by step. Defaults on the left apply to all workloads;
**Workload level overrides** on the right change a value for one workload.

| Step | Input | Value |
|------|-------|-------|
| 1. SQL Migration Setup | targetSubscriptionId | your subscription ID |
| | targetRegionName | Spain Central |
| | targetResourceGroupName | `rg-catjs-migrated` |
| 2. Validate Source Backup Readiness | backupStorageAccountResourceId | `/subscriptions/<sub>/resourceGroups/rg-catjs-migrated/providers/Microsoft.Storage/storageAccounts/<sa>` |
| | backupBlobContainerName | `contosoroster` - override for ContosoRosterArchive: `contosorosterarchive` |
| | lastBackupFileName | `ContosoRoster.bak` - override for ContosoRosterArchive: `ContosoRosterArchive.bak` |
| | stagedBackupSubfolder | empty (backups at the container root) |
| 3. Create or Validate Target SQL MI | targetResourceAction | **Validate** |
| | sqlMIResourceId | `/subscriptions/<sub>/resourceGroups/rg-catjs-migrated/providers/Microsoft.Sql/managedInstances/<mi>` |

![Step 1 inputs](../images/09/16-params-sql-setup.png)
![Step 2 inputs with per-database overrides](../images/09/17-params-backup.png)
![Step 3 - create or validate the SQL MI](../images/09/18-params-sqlmi.png)

> **Tips.** Long resource IDs are easy to truncate when pasting - the field validates the
> `/subscriptions/.../providers/Microsoft.Storage/storageAccounts/...` pattern. Values must not have leading or
> trailing spaces (*ClientError_InvalidValueException ... value must not have leading or trailing whitespace*);
> the error banner offers **Download parameters file with your edits**.

![Whitespace validation error](../images/09/19-params-whitespace-error.png)

**Save changes** > the plan is **Fully configured** and **Start execution** becomes available:

![Plan fully configured](../images/09/20-plan-fully-configured.png)

> Wait until the SQL MI is **Ready** before starting - the *Validate* step checks the existing instance:
> `az sql mi show -g rg-catjs-migrated -n <mi> --query state -o tsv`.

## Step 7 - Start the execution

**Execution plan > Start execution** opens **Execution runs**. The first time, Catalyst asks for permissions:
*Execution runs require **Azure Migrate Service Reader** and **Azure Migrate Execute Expert** for the project's
system-assigned managed identity.* Select **Grant access** - Catalyst enables the identity (if needed) and assigns
both roles at the project's resource-group scope; existing role assignments are kept.

![Grant execution access](../images/09/21-grant-execution-access.png)

> These two roles cover the project resource group only. Anything the plan touches **outside** it - the target
> resource group, the backup storage account - needs its own assignments for the same identity (Step 5).

The run starts. **Acknowledge unsupported workloads are migrated outside the Execution Plan** waits for a person:
select **Mark as complete**. **Mark unsupported workloads as migrated...** asks for **Approve** later - approve it
only when Rostering, TimeClock and Oracle are really running in Azure.

![First run - SQL Migration Setup failed](../images/09/22-run-failed.png)

> **Finding - the step details do not show the cause.** *SQL Migration Setup* failed with *The step failed due to 1
> input validation error* and the panel only lists the (correct) input values:
>
> ![Step details without the error](../images/09/23-step-failed-details.png)
>
> **Download** on the Execution runs toolbar returns `<run-id>-artifacts.zip`; its `executionStatus.json` has the
> real error:
>
> ```json
> "code": "SqlMi.SubscriptionAccessCheckForbidden",
> "message": "Subscription access could not be verified. Ensure the Azure Migrate project MSI has the Contributor
>  role (or equivalent SQL management permissions) on target subscription '<sub>' ..."
> ```
>
> *Grant access* only assigns roles on the project resource group, and Contributor on the target resource group is
> not enough: the setup step checks the **subscription**. Fix: assign **Contributor on the target subscription** to
> the project identity (Step 5), wait a few minutes, then **Retry**.

After the subscription role assignment and **Retry**, *SQL Migration Setup* succeeds and the plan moves on to
*Validate Source Backup Readiness and Connectivity*:

![Setup succeeded, backup validation in progress](../images/09/24-run-setup-succeeded.png)

Backup validation succeeds; the next step fails with another permission error. `executionStatus.json` (entity
`azuremigrate.sqldb.sqlmi.prepareEntity-1`):

```text
Forbidden: The client '<app-id>' with object id '<project-mi>' does not have authorization to perform action
'Microsoft.Authorization/roleAssignments/write' over scope '.../storageAccounts/<backup-sa>'
```

![SQL MI step failed](../images/09/25-run-sqlmi-step-failed.png)

The plan gives the SQL MI's identity read access to the backup container, and **Contributor cannot create role
assignments**. Least-privilege fix: **Role Based Access Control Administrator** for the project identity, scoped to
the backup storage account only (Step 5), then **Retry**.

> **Summary - project identity permissions the execution plan needs** (beyond *Grant access*):
>
> | Role | Scope | Why |
> |------|-------|-----|
> | Contributor | Target **subscription** | *SQL Migration Setup* subscription access check |
> | Storage Blob Data Contributor | Backup storage account | Read and validate the `.bak` files |
> | Role Based Access Control Administrator | Backup storage account | Grant the SQL MI identity read access to the backups |

### SQL migration and sign-off

With the permissions in place the plan runs on its own: it creates a **Database Migration Service** in the target
resource group and restores both databases from the backups (**offline migration, about 2 minutes each**), then
stops at **Sign off SQL database migration completion** for a human check.

Verify before approving - both databases must be *Online* and the DMS migrations *Succeeded*:

```powershell
az sql midb list -g rg-catjs-migrated --mi <mi> --query "[].{db:name,status:status}" -o table
```

Approve in **Execution runs** (or `./scripts/Approve-WaveStep.ps1 -StepId common.approval-1`); *Update SQL
Database migration status in Azure Migrate* runs next. **7 of 9 steps succeeded**; the remaining approval -
*Mark unsupported workloads as migrated outside the Execution Plan* - waits until Rostering, TimeClock and Oracle
are really running in Azure.

![SQL signed off - 7 of 9 steps](../images/09/26-run-sql-signed-off.png)

> If **Execution runs** or the **Wave plan** shows *Failed to load*, check the project's artifact storage account
> (`utilityStorageAccountId` in the project properties): the portal reads them from it directly. Tenant policy
> automation may have disabled its public network access - `./scripts/Repair-LabStorageAccess.ps1`.

## Step 8 - Mark the workloads migrated outside the plan

The execution plan automates SQL Server -> SQL MI only. The other three workloads were migrated in their own chapters:
Rostering to App Service (chapter 11), the Oracle database to Azure Database for PostgreSQL and TimeClock to
Container Apps (chapter 13). Approve **Mark unsupported workloads as migrated outside the Execution Plan**
(`common.approval.externalMigration-1`) only once all of them run in Azure - approving earlier records a migration
that has not happened. Portal: **Approve** in the step's row (or `./scripts/Approve-WaveStep.ps1 -StepId
common.approval.externalMigration-1`).

![External migration approved](../images/09/28-external-migration-approved.png)

The step goes *In progress*, then the last step, **Sign off Wave migration completion**, runs. Result: **9 of 9 steps
succeeded, 0 failed** - SQL Server on SQL Managed Instance, Rostering on App Service, Oracle on Azure Database for
PostgreSQL and TimeClock on Container Apps.

![Wave completed - 9 of 9 steps succeeded](../images/09/29-wave-completed.png)
