# Azure Catalyst guide

End-to-end walkthrough using the jumpstart estate. The project uses **private endpoints** - read
[Private networking](../private-networking.md) first. Each chapter lists goals, steps, the screenshots to capture
(`docs/images/<chapter>/`) and the Catalyst agent prompts to try.

## Highlights

| | Before | After | How |
|--|--|--|--|
| **Oracle database cost** | Oracle on an Azure VM: **2,580 USD/month** | Azure Database for PostgreSQL: **103.71 USD/month** (25x cheaper) | Performance-based assessment on 24 h of real utilization ([ch. 05](05-oracle-discovery.md)) |
| **Right-sizing** | 693 USD/month (configuration-based) | 103.71 USD/month (**-85%**) | Same Oracle database, sized on measured CPU/memory instead of allocated capacity |
| **TimeClock (Java)** | Java 8, log4j 1.2.17, 4 cloud blockers | Java 21, **107 CVEs fixed**, 36 tests, container | GitHub Copilot modernization agent, local, ~1 h 40 min ([ch. 12](12-timeclock-modernization-agent.md)) |
| **Rostering (.NET)** | ASP.NET Web Forms on .NET Framework 4.6 | Razor Pages on .NET 10, managed identity to SQL | Copilot cloud agent, pull request, ~15 min ([ch. 11](11-rostering-cloud-agent.md)) |
| **SQL Server** | SQL Server 2016 on a VM | Azure SQL Managed Instance (free offer) | Catalyst wave **execution plan** with DMS ([ch. 09](09-waves-and-execution-plan.md)) |
| **Oracle schema** | 27 objects incl. a PL/SQL package, `CONNECT BY` views, autonomous transaction, scheduler job | **92.9% converted automatically**, 100% after Copilot Ask/Fix/Resolve review; job on `pg_cron`; 16,894 rows moved by DMS, counts identical | VS Code PostgreSQL extension + Microsoft Foundry gpt-5.2, minutes ([ch. 13](13-oracle-to-postgresql.md)) |

Every number comes from the lab itself - and every finding along the way (preview gaps, workarounds) is
documented, so the lab can be repeated.

Portal steps are yours; the plumbing (target environment, file transfers, permissions, deployments) is scripted -
see [Automation](../automation.md).

| # | Chapter | Main capabilities | Status |
|---|---------|-------------------|--------|
| 0 | [Step 0 - Deploy the lab](step-0-deploy-the-lab.md) | What the template and `deploy.ps1` create, region/capacity selection, host build phases, day-to-day operation | Ready |
| 00 | [Tour the legacy estate](00-tour-the-legacy-estate.md) | The apps, the data, the debt | Ready |
| 01 | [Create the Azure Catalyst project](01-create-catalyst-project.md) | Project with private endpoint connectivity | Ready |
| 02 | [Deploy the Hyper-V appliance (APPL01)](02-deploy-hyperv-appliance.md) | Appliance over private endpoints, credentials, continuous discovery | Ready |
| 03 | [Inventory, software and dependencies](03-inventory-and-dependencies.md) | Action center, reserved tags, agentless dependency analysis, agent | Ready |
| 04 | [Applications discovered by AI](04-applications-discovered-by-ai.md) | Automatic application discovery, confidence, workloads per application, what to review | Ready |
| 05 | [Discover the Oracle database](05-oracle-discovery.md) | Physical appliance (no Oracle yet) vs. Azure Catalyst Collector, dedicated project, Oracle -> PostgreSQL assessment | Ready |
| 06 | [Business case: which way to Azure](06-business-case.md) | Multi-strategy business case (PaaS / IaaS / AVS), Decision briefings report, why PaaS | Ready |
| 07 | [Web app assessment and code insights](07-webapp-assessment-code-insights.md) | Web app assessment (6 PaaS targets), GitHub Copilot modernization agent code insights | Ready |
| 08 | [Application design, landing zone and wave plan](08-landing-zone-and-wave-plan.md) | Target per workload, readiness conditions, platform landing zone, AI wave plan risks | Ready |
| 09 | [Migration waves and the execution plan](09-waves-and-execution-plan.md) | Commit waves, wave from inventory, workload settings CSV, execution plan (runbook) | Ready |
| 10 | [SQL Server -> Azure SQL Managed Instance](10-sql-server-to-sql-mi.md) | SQL assessment, why MI (cross-database queries), source vs. target validation, compatibility level | Ready |
| 11 | [Rostering with the Copilot cloud agent](11-rostering-cloud-agent.md) | `modernize --delegate cloud`, MCP + Windows runner, PR review loop, App Service + managed identity to SQL MI, new UI by a second agent task | Ready |
| 12 | [TimeClock with the modernization agent](12-timeclock-modernization-agent.md) | Modernize CLI plan + execute (Java 8 -> 21, cloud readiness, Dockerfile), branch `modernize/timeclock`, before/after re-assessment | Ready |
| 13 | [Oracle -> Azure Database for PostgreSQL](13-oracle-to-postgresql.md) | Schema conversion (VS Code + Microsoft Foundry gpt-5.2), DMS data migration, app code to PostgreSQL | Ready |
| 13b | [PL/SQL deep dive](13b-plsql-deep-dive.md) | Package, autonomous transaction, `CONNECT BY`, `MERGE`, `BULK COLLECT`, scheduler: what the AI converted, what Copilot fixed, what changed, how equivalence was proven (1,263 values, 0 differences) | Ready |
| 14 | [Security: before, during and after](14-security.md) | Security Insights (on-premises risk), what PaaS removes, Defender for Cloud, SQL vulnerability assessment, post-migration baseline | Ready |
| 15 | [Add AI: a staffing assistant](15-add-ai.md) | Foundry agent with OpenAPI (TimeClock) and MCP (roster via Data API builder) tools, managed identities, evaluation, human in the loop | Design (not yet run) |
| 16 | [Clean up and costs](16-cleanup-and-costs.md) | What exists, cost per resource, pause without deleting, `Remove-MigrationTargets.ps1` | Ready |
