# Azure Migrate: workload configuration file

This README explains how to review and edit the workload configuration CSV exported from a migration wave. The CSV contains one row per workload, with its identity, target service, and migration method. Use it to update target services and migration methods in bulk, then upload the edited CSV through the wave's workload configuration settings in the Azure portal to validate and apply your changes.

---

## 1. File contents

The first row contains column headers. Each subsequent row contains a workload from the wave and its current configuration.

| Column | Contents | Can I edit it? |
|---|---|---|
| `Id` | Discovered workload resource ID used to match the row on import | No |
| `Workload` | Workload display name | No |
| `Category` | Workload category, such as Server, Database, or WebApp | No |
| `Type` | Workload type, such as Windows server or PostgreSQL server | No |
| `Target Service` | Target service for the workload | **Yes** |
| `MigrationMethod` | Method used to migrate the workload to its target service | **Yes** |

An `Unknown` Type means discovery did not recognize the resource or operating system. Do not change it.

---

## 2. Edit the CSV

**Do**
- Keep an untouched copy of the export before making changes.
- Edit only `Target Service` and `MigrationMethod`.
- Choose a supported combination for the workload's source platform from Section 4, and use the values exactly as shown.
- Leave `Target Service` or `MigrationMethod` blank to keep that field's current value, not to clear it. The resulting pair must still be a supported combination.
- Save the edited file as a **UTF-8 CSV (.csv)**.

**Don't**
- Change `Id`, `Workload`, `Category`, or `Type`.
- Rename or delete column headers, or add, remove, or duplicate workload rows.
- Replace supported values with display names, numbers, or formulas.
- Change settings for workloads whose migration is in progress or completed, or whose execution stage is Completion.

### Example: configure a VMware server

To use agentless migration to an Azure VM for a VMware server, edit only these cells in that workload's existing row:

| Column | Example value |
|---|---|
| `Target Service` | `AzureVM` |
| `MigrationMethod` | `ServerMigrationAgentless` |

Keep all other cells and workload rows unchanged. This example does not apply to HyperV servers; use the source-specific combinations in Section 4.

---

## 3. Upload and apply settings

1. **Upload:** return to the same wave's workload configuration settings in the Azure portal and upload the edited **.csv file**.
2. **Validate:** validate the file before importing it. If validation reports errors, review the report, correct the CSV, and upload it again.
3. **Apply:** import the validated CSV to apply the workload configuration settings.
4. **Review:** confirm that the workloads show the intended target services and migration methods.

> **Important:** upload the edited CSV file, not this README or the downloaded package. These changes update the wave's workload configuration, not the assessment's calculation settings.

---

## 4. Supported combinations

This table lists the supported target service and migration method combinations for the workloads in this export.
**Source** identifies the discovery platform or workload kind. Match the workload's source, not just its target service; a method supported by VMware is not necessarily supported by HyperV.
If no combination is listed for a workload, leave `Target Service` and `MigrationMethod` blank to preserve its current configuration.
For waves using runbook-based execution, validation also checks whether the selected combination is supported by the runbook.

| Source | Target Service | Allowed MigrationMethod values |
|---|---|---|
| `HyperV` | `AzureArc` | `AzureArc`, `Others` |
| `HyperV` | `AzureVM` | `ServerMigrationAgentBased`, `ServerMigrationRedeployWithDataCopy`, `Others` |
| `HyperV` | `None` | `NotApplicable` |
| `HyperV` | `Others` | `Others` |
| `IISWebApps` | `AKS` | `Others` |
| `IISWebApps` | `AzureAppService` | `Others` |
| `IISWebApps` | `AzureAppServiceContainer` | `Others` |
| `IISWebApps` | `AzureAppServiceManagedInstance` | `Others` |
| `IISWebApps` | `ContainerApps` | `Others` |
| `IISWebApps` | `None` | `NotApplicable` |
| `IISWebApps` | `Others` | `Others` |
| `Oracle` | `AzureVM` | `Others` |
| `Oracle` | `FlexServerPG` | `AzureDatabaseMigrationService`, `Others` |
| `Oracle` | `None` | `NotApplicable` |
| `Oracle` | `Others` | `Others` |
| `SQLDatabase` | `AzureSQLVM` | `AzureDatabaseMigrationService`, `Others` |
| `SQLDatabase` | `None` | `NotApplicable` |
| `SQLDatabase` | `Others` | `Others` |
| `SQLDatabase` | `SqlDatabase` | `AzureDatabaseMigrationService`, `Others` |
| `SQLDatabase` | `SqlMI` | `AzureDatabaseMigrationService`, `Others` |
| `TomcatWebApps` | `AKS` | `Others` |
| `TomcatWebApps` | `AzureAppService` | `Others` |
| `TomcatWebApps` | `AzureAppServiceContainer` | `Others` |
| `TomcatWebApps` | `AzureAppServiceManagedInstance` | `Others` |
| `TomcatWebApps` | `ContainerApps` | `Others` |
| `TomcatWebApps` | `None` | `NotApplicable` |
| `TomcatWebApps` | `Others` | `Others` |
