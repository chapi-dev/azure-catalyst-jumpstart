# 06 - Business case: which way to Azure

**Goal:** compare the ways to move the estate to Azure with the **multi-strategy business case**, export the
**Azure Modernization and Migration Report**, and record why this lab takes the **PaaS (modernize)** path.

| Who | Where | What |
|-----|-------|------|
| Cloud architect / sponsor | Azure Catalyst portal > **Decide > Business case**, **Decide > Decision briefings** | Compare paths, export the report |

## The paths

Azure Catalyst computes every path from the same discovery and assessment data:

| Path | What moves | Typical trade-off |
|------|------------|-------------------|
| **Modernize - PaaS preferred (AI ready)** | Databases to managed PaaS (SQL MI, Azure Database for PostgreSQL), web apps to App Service / Container Apps | Largest saving and least to operate; needs application-team work |
| **Lift and shift to Azure (IaaS)** | Servers to Azure VMs, as they are | Fastest and lowest risk; keeps OS, patching and DBA work |
| **Lift and shift to Azure VMware Solution** | VMware estate to AVS | Almost no change; postpones modernization |
| **Stay on-premises** | Nothing | Baseline for comparison |

## Step 1 - The business case in the portal

**Decide > Business case** > `estate-businesscase` (multi-strategy, based on `Estate-Assessment`):

![Business cases](../images/06/10-business-case-list.png)

![Paths side by side](../images/06/11-business-case-paths.png)

For the whole estate (14 workloads), yearly:

| Path | Future cost | Savings |
|------|------------:|--------:|
| **PaaS preferred** (selected) | **US$110.69k** | **US$56.84k** |
| Lift and shift to Azure | US$139.31k | US$28.22k |
| Lift and shift to AVS | US$167.53k | US$0 |

*PaaS preferred* is selected because the migration preference is **Modernize (AI ready)**: PaaS wherever a workload
is PaaS-ready, IaaS only where it is not. Platform landing zone costs are not included (chapter 08).

![Business case detail](../images/06/12-business-case-paths-full.png)

**Edit assumptions** changes the inputs (labour cost, electricity, licensing, Hybrid Benefit, reservations);
**Recompute** refreshes the numbers.

## Step 2 - Export the report (Decision briefings)

**Decide > Decision briefings** > **Generate Report** produces two documents from a business case and an assessment:
the **Azure Modernization and Migration Report** and the **Security Insights Report**. **Download** gets them as
PowerPoint/PDF.

![Decision briefings](../images/06/13-decision-briefings.png)

The report for the Oracle workload (ORA01 and its database, chapter 05), as generated in this lab:
[azure-migrate-report-paas-preferred.pdf](../samples/business-case/azure-migrate-report-paas-preferred.pdf)
(62 pages).

![Paths in the report](../images/06/01-report-paths-comparison.png)

| Path | Yearly cost | Savings | Report highlights |
|------|------------:|--------:|-------------------|
| Current (on-premises) | $238.74K | - | Highest 3-year cost ($498.35K), 2 end-of-life technologies, high DBA effort |
| **Modernize (AI ready) - recommended** | **$71.91K** | **$166.83K (69.9%)** | No Oracle licensing, low DBA effort, data ready for Fabric / AI |
| Lift and shift to Azure | $148.07K | $90.67K (38.0%) | Low complexity, free Extended Security Updates, DBA effort stays high |
| Azure VMware Solution | $238.74K | $0 | Keeps VMware tools; smallest Azure benefit, modernization postponed |

![Outcomes](../images/06/02-report-outcomes.png)

The report also proposes a sequence - **Exit -> Modernize -> Optimize**: move what can move as it is to leave the
datacenter, modernize funded by those savings, then optimize.

![Exit, modernize, optimize](../images/06/03-report-exit-modernize-optimize.png)

![Financial summary](../images/06/04-report-financial-summary.png)

For Oracle specifically it recommends **Azure Database for PostgreSQL**, ready after minor remediation - *one or more
procedural languages identified in source are not supported* (the PL/SQL package that chapter 13 converts):

![Oracle to PostgreSQL in the report](../images/06/05-report-oracle-to-postgresql.png)

The alternatives are in the appendix:

![Rehost alternative](../images/06/06-report-rehost-alternative.png)

![AVS alternative](../images/06/07-report-avs-alternative.png)

## Step 3 - The decision: PaaS

There is more than one valid way to Azure. A datacenter exit under time pressure would start with **lift and shift**
(the report's "Exit" step); a VMware estate with no appetite for change would look at **AVS**. This lab takes the
**PaaS path** for every workload that is ready for it:

| Workload | Decision | Chapter |
|----------|----------|---------|
| SQL Server 2016 | Azure SQL Managed Instance | 09 |
| Rostering (ASP.NET Web Forms) | Modernize to .NET 10, App Service | 11 |
| TimeClock (Java 8) | Modernize to Java 21, Container Apps | 12, 13 |
| Oracle | Convert to Azure Database for PostgreSQL | 13 |
| Catalyst appliances | Retain (tooling) | - |

Why:

1. **Cost** - the largest saving in every view (69.9% for Oracle in the report; US$56.84k a year for the estate),
   and the Oracle licence disappears instead of moving to Azure.
2. **Less to operate** - no OS, patching or database engine to run; backups and HA are platform features.
3. **Risk retired** - SQL Server 2016 and Ubuntu 18.04 are out of support; rehosting them only buys time.
4. **AI ready** - data in managed PaaS services is what chapter 15 builds on.
5. **The tools make it feasible** - the GitHub Copilot modernization agent and the PostgreSQL schema conversion turned
   weeks of refactoring into hours (chapters 11-13).

The cost: application-team time and more change at once. The execution chapters show what that took in practice.

Next: [08 - Application design, landing zone and wave plan](08-landing-zone-and-wave-plan.md).
