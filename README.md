# Azure Catalyst Jumpstart

> A repeatable, end-to-end lab to **discover, assess, migrate and modernize** a realistic legacy estate with
> [Azure Catalyst](https://azure.microsoft.com/products/catalyst/) (formerly Azure Migrate) and
> GitHub Copilot modernization - and then add AI to it.

## Highlights - what you will do

| Phase | Hands-on | Chapter |
|-------|----------|---------|
| **Deploy** | One script (Bicep + PowerShell) builds a nested Hyper-V "datacenter" in the first region with capacity | [Step 0](docs/guide/step-0-deploy-the-lab.md) |
| **Discover** | Catalyst project over **private endpoints**, Hyper-V appliance, software inventory, **agentless dependency map** | [01](docs/guide/01-create-catalyst-project.md)-[03](docs/guide/03-inventory-and-dependencies.md) |
| | **AI application discovery** - servers grouped into applications with confidence | [04](docs/guide/04-applications-discovered-by-ai.md) |
| | **Oracle discovery** with the Azure Catalyst Collector, 24 h performance collection | [05](docs/guide/05-oracle-discovery.md) |
| **Decide** | **Multi-strategy business case / TCO** (PaaS, IaaS, AVS) and the *Decision briefings* report | [06](docs/guide/06-business-case.md) |
| | Assessments: SQL MI / SQL DB / SQL VM, web apps to 6 PaaS targets, Oracle -> PostgreSQL; **code insights** from GitHub Copilot modernization | [07](docs/guide/07-webapp-assessment-code-insights.md), [10](docs/guide/10-sql-server-to-sql-mi.md) |
| | **Security Insights**: end-of-support software, CVEs, missing protection on-premises | [14](docs/guide/14-security.md) |
| **Plan** | **Application design**, **platform landing zone**, AI-generated **wave plan** and its risks | [08](docs/guide/08-landing-zone-and-wave-plan.md) |
| **Execute** | Waves from inventory, workload settings CSV, **execution plan** (runbook) migrating SQL Server -> SQL MI with DMS | [09](docs/guide/09-waves-and-execution-plan.md) |
| **Modernize** | .NET Web Forms -> .NET 10 with the **Copilot cloud agent** (pull request), App Service + managed identity | [11](docs/guide/11-rostering-cloud-agent.md) |
| | Java 8 -> 21 with the **modernization agent** (plan + execute, CVE fixes, tests, Dockerfile), before/after re-assessment | [12](docs/guide/12-timeclock-modernization-agent.md) |
| | Oracle -> PostgreSQL: **deploy a Microsoft Foundry model** for the schema conversion, Copilot Ask/Fix/Resolve, DMS data migration, app code to PostgreSQL, Container Apps | [13](docs/guide/13-oracle-to-postgresql.md), [13b PL/SQL](docs/guide/13b-plsql-deep-dive.md) |
| **Secure** | Defender for Cloud and SQL vulnerability assessment on the migrated estate, post-migration baseline (TDE, audit, pgaudit) | [14](docs/guide/14-security.md) |
| **Add AI** | Staffing assistant in Foundry over the modernized data (OpenAPI + MCP tools, managed identities) - design | [15](docs/guide/15-add-ai.md) |
| **Clean up** | Costs per resource, pause, delete everything with one script | [16](docs/guide/16-cleanup-and-costs.md) |

## Results in numbers

| | Before | After | How |
|--|--|--|--|
| **Oracle database cost** | Oracle on an Azure VM: **2,580 USD/month** | Azure Database for PostgreSQL: **103.71 USD/month** (25x cheaper) | Performance-based assessment on 24 h of real utilization ([ch. 05](docs/guide/05-oracle-discovery.md)) |
| **Right-sizing** | 693 USD/month (configuration-based) | 103.71 USD/month (**-85%**) | Same Oracle database, sized on measured CPU/memory instead of allocated capacity |
| **Whole estate (14 workloads)** | Lift and shift: 28.22k USD/year saved | **PaaS preferred: 56.84k USD/year saved** | Multi-strategy business case ([ch. 06](docs/guide/06-business-case.md)) |
| **TimeClock (Java)** | Java 8, log4j 1.2.17, 4 cloud blockers | Java 21, **107 CVEs fixed**, 36 tests, container | GitHub Copilot modernization agent, local, ~1 h 40 min ([ch. 12](docs/guide/12-timeclock-modernization-agent.md)) |
| **Rostering (.NET)** | ASP.NET Web Forms on .NET Framework 4.6 | Razor Pages on .NET 10, managed identity to SQL | Copilot cloud agent, pull request, ~15 min ([ch. 11](docs/guide/11-rostering-cloud-agent.md)) |
| **SQL Server** | SQL Server 2016 on a VM | Azure SQL Managed Instance (free offer) | Catalyst wave **execution plan** with DMS ([ch. 09](docs/guide/09-waves-and-execution-plan.md)) |
| **Oracle schema** | 27 objects incl. a PL/SQL package, `CONNECT BY` views, autonomous transaction, scheduler job | **92.9% converted automatically**, 100% after Copilot Ask/Fix/Resolve review; job on `pg_cron`; 16,894 rows moved by DMS, counts identical | VS Code PostgreSQL extension + Microsoft Foundry gpt-5.2, minutes ([ch. 13](docs/guide/13-oracle-to-postgresql.md)) |
| **Security** | 6 of 6 servers at risk, Python 3.6 with 40 CVEs, SQL Server out of support | No OS to patch; SQL vulnerability findings **17 -> 8** after the baseline (TDE, orphaned users, audit) | Security Insights + Defender for Cloud ([ch. 14](docs/guide/14-security.md)) |

Every number comes from the lab itself - and every finding along the way (preview gaps, workarounds) is
documented, so the lab can be repeated.

One script deploys a fake "on-premises" datacenter for **Contoso General Hospital** inside Azure (nested
Hyper-V), with two connected internal applications that really run, generate traffic and carry the typical
technical debt of a 2010-era hospital IT estate. You then use Azure Catalyst as if it were a real migration.

```
                          ┌──────────────────────── Azure: rg-app-catalyst-jumpstart ────────────────────────┐
                          │                                                                                   │
  You ── Azure Bastion ──►│  HVHOST01  (Windows Server 2022, Standard_D16s_v5, nested Hyper-V)                │
                          │  ┌───────────── "Contoso datacenter" 192.168.100.0/24 (NAT) ──────────────────┐   │
                          │  │                                                                            │   │
                          │  │  WEB01  WS2016 + IIS + ASP.NET 4.x ──HTTP──►  JAVA01  Ubuntu 18.04 +       │   │
                          │  │   Contoso Rostering (staff shifts)            Tomcat 8 + Java 8            │   │
                          │  │        │ TDS 1433                              Contoso TimeClock           │   │
                          │  │        ▼                                             │ SQL*Net 1521        │   │
                          │  │  SQL01  WS2016 + SQL Server 2016                     ▼                     │   │
                          │  │   ContosoRoster + ContosoRosterArchive       ORA01  Oracle Linux 8 +       │   │
                          │  │                                               Oracle Database Free         │   │
                          │  │                                               TIMECLOCK (PL/SQL heavy)     │   │
                          │  │                                                                            │   │
                          │  │  APPL01  Azure Catalyst appliance (Hyper-V)                                │   │
                          │  │  APPL02  Azure Catalyst Collector (offline Oracle discovery)               │   │
                          │  └────────────────────────────────────────────────────────────────────────────┘   │
                          │  Key Vault (private endpoint) · NAT Gateway                                        │
                          └───────────────────────────────────────────────────────────────────────────────────┘
```

## Before and after

The same application - Contoso Rostering - in the "on-premises" datacenter and after the migration and modernization
(.NET 10 on App Service, SQL Managed Instance, TimeClock on Container Apps + PostgreSQL). The new interface was built
by the Copilot cloud agent from a one-paragraph task ([ch. 11, Step 9](docs/guide/11-rostering-cloud-agent.md#step-9---a-modern-look-and-feel-with-a-second-cloud-agent-task)).

| | Before: ASP.NET Web Forms on IIS + SQL Server 2016 + Oracle | After: Azure PaaS |
|--|--|--|
| **Weekly roster** | ![Legacy weekly roster](docs/images/00/04-roster.png) | ![Modern weekly roster](docs/images/11/12-ui-refresh-weekly-roster.png) |
| **Coverage** | ![Legacy coverage](docs/images/00/05-coverage.png) | ![Modern coverage](docs/images/11/13-ui-refresh-coverage.png) |
| **Staff profile** (roster + TimeClock data) | ![Legacy staff profile](docs/images/00/06-staff-profile.png) | ![Modern staff profile](docs/images/11/15-ui-refresh-staff.png) |
| **Assign shift** (checked against the working-time rules) | ![Legacy assign shift](docs/images/00/07-assign-blocked.png) | ![Modern assign shift](docs/images/11/14-ui-refresh-assign-shift.png) |

## The scenario

Contoso General Hospital runs two internal applications that nobody wants to touch:

| App | Stack | What it does |
|-----|-------|--------------|
| **Contoso Rostering** | ASP.NET Web Forms 4.x on IIS (WEB01) + SQL Server 2016 (SQL01) | Weekly shift roster per department (Emergency, ICU, Pediatrics, Surgery, Internal Medicine, Maternity), staffing coverage vs. minimums, extra-shift assignment |
| **Contoso TimeClock** | Java 8 / Servlets / JSP on Tomcat 8 (JAVA01) + Oracle Database (ORA01) | Badge clock-in/out, worked hours, night hours, overtime and EU working-time compliance (11h rest, 48h week) implemented in PL/SQL |

They are **coupled**: before assigning an extra shift, Rostering calls the TimeClock REST API to check the
working-time rules. 120 employees (`EMP-1001`..`EMP-1120`) follow the same 8-day rotation in both databases,
so roster and clock data match. Simulated badge terminals and ward managers keep both apps busy every 5
minutes, so Azure Catalyst dependency analysis sees real connections.

Both apps carry deliberate, realistic debt for Catalyst and GitHub Copilot to find: end-of-support OS and
database versions, plaintext connection strings, local log folders, InProc session state, cross-database
queries, concatenated dynamic SQL, Oracle-only SQL and PL/SQL (`CONNECT BY`, `DECODE`, `MERGE`, packages,
autonomous transactions, Scheduler jobs, materialized views) and dependencies with published CVEs
(log4j 1.2.17, jackson-databind 2.9.8, commons-collections 3.2.1, Newtonsoft.Json 9.0.1).
See [docs/architecture.md](docs/architecture.md#intentional-legacy-debt).

The step-by-step walkthrough lives in [docs/guide](docs/guide/README.md).

## Quick start

Prerequisites: an Azure subscription where you are **Owner** (role assignments are created), Azure CLI 2.60+
with Bicep, PowerShell 7+, and ~16 vCPU of Dv5 quota in one of the candidate regions.

```powershell
git clone https://github.com/chapi-dev/azure-catalyst-jumpstart.git
cd azure-catalyst-jumpstart
az login
./scripts/deploy.ps1                       # picks the first region with capacity
./scripts/Get-LabStatus.ps1 -Watch         # ~60-90 min until "READY"
```

`deploy.ps1` tries `swedencentral, francecentral, eastus2, italynorth, polandcentral, japaneast, southeastasia`
in that order and sizes `Standard_D16s_v5 -> D16ds_v5 -> D16as_v5`, skipping any region where the SKU is
restricted or your quota is short. Override with `-Regions` / `-VmSizes`. What it creates and why:
[Step 0 - Deploy the lab](docs/guide/step-0-deploy-the-lab.md); all parameters in [docs/deploy.md](docs/deploy.md).

Then connect: **Azure portal > `vm-catjs-hvhost` > Connect > Bastion**, user `labadmin`, password from Key Vault:

```powershell
az keyvault secret show --vault-name <kv-name> -n host-admin-password --query value -o tsv
```

## Cost

Rough pay-as-you-go estimate (varies by region; check the [pricing calculator](https://azure.microsoft.com/pricing/calculator/)):

| Item | While running | While stopped |
|------|---------------|---------------|
| Hyper-V host `D16s_v5` Windows (or Linux rate with `-UseHybridBenefit`) | ~1.5 USD/h (~0.8 with AHB) | 0 |
| Azure Bastion Basic | ~0.19 USD/h | ~0.19 USD/h |
| NAT Gateway + public IPs | ~0.06 USD/h | ~0.06 USD/h |
| Premium SSD 128 + 512 GB | ~3 USD/day | ~3 USD/day |

The host auto-shuts down daily at 19:00 UTC (`-AutoShutdownTime`). Use `./scripts/Set-LabPower.ps1 -State Stop|Start`
and `./scripts/Remove-MigrationTargets.ps1` when you are done ([chapter 16](docs/guide/16-cleanup-and-costs.md)). Azure Catalyst itself is free; migrated target resources are not.

## Repository layout

```
infra/            Bicep: resource group, network, Bastion, NAT, Key Vault, storage, Hyper-V host
scripts/          deploy.ps1, Get-LabStatus.ps1, Set-LabPower.ps1, Remove-Lab.ps1 + migration helpers
                  (New-MigrationTarget, Backup-SqlToAzure, Export-CollectorData, Deploy-Rostering, ...)
host/             Runs on the Hyper-V host: bootstrap, nested datacenter build, guest templates
apps/             Legacy source code (the code you will modernize) and database scripts
docs/             Architecture, deployment, troubleshooting and the Azure Catalyst guide
```

## Portal vs. scripts

The guide is portal-first - you click through every Azure Catalyst capability. The plumbing around it (target
environment, file transfers out of the nested lab, permissions, deployments) is scripted and idempotent. See
[docs/automation.md](docs/automation.md) for who does what and the run order.

## Important notes

- The Azure Catalyst project uses **private endpoint connectivity**. Some capabilities behave differently
  (integrated tools, CSV export, preview features) - see [docs/private-networking.md](docs/private-networking.md).
- This is a **lab**. Nested Hyper-V in Azure as a migration *source* is not an officially supported topology;
  discovery and assessment behave like on-premises, replication is a best-effort lab exercise.
- Windows Server and SQL Server use **evaluation / Express** media (180-day evaluation for Windows).
  Oracle Database Free is used under Oracle's free license terms.
- Never reuse the lab credentials, code or "anti-patterns" in production: they are intentionally insecure.

## License

[MIT](LICENSE)
