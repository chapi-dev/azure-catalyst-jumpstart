# Azure Catalyst Jumpstart

> A repeatable, end-to-end lab to **discover, assess, migrate and modernize** a realistic legacy estate with
> [Azure Catalyst](https://azure.microsoft.com/products/catalyst/) (formerly Azure Migrate) and
> GitHub Copilot modernization - and then add AI to it.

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

## What you will exercise

| Phase | Azure Catalyst / GitHub Copilot capability | Status (Dec 2026) |
|-------|---------------------------------------------|-------------------|
| Discover | Appliance-based discovery (Hyper-V), software inventory, agentless dependency analysis | GA |
| Discover | AI application discovery (grouping, confidence, criticality) with the Catalyst agent | Preview |
| Discover | SQL Server and web app (IIS / Tomcat) discovery | GA |
| Discover | Oracle discovery with the **Azure Catalyst Collector** (offline, dedicated project) | Preview |
| Decide | Multi-strategy business case + Azure Value Uplift | Preview |
| Decide | Assessments: Azure VMs, Azure SQL MI / DB, App Service / AKS / Container Apps, Oracle -> PostgreSQL | GA / Preview |
| Design | AI-generated landing zone (CAF / WAF + IaC) and wave plan | Preview |
| Execute | Hyper-V replication and migration, SQL migration waves with DMS runbooks | GA / Preview |
| Modernize | GitHub Copilot modernization for .NET and Java -> Azure Container Apps, rulebooks, BYOM | GA / Preview |
| Modernize | Oracle -> Azure Database for PostgreSQL / **Azure HorizonDB** schema and app conversion | Preview |
| Secure | CVE flagging, code security scanning and fix with Copilot | Preview |
| AI | Add an AI agent on top of the modernized data (Microsoft Foundry) | - |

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
restricted or your quota is short. Override with `-Regions` / `-VmSizes`. Full details in
[docs/deploy.md](docs/deploy.md).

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
and `./scripts/Remove-Lab.ps1` when you are done. Azure Catalyst itself is free; migrated target resources are not.

## Repository layout

```
infra/            Bicep: resource group, network, Bastion, NAT, Key Vault, storage, Hyper-V host
scripts/          deploy.ps1, Get-LabStatus.ps1, Set-LabPower.ps1, Remove-Lab.ps1
host/             Runs on the Hyper-V host: bootstrap, nested datacenter build, guest templates
apps/             Legacy source code (the code you will modernize) and database scripts
docs/             Architecture, deployment, troubleshooting and the Azure Catalyst guide
```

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
