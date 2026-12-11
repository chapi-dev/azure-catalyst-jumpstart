# 16 - Clean up and costs

**Goal:** know what the lab costs while you use it, how to pause it without losing work, and how to delete
everything when you are done.

## What exists after the guide

| Resource group | Created in | Contents |
|----------------|-----------|----------|
| `rg-app-catalyst-jumpstart` | Step 0 | The "datacenter": Hyper-V host, Bastion, NAT Gateway, Key Vault |
| `rg-azcatalyst-project` | Chapters 01, 05 | Azure Catalyst projects (main + Oracle), appliance resources, private endpoints, Key Vault, storage, replication vault |
| `rg-catjs-migrated` | Chapters 09-15 | SQL Managed Instance, PostgreSQL flexible server, App Service, Container Apps + registry, two Database Migration Services, Microsoft Foundry, Log Analytics, backup storage, VNet |
| `ME_cae-catjs_...` | Chapter 13 | Managed by Container Apps - deleted with its environment |

Outside resource groups: the Catalyst project identity's **Contributor on the subscription** (chapter 09), the SQL MI
identity's **Directory Readers** role in Entra ID (chapter 11 - goes away with the identity), and your local state
files in `~/.azure-catalyst-jumpstart/` (they contain passwords).

## Costs

Indicative pay-as-you-go figures - check the [pricing calculator](https://azure.microsoft.com/pricing/calculator/)
for your region.

| Resource | Billed by | Order of magnitude | How to save |
|----------|-----------|--------------------|-------------|
| Hyper-V host D16s_v5 | Hour while running | ~1.5 USD/h | `Set-LabPower.ps1 -State Stop`; daily auto-shutdown |
| Bastion, NAT Gateway, disks | Always | ~10 USD/day | Delete the lab when done |
| Azure Catalyst projects | - | **Free** (private endpoints and storage: a few USD/month) | - |
| SQL MI **free offer** | 720 vCore-hours/month free for 12 months | 0 within the allowance, then General Purpose rates | **Stop it** when not used: `az sql mi stop` (the overview shows the hours left) |
| PostgreSQL B2s (Burstable) + 32 GB | Hour while running + storage | tens of USD/month | `az postgres flexible-server stop` (it restarts by itself after 7 days) |
| App Service plan P0v3 | Hour, even with no traffic | tens of USD/month | Scale down or delete the plan |
| Container Apps (1 vCPU, 2 GiB, min 1 replica) | vCPU/memory-seconds | tens of USD/month | `--min-replicas 0` to scale to zero |
| Container Registry Basic | Day | ~5 USD/month | - |
| Database Migration Service | - | No charge for these offline migrations | Delete after the migration |
| Microsoft Foundry `gpt-5.2` | Tokens | Cents per conversion / question | - |
| Log Analytics | GB ingested | Small - watch `pgaudit` `MISC` (chapter 14) | Lower retention, fewer categories |
| Defender for Cloud plans | Per resource per hour | ~15 USD/month per database server / app plan | Subscription-level decision |

### Pause without deleting

```powershell
./scripts/Set-LabPower.ps1 -State Stop                                   # the datacenter
az sql mi stop -g rg-catjs-migrated --mi <sqlmi>                          # keeps the free vCore-hours
az postgres flexible-server stop -g rg-catjs-migrated -n <psql>
az containerapp update -g rg-catjs-migrated -n ca-catjs-timeclock --min-replicas 0
```

Start again with `Set-LabPower.ps1 -State Start`, `az sql mi start`, `az postgres flexible-server start` and
`./scripts/Repair-LabStorageAccess.ps1` (it also starts PostgreSQL).

## Delete everything

```powershell
./scripts/Remove-MigrationTargets.ps1                                     # lists what would be deleted
./scripts/Remove-MigrationTargets.ps1 -IncludeCatalystProject -IncludeLab -Execute
```

What it does, in this order:

1. Deletes `rg-catjs-migrated` (all migrated workloads; waits for the SQL MI and its virtual cluster) and **purges**
   the Foundry account - Foundry and Key Vault keep deleted resources in *soft delete*, so the same names could not
   be reused otherwise.
2. With `-IncludeCatalystProject`: removes the project identities' role assignments **outside** the deleted groups
   (the subscription Contributor from chapter 09), deletes `rg-azcatalyst-project` and purges its Key Vault.
3. With `-IncludeLab`: runs `Remove-Lab.ps1` (datacenter resource group + Key Vault purge).
4. Deletes the matching local state files (passwords).

Dry run in this lab:

```text
==> Plan
    - delete resource group rg-catjs-migrated (and its managed Container Apps group)
    - purge Foundry account aif-catjs-.... (swedencentral)
    - remove role assignment 'Contributor' on /subscriptions/<sub>
    - delete resource group rg-azcatalyst-project
    - purge Key Vault azure-catalyst....kv
    - delete resource group rg-app-catalyst-jumpstart and purge its Key Vault (Remove-Lab.ps1)
```

**Not deleted by the script** - remove them yourself if you created them:

- GitHub: the lab branches (`modernize/timeclock`, `modernize/timeclock-postgres`, `rostering-appservice`), pull
  requests, the GitHub connection created in chapter 07 for *Request report via GitHub issue*.
- Entra ID: app registrations or group assignments you added by hand (the jumpstart itself creates none).
- The appliance registration keys and Collector files on your PC (`Downloads`).

## Before you share screenshots or the repository

- Blur subscription IDs, tenant names, user accounts and resource suffixes in screenshots.
- Remove `LAB-CONNECTIONS.txt` from the host desktop (chapter 13 credentials).
- Never commit `~/.azure-catalyst-jumpstart/*.json`.
