# 04 - Applications discovered by AI

**Goal:** see how Azure Catalyst groups discovered workloads into **applications** automatically, how much to trust
that grouping, and what to review before planning.

| Who | Where | What |
|-----|-------|------|
| Cloud architect | Azure Catalyst portal > **Discover > Applications** | Review auto-discovered applications, confidence, workloads |

Prerequisites: discovery running (chapters 02-03), dependency analysis enabled (chapter 03, Step 5) and the Oracle
data from the Catalyst Collector (chapter 05). Automatic application discovery runs by itself once inventory,
software and dependency data are in.

## Step 1 - The project overview

**Overview** summarizes the journey: *Discover* (3 applications, 14 inventory items, 1 discovery issue), *Decide*,
*Plan* (2 applications and 9 workloads committed in waves) and *Execute*. **View applications** opens the list.

![Project overview](../images/04/01-project-overview.png)

## Step 2 - Review the applications

**Discover > Applications** lists what the AI grouped:

![Applications](../images/04/02-applications-list.png)

| Application | Type | Workloads | Confidence | Complexity / criticality | Code changes |
|-------------|------|----------:|-----------:|--------------------------|--------------|
| `Application_oracle` | Packaged | 4 | 96% | Medium / Medium | Available |
| `Application_sql` | Custom | 5 | 95% | Medium / Medium | Available |
| `Application_application` | Custom | 6 | 95% | Medium / Medium | - |

All three are **System**-managed, with a *Recommended to review* flag: the grouping is a proposal. *Code changes*
shows **Available** for the two applications that received code insights from the GitHub Copilot modernization agent
in chapter 07.

## Step 3 - What is inside each application

Open an application > **Overview** for the distribution by workload type and OS support, then **Workloads**.

![Application_oracle overview](../images/04/03-application-oracle-overview.png)

**Application_oracle** - the TimeClock stack, found from the dependency map (WEB01 -> JAVA01 -> ORA01, chapter 03):

![Application_oracle workloads](../images/04/04-application-oracle-workloads.png)

| Workload | Category | Support status |
|----------|----------|----------------|
| ORA01 | Server | Mainstream |
| `ora01:1521` | Database (Oracle) | Mainstream |
| JAVA01 | Server | **Out of support** (Ubuntu 18.04) |

**Application_sql** - the Rostering stack:

![Application_sql workloads](../images/04/06-application-sql-workloads.png)

| Workload | Category | Support status |
|----------|----------|----------------|
| WEB01 | Server | Extended |
| ContosoRostering, Default Web Site | Web apps (IIS) | - |
| SQL01 | Server | Extended |
| MSSQLSERVER | Database (SQL Server) | **Out of support** |

**Application_application** - correct technically, wrong for planning: it groups the two **Azure Catalyst
appliances** (APPL01, APPL02) and their IIS sites (Appliance Configuration Manager). They are migration tooling, not
a business application; the reserved tags from chapter 03 already mark them `AzM_MigrationIntent: Retain`.

![Application_application workloads](../images/04/05-application-appliances-workloads.png)

## Step 4 - Review before you plan

| Check | In this lab |
|-------|-------------|
| Does each application match a real business service? | Oracle = TimeClock, SQL = Rostering. The appliance group is tooling |
| Are cross-application dependencies right? | Rostering calls the TimeClock API (WEB01 -> JAVA01) - the two applications must be planned together or the call kept working across environments |
| Names | Rename to business names (**Edit**) - `Application_sql` says nothing to a hospital |
| Missing workloads | The wave plan (chapter 08) still reports 11 workloads not associated with an application: associate them or the plan runs on partial inputs |

> Confidence scores of 95-96% describe how sure the grouping algorithm is, not whether the grouping fits your
> business. Treat the result as a first draft that saves the inventory work, then correct it.

Next: [06 - Business case](06-business-case.md).
