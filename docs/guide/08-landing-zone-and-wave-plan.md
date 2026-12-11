# 08 - Application design, landing zone and wave plan

**Goal:** turn the business case decision (chapter 06, *PaaS preferred*) into a target design per workload, see what
the platform landing zone and the AI wave plan add, and review their risks before committing waves (chapter 09).

| Who | Where | What |
|-----|-------|------|
| Cloud architect | Azure Catalyst portal > **Plan > Application design**, **Plan > Wave plan** | Target mapping, landing zone, waves |

## Step 1 - Application design: the target for every workload

**Plan > Application design**, planning on assessment `estate-assessment` with the selected path **PaaS
preferred**:

![Application design](../images/08/01-application-design.png)

| Workloads | Source (#) | Target (#) | Strategy | Readiness |
|-----------|-----------:|-----------|----------|-----------|
| Network components | on-premises | Azure networking services (6) | Replatform | - |
| Servers to be retained (the Catalyst appliances) | 2 | Azure Arc (2) | Retain | - |
| Oracle instances | 1 | Azure Database for PostgreSQL (1) | Refactor | **Ready with conditions** |
| SQL instances | 1 | Azure SQL Managed Instance (1) | Replatform | Ready |
| Web apps | 2 | App Service Code (2) | Replatform | Ready |

The *Code changes* column takes the code insights from chapter 07 (**Add code insights**). **Download as Markdown**
and **Export as Excel** share the design. *Related artifacts* links the **Wave plan** and the **Platform landing
zone** generated from the same design.

## Step 2 - Why Oracle is "Ready with conditions"

Open the Oracle row:

![Oracle instances to Azure Database for PostgreSQL](../images/08/05-design-oracle-to-postgresql.png)

| Item | Value |
|------|-------|
| Recommended configuration | Memory Optimized, v4 series, 2 vCores, 16 GB |
| Estimated monthly cost | **106.31 USD** (compute 81.06, security 15, storage 10.25) |
| Conditions | Some readiness checks could not be evaluated with the discovery user's access; TLS version outside the supported range; recommendation based on VM-level data |

The conditions are about **evidence**, not blockers: the Catalyst Collector (chapter 05) reads the database with a
limited user. Chapter 13 resolves them with the real tools - schema conversion, then data migration with DMS.

## Step 3 - Platform landing zone

The design also produces a **Platform landing zone** proposal (*Related artifacts* > **Preview Platform landing
zone**): the shared Azure foundation - hub networking, firewall, identity, management - that the workloads land in,
following the Cloud Adoption Framework. Its cost is shown separately (the wave plan reports **US$3,923.05 a month**
for shared services such as Firewall and Virtual Network) and is not part of the business case.

> In this lab the landing zone document had not been generated (the artifact stayed *pending*) and the preview
> stayed empty. The lab deploys a minimal target instead - one VNet in Spain Central with subnets for SQL MI, App
> Service and Container Apps (`New-MigrationTarget.ps1`, chapter 09). For a production estate, start from the Azure
> landing zone accelerators.

## Step 4 - The AI wave plan

**Plan > Wave plan** groups workloads into waves from dependencies, readiness and the selected path, and explains its
reasoning:

![Wave plan](../images/08/03-wave-plan.png)

| Waves | Applications | Workloads | Risks | Est. monthly Azure cost |
|------:|-------------:|----------:|------:|------------------------:|
| 1 | 0 | 14 | 1 | US$484.36 |

![Wave plan with reasoning and risks](../images/08/04-wave-plan-full.png)

The risk it raises is the one chapter 04 warned about:

> **Risk 01 (Medium)** - Some input data is missing: 11 workloads aren't associated with an application, dependency
> analysis [incomplete]. *Mitigation:* run automatic application discovery, or associate the workloads with their
> application on the Applications page.

A plan built on partial inputs can put dependent workloads in different waves. Fix the inputs, then **Regenerate**.
Chapter 09 commits the waves and explains why the lab rebuilt them from inventory.

Next: [09 - Migration waves and the execution plan](09-waves-and-execution-plan.md).
