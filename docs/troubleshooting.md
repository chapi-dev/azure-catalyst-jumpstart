# Troubleshooting

Logs on the host: `C:\CatalystLab\logs\bootstrap.log`, `C:\CatalystLab\logs\build-lab.log`.
Status: `C:\CatalystLab\status.json`. Completed steps: `C:\CatalystLab\state\*.done`.

To **retry** after fixing something: delete the marker of the failed step (if it exists) and run
`Start-ScheduledTask CatalystLab-Build` (or reboot the host).

| Symptom | Likely cause | Fix |
|---------|--------------|-----|
| `deploy.ps1`: "No region ... has capacity" | Quota or SKU restriction | `az vm list-usage -l <region>`; request quota or pass `-Regions` / `-VmSizes` |
| `run-command failed ... Failed to resolve management.azure.com` | Transient DNS/network on your machine | Re-run `deploy.ps1` (idempotent; reuses the saved credentials) |
| `az keyvault secret show` -> `ForbiddenByConnection` | By design: Key Vault is private | Use `./scripts/Get-LabCredential.ps1` |
| Status stays `rebooting` | Bootstrap task did not start | Bastion to host, `Get-ScheduledTask CatalystLab-Build`, `Start-ScheduledTask CatalystLab-Build` |
| `Hyper-V` cannot start VMs | Host created with Trusted Launch | Redeploy with the default `-HostSecurityType Standard` |
| `media-*` step fails | Download URL moved | Update the URL in `host/LabConfig.psd1`, re-run `deploy.ps1` (re-uploads artifacts) |
| `vm-SQL01` fails | SQL setup error | In SQL01: `C:\Program Files\Microsoft SQL Server\130\Setup Bootstrap\Log\Summary.txt` |
| `verify-apps` times out on JAVA01 | Oracle still installing, or Maven build failed | `ssh labadmin@192.168.100.32` -> `sudo tail -f /var/log/lab-ora01-setup.log`; on JAVA01 `sudo tail /var/log/lab-java01-setup.log` and `/var/log/cloud-init-output.log` |
| ORA01 sits at the graphical installer | GRUB boot command was not typed in time | The build types `inst.ks=hd:LABEL=OEMDRV:/ks.cfg inst.text` into GRUB and retries 3 times. Manually: `Import-Module C:\CatalystLab\host\LabCommon.psm1; Start-KickstartInstall -VmName ORA01 -OsDisk V:\CatalystLab\VMs\ORA01\ORA01-os.vhdx` |
| Rostering page shows "TimeClock service is not available" | JAVA01/ORA01 down | `Invoke-RestMethod http://192.168.100.31:8080/timeclock/api/health` |
| Appliance cannot resolve `*.privatelink.*` endpoints (private endpoint project) | Guest DNS is not Azure DNS | Guests use `168.63.129.16` (reachable through the host NAT, resolves the private DNS zones linked to `vnet-catjs`). Check with `Resolve-DnsName <kv>.vault.azure.net -Server 168.63.129.16` |
| Host deallocated at an unexpected time | Your tenant may run its own cost automation (seen in Microsoft managed demo tenants: nightly deallocation by an external principal) besides the lab 19:00 UTC schedule | `az monitor activity-log list --resource-id <vm-id>` shows the caller. Start again with `./scripts/Set-LabPower.ps1 -State Start`, or keep it up overnight with `./scripts/Keep-LabRunning.ps1 -WatchUntil (Get-Date).AddHours(12)` |
| Nested VMs have no internet | NAT missing after host rebuild | `Get-NetNat`; `New-NetNat -Name CatalystLabNat -InternalIPInterfaceAddressPrefix 192.168.100.0/24` |

Useful guest commands:

```powershell
# From the host
Get-VM | Format-Table Name, State, CPUUsage, MemoryAssigned, Uptime
$cred = Get-Credential Administrator    # lab-guest-password
Invoke-Command -VMName SQL01 -Credential $cred { Get-Service MSSQLSERVER }
```

```bash
# ORA01
sudo systemctl status lab-oracle-setup oracle-free-26ai
sudo su - oracle -c 'sqlplus / as sysdba'
# JAVA01
sudo systemctl status tomcat8; tail -f /var/log/contoso/timeclock.log
```

## Modernize CLI (GitHub Copilot modernization agent)

| Symptom | Cause | Fix |
|---------|-------|-----|
| `No assessable projects found in ...contoso-roster-web` | ASP.NET *Web Site* (no `.csproj`/`.sln`) | The repo now ships `ContosoRostering.csproj` + `packages.config` |
| `Pre-assessment failed: Failed to install .NET AppCAT tool ... Unable to load the service index for source https://api.nuget.org/v3/index.json` | Network blocks nuget.org (corporate proxy / TLS inspection) | Install AppCAT from your allowed feed: `dotnet tool install --tool-path "$env:LOCALAPPDATA\Microsoft\VisualStudio\AppModernizationExtension\Tools" --add-source <your-feed>/v3/index.json dotnet-appcat` |
| `Could not determine the installed GitHub Copilot CLI version` | `modernize` launched from inside another Copilot CLI session (`COPILOT_*` env vars) | Run it from a plain terminal |
| `Branch '<plan-name>' already exists locally` with `--delegate cloud` on a monorepo | The CLI delegates one job per detected app and reuses the plan name as branch | Expected for the 2nd app; press Ctrl+C after the first job is submitted, or use one repo per app |
| Cloud delegation: repository not found / 404 | The `gh` account cannot see the repo | Run that terminal with `$env:GH_TOKEN = gh auth token -u <owner>` |
| **Add code insights**: *Failed to add the GitHub Copilot assessment reports* (no detail in the portal) | Activity log: `ResourceNotFoundException: The requested resource 'WebApp' does not exist` - the source web app left discovery (e.g. Tomcat stopped at cutover) | Map code insights before the cutover; afterwards compare the CLI reports (chapter 12, Step 5) |

