# Automation - what you click and what the scripts do

The guide is written portal-first: every screen you see in Azure Catalyst is a capability to explore, so those
steps stay manual. The **plumbing around them** - building the target environment, moving files out of the nested
lab, granting permissions, deploying the modernized apps - is scripted, so you can repeat the lab without
re-discovering every command and finding.

All scripts are idempotent (safe to re-run), use only the Azure control plane (`az`, `az vm run-command`), and share
state through `~/.azure-catalyst-jumpstart/`:

| File | Written by | Read by |
|------|-----------|---------|
| `<lab-rg>.json` | `deploy.ps1` | lab passwords for every script that touches the guests |
| `migration-target.json` | `New-MigrationTarget.ps1` | backup, export and deploy scripts |

## Who does what

| Chapter | In the portal (you) | Scripted |
|---------|--------------------|----------|
| 00-03 | Project, appliance, discovery, dependencies | `deploy.ps1` builds the whole estate; `Get-LabCredential.ps1` |
| 05 Oracle | Collector: credentials, start, **Export**; import ZIP; assessment | `Export-CollectorData.ps1` - copies the export ZIP from APPL02 to your Downloads |
| 07 Code insights | Web app assessment, *Add code insights*, download config | `Set-CodeInsightsConfig.ps1` maps the config to the lab repos; `modernize assess` |
| 09 Waves | Commit/create wave, **Configure settings** (upload CSV), parameters, **Start execution**, approvals | `Set-WaveWorkloadSettings.ps1` fills the CSV; `New-MigrationTarget.ps1` (RG, VNet, **SQL MI free offer**, storage, permissions); `Backup-SqlToAzure.ps1`; `Approve-WaveStep.ps1` (optional, CLI approval) |
| 10 SQL MI | Read the SQL assessment (readiness per target) | `Test-SqlMigration.ps1` - rows, objects, compatibility level SQL01 vs. MI, cross-database view; `-CompatibilityLevel 160` after testing |
| 11 Rostering | Watch the cloud agent session, review and merge the PR | `Deploy-Rostering.ps1` - App Service, managed identity to SQL MI, deploy, smoke test |
| 12 TimeClock | - | `modernize plan create` / `plan execute` (the agent does the work) |
| 13 Oracle | Schema conversion in VS Code (on the host), DMS migration in the portal | `New-PostgresTarget.ps1` - flexible server, databases, firewall, private endpoint, **Foundry gpt-5.2**, Oracle port forward and dictionary grants; `Install-ConversionWorkstation.ps1` - VS Code + PostgreSQL extension + psql 17 on the host; `Enable-PostgresExtensions.ps1` - the 13 extensions the conversion tool recommends + pg_cron; `Complete-TimeclockSchema.ps1` - search_path and the pg_cron job after deployment; `Start-OracleDataCutover.ps1` - stop writers before DMS; `Test-OracleDataMigration.ps1` - row counts, sequences, MV refresh after DMS; `Compare-OracleToPostgres.ps1` - business logic side by side on both databases; `Deploy-TimeClock.ps1` - Container Apps, managed identity to PostgreSQL, Rostering wiring |
| 14 Security | Security Insights (tags), Defender for Cloud, approve vulnerability baselines | `Set-SecurityBaseline.ps1` - TDE, orphaned users, owner and audit on SQL MI; pgaudit, logging and throttling on PostgreSQL; App Service logs; SQL vulnerability re-scan |
| 16 Cleanup | - | `Remove-MigrationTargets.ps1` - lists, then with `-Execute` deletes the migrated environment, Catalyst projects (`-IncludeCatalystProject`) and the lab (`-IncludeLab`), purging soft-deleted Foundry / Key Vault |

## Run order for chapters 05 and 09-11

```powershell
# once the Catalyst project has a managed identity (Execution runs > Grant access)
./scripts/New-MigrationTarget.ps1            # re-run when the SQL MI is Ready
./scripts/Backup-SqlToAzure.ps1              # before Start execution
# portal: Configure parameters with the values printed by New-MigrationTarget.ps1 > Start execution > approvals
./scripts/Test-SqlMigration.ps1             # before the SQL sign-off (chapter 10)
./scripts/Export-CollectorData.ps1           # after Export in the Collector (chapter 05)
./scripts/Deploy-Rostering.ps1               # after the SQL migration and the PR merge (chapter 11)
```

## Start of each session

```powershell
./scripts/Repair-LabStorageAccess.ps1   # reopens storage closed by tenant policy; starts PostgreSQL if stopped
```

## Prerequisites that need a human

| What | Why | Who |
|------|-----|-----|
| **Directory Readers** for the SQL MI identity | Create Entra users/logins in SQL MI | Global Administrator or Privileged Role Administrator (PIM) - `Deploy-Rostering.ps1` assigns it if you have the role, otherwise stops and tells you |
| Copilot cloud agent settings (MCP, internet access) | Chapter 11 | Repository admin, GitHub UI |
| `gh` account with access to the repo and a Copilot license | Chapters 07, 11, 12 | You |

## Things the scripts handle for you (found while building the lab)

- Shared-key access and public network access on the backup storage account can be switched off by tenant policy
  automation - scripts use **Entra ID** (`--auth-mode login`, user delegation SAS) and re-enable public access.
- The SQL MI subnet's NSG is managed by SQL MI once deployed - it is only created if missing.
- App Service capacity: `B1` may have *no available instances*; the deploy script falls back to the next SKU.
- The execution plan needs **Contributor on the subscription** and **RBAC Administrator on the backup storage** for
  the project identity, beyond *Grant access*.
- The modernized Rostering needs a **server login** (not a contained user) for its cross-database query.