## Migration waves and execution plans

> Wave plan / Execution runs pages show *Failed to load* while the API works: the project's artifact storage
> account has public network access disabled (tenant policy remediation). Run `./scripts/Repair-LabStorageAccess.ps1`.

| Symptom | Cause | Fix |
|---------|-------|-----|
| Step fails with *1 input validation error* but the inputs look right | The portal hides the cause | Execution runs > **Download** > `executionStatus.json` > `errorDetails.errors[].message` |
| `SqlMi.SubscriptionAccessCheckForbidden` in *SQL Migration Setup* | The project managed identity lacks Contributor on the **target subscription** (RG scope is not enough) | `az role assignment create --assignee-object-id <project-mi> --assignee-principal-type ServicePrincipal --role Contributor --scope /subscriptions/<sub>` then **Retry** |
| `Forbidden ... Microsoft.Authorization/roleAssignments/write` on the backup storage account | The plan grants the SQL MI read access to the backups; Contributor cannot assign roles | Role Based Access Control Administrator for the project identity on that storage account, then **Retry** |
| Validation: *combination is not supported for Execution Plans* (Oracle + DMS) | Execution plans only automate SQL Server today | Use `MigrationMethod = Others` and track it manually |
| *value must not have leading or trailing whitespace* | Pasted value with a space | Re-type / paste the value cleanly |

## Oracle to PostgreSQL conversion (VS Code)

| Symptom | Cause | Fix |
|---------|-------|-----|
| `ORA-01017: invalid credential or not authorized` on **Load Schemas** | Extra character (often a trailing space) pasted into the password | Use the eye icon and remove it |
| Discovery: *1/5 checks passed* (`SELECT_CATALOG_ROLE`, `SELECT ANY DICTIONARY`, `SYS.ARGUMENT$`, `V$RESOURCE_LIMIT` failed) | The schema owner has no dictionary access | Run `./scripts/New-PostgresTarget.ps1` (grants them as SYSDBA on ORA01), then **Refresh Discovery** |
| Fix stays on *Selecting database...* for a long time | The database picker opened at the top of the VS Code window, waiting for input | Select `pg-validation / schema_validation` in the picker |
| Fix ends with *blocked* / *Tool does not exist*, nothing changed | The chat session lost the extension's migration tools (long session, or **Copilot Fusion**) | New chat (**+**), choose a specific model (GPT-6.1 Sol worked), run **Fix** again; or correct the file in `postgres_ddl` and use **Resolve** |
| Fix on the package row: *no PostgreSQL object could be identified* | Packages are converted member by member | Expand the package and run Fix on each member |
| `setup.ps1`: *psql was not found on PATH* | VS Code started before `Install-ConversionWorkstation.ps1` changed the machine PATH | `$env:Path += ';C:\Tools\pgsql\bin'` in that terminal |
| `psql.exe` exits silently (code `0xC0000135`) | Visual C++ runtime missing on Windows Server | `Install-ConversionWorkstation.ps1` installs it |
| `setup.ps1`: *the DDL package changed after setup was generated* | Setup generated before Fix/Resolve edits | Rename `setup/` (if it has no `journal/`), **Refresh**, **Setup instruction** again |
| DMS: *The migration runtime could not be provisioned* | With private access, the DMS principal cannot read/peer the VNet (*access denied*, visible only in the migration resource via the API) | Network Contributor on the VNet + Private DNS Zone Contributor on the zone for *Azure OSS Database Migration Service* and *... Network Integration* (`New-PostgresTarget.ps1`), retry **Set up runtime** |
| DMS migration *Failed* seconds after **Migrate** (*PreMigrationValidation ... blocker-level failure*) | `FlashbackPrivilegeCheck`: DMS needs `FLASHBACK ANY TABLE` and `EXECUTE ON SYS.DBMS_FLASHBACK`, even when the user owns the schema. Details only in the API (`preMigrationValidations`) | Grant both (`New-PostgresTarget.ps1`), start a new migration |
| TimeClock in Container Apps: `/api/health` DOWN, *The connection attempt failed* | The privatelink zone linked to the VNet resolves the server to a private endpoint in another, unpeered VNet | One `privatelink.postgres.database.azure.com` zone per VNet (`Deploy-TimeClock.ps1`) |
| `az containerapp ... --env-vars DB_URL=...&...`: *'...' is not recognized as an internal or external command* | `az.cmd` runs through `cmd.exe`, which splits at `&` | Call `python -m azure.cli` from the CLI folder (`Deploy-TimeClock.ps1`) |
| Fix says *partial completion, not marked Converted* | It compiled and checked the routine but cannot prove it matches Oracle | Review / test it, then **Resolve** |
