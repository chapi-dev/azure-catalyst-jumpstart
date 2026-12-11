# 07 - Web app assessment and code insights with the modernization agent

**Goal:** assess the two legacy web apps (Rostering on IIS, TimeClock on Tomcat) for Azure PaaS targets, then
enrich the assessment with **code insights** produced by the **GitHub Copilot modernization agent**
(Modernize CLI), so the recommendation reflects the code changes each target needs.

| Who | Tool | Output |
|-----|------|--------|
| Cloud architect | Azure Catalyst portal | Web app assessment, code insights request |
| Developer / app owner | `modernize` CLI (GitHub Copilot modernization agent) | Code assessment uploaded back to Catalyst, plan, PR |

## Step 1 - Review the discovered web apps

Project **azure-catalyst-jumpstart-project** > **Discover** > **Web apps**. The appliance discovered five web apps:

| Web app | Server | Host | Framework | Support |
|---------|--------|------|-----------|---------|
| ContosoRostering | WEB01 | IIS | .NET 4.6 | Mainstream |
| Default Web Site | WEB01 | IIS | .NET 4.6 | Mainstream |
| Default Web Site / Microsoft Azure appliance site | APPL01 | IIS | .NET 4.8 | (the appliance itself - ignore) |
| **timeclock** | java01 | Tomcat | **JVM 1.8** | **Out of support**, 1 security risk |

![Discovered web apps](../images/07/01-web-apps-inventory.png)

## Step 2 - Create the web app assessment

Select **ContosoRostering** and **timeclock** only, then **Create assessment**.

**Basics** - name `webapps-assessment`. Catalyst adds the hosting servers automatically (2 web apps + WEB01 +
java01 = **4 workloads**) so costs are complete.

![Basics](../images/07/02-create-assessment-basics.png)

**General**

| Setting | Value | Why |
|---------|-------|-----|
| Default target location | Spain Central | Closest region to the hospital |
| Default environment | **Production** | Treat it as a real migration (Dev/Test pricing would under-estimate) |
| Migration preference | **Modernize (AI-ready)** | Prefer PaaS / cloud-native targets |
| Landing zones | Both included | Platform + application landing zone cost in TCO |
| Sizing | Performance-based, 1 day, 95th percentile | The appliance has > 24 h of performance data |
| Comfort factor | **1.3x** | Usual headroom in real projects |
| Azure Hybrid Benefit | Windows + Linux | Realistic licensing |
| Microsoft Defender for Cloud | Included | Security cost in the estimate |

![General](../images/07/03-create-assessment-general.png)
![Criteria](../images/07/04-create-assessment-criteria.png)

**Advanced** > Web app settings > **Edit defaults**: keep all three PaaS targets (App Service, AKS, Azure
Container Apps).

![Advanced](../images/07/05-create-assessment-advanced.png)
![Web app targets](../images/07/06-webapp-targets.png)

**Review + Create** - six target services are compared: App Service Code, App Service Container, App Service
Managed Instance, AKS, Azure Container Apps and Azure VM.

![Review](../images/07/07-create-assessment-review.png)

## Step 3 - Read the results (before code insights)

Both web apps are **Ready** (PaaS - Replatform). Recommended path with *Modernize (AI ready)*:
**136.28 USD/month** (compute 119.14 + Defender 17.13), **0.52 kgCO2e/month**.

| Option | Ready web apps | Monthly cost (USD) |
|--------|----------------|--------------------|
| **Recommended path** (ACA + App Service Code) | 2 | **136.28** |
| App Service Containers | 2 | 214.99 |
| App Service Code | 2 | 214.99 |
| App Service Managed Instance | 0 | 0 |
| AKS | 2 | 436.39 |
| Azure Container Apps | **1** | 29.48 |
| Servers to Azure VM (rehost) | 2 servers | 29.79 |

Only one app is ready for Container Apps: TimeClock (Java/Tomcat) can be containerized on Linux, while Rostering
(.NET Framework 4.6, Windows only) goes to **App Service Code**. That is exactly the gap code insights and the
modernization agent will close (.NET Framework -> modern .NET).

The **Code insights** tile and the **Code changes** column are empty: *Add code insights to refine your
migration or modernization plan*.

![Assessment overview](../images/07/08-assessment-overview.png)
![Recommended path](../images/07/09-assessment-recommended-path.png)

## Step 4 - Request code insights (at scale)

From the **Code changes** column of a row (or **Add code insights** in the toolbar) > **GitHub Copilot
modernization**. Opened from the *Web apps to Azure Container Apps* row, the panel lists only **timeclock**;
Rostering is requested later from its *App Service Code* row.

Requirements shown by the panel: valid Azure credentials (`az login`), **Decide & Plan expert** role on the
project, and an active GitHub Copilot license.

![Add code insights menu](../images/07/10-add-code-insights-menu.png)
![At scale code assessment](../images/07/11-add-code-insights-at-scale.png)

## Step 5 - Run the code assessment with the modernization agent

**5.1 Download the configuration file.** In the panel from Step 4 select **Download**. The browser saves
`code-insights-config.json`: one entry per web app (its Azure resource ID and the upload URL of the project's
code scan site) plus placeholders for the source repositories.

**5.2 Map each web app to its source code.** From the repository root, the script fills the placeholders with the lab application folders
(it matches the workload description: Tomcat/timeclock -> `apps/contoso-timeclock-java`, IIS/Rostering ->
`apps/contoso-roster-web`):

```powershell
./scripts/Set-CodeInsightsConfig.ps1 -Path "$env:USERPROFILE\Downloads\code-insights-config.json" `
    -OutFile "$env:USERPROFILE\Downloads\timeclock-config.json"
```

> The file contains your subscription and project IDs - do not commit it. To use a GitHub repository instead of a
> local folder, set `url` and `branch` in the `repos` entry (schema: https://aka.ms/modernize-CLI-schema).

**5.3 Check the prerequisites** in a new terminal (so `modernize` is on the PATH):

```powershell
modernize --version                        # 1.0.95
gh auth status                             # active account with a GitHub Copilot license
az account show --query user.name -o tsv   # identity with Decide & Plan expert (or Owner) on the project
```

![Prerequisites](../images/07/12-modernize-prereqs.png)

**5.4 Run the assessment:**

```powershell
mkdir C:\lab-modernize -Force; cd C:\lab-modernize
modernize assess --source "$env:USERPROFILE\Downloads\timeclock-config.json" --output-path C:\lab-modernize\timeclock
```

The agent (Copilot CLI + Claude Sonnet 5 by default):

1. validates the Azure Migrate/Catalyst resource - *Azure Migrate [Preview] is enabled*,
2. validates each repository and shows the web app resource ID it is mapped to,
3. downloads the modernization assessment tool on first run,
4. runs one task per repository in the **Assessment dashboard**.

![modernize assess running](../images/07/13-modernize-assess-running.png)

**5.5 Results.** In about two minutes the agent prints an **Assessment summary**, a **Migration wave plan**
(TimeClock lands in *Wave 2 - Core Cloud*, moderate effort) and **App Distribution**: the report is uploaded to
the project code scan site - `SUCCESS: Distribution complete: 1/1 app(s) distributed`.

![Assessment summary and distribution](../images/07/14-modernize-assess-summary.png)

The local HTML report (`<output-path>\reports-<timestamp>\index.html`) aggregates all apps:

![Aggregated assessment report](../images/07/15-aggregated-report.png)

The **Recommendations** tab proposes a modernization sequence (waves by effort) and maps each finding to an
Azure service - console logging with Azure Monitor, Azure Files for local storage, Azure Database for
PostgreSQL for Oracle:

![Report recommendations](../images/07/16-report-recommendations.png)
![Recommended Azure services](../images/07/17-report-azure-services.png)

Findings for TimeClock ([full report](../samples/code-insights/timeclock-report.md)):

| Issue | Category | Criticality | Story points | Where |
|-------|----------|-------------|--------------|-------|
| Avoid file system logging in configuration | Cloud readiness | Mandatory | 1 | `log4j.properties` (6) |
| File system - Java IO | Cloud readiness | Mandatory | 3 | `Db.java` |
| No Dockerfile found | Cloud readiness | Mandatory | 3 | - |
| Java version has reached end of support (1.8) | Upgrade | Mandatory | 8 | `pom.xml` |
| Oracle database found | Cloud readiness | Potential | 8 | `pom.xml` (ojdbc) |
| Jakarta EE version is not the latest stable | Upgrade | Optional | 8 | `pom.xml` |

> **Observations.**
> - The default (quick) coverage does **not** flag the vulnerable libraries planted in the app (log4j 1.2.17,
>   jackson-databind 2.9, commons-collections 3.2.1). They are handled in the CVE chapter.
> - *Codebase Insights* (AI-generated architecture docs) require `analysisCoverage: full` in an assessment
>   configuration file (`--assess-config`).
> - The Oracle dependency appears only as *Potential*: the Oracle -> PostgreSQL decision comes from the database
>   assessment (chapter 05) and is executed in chapter 13.

**5.6 Repeat for Rostering.** From the *Web apps to App service code* row: **Add code insights** > **GitHub
Copilot modernization** > **Download** (the browser names it `code-insights-config (1).json`), then:

```powershell
./scripts/Set-CodeInsightsConfig.ps1 -Path "$env:USERPROFILE\Downloads\code-insights-config (1).json" `
    -OutFile "$env:USERPROFILE\Downloads\rostering-config.json"
modernize assess --source "$env:USERPROFILE\Downloads\rostering-config.json" --output-path C:\lab-modernize\rostering
```

Two real-world obstacles appeared on the way (both now solved in the repo / documented in
[troubleshooting](../troubleshooting.md#modernize-cli-github-copilot-modernization-agent)):

1. **`No assessable projects found`** - Rostering was an ASP.NET *Web Site* (pages + `App_Code`, compiled by IIS,
   no project file). The agent needs MSBuild projects, so the app now ships `ContosoRostering.csproj` and
   `packages.config` (a common first step when modernizing legacy Web Sites).

   ![No assessable projects](../images/07/19-rostering-no-assessable-project.png)

2. **`Failed to install .NET AppCAT tool`** - the network blocked nuget.org; AppCAT was installed from the
   allowed internal feed.

   ![AppCAT install failed](../images/07/20-rostering-appcat-install-failed.png)

Findings for Rostering ([full report](../samples/code-insights/rostering-report.md)) - **0 mandatory blockers**,
4 potential, 4 optional, 24 story points:

| Issue | Criticality | Where |
|-------|-------------|-------|
| Access to external resources via HTTP | Potential | `TimeClockClient.cs` (call to TimeClock API) |
| SQL database connection detected | Potential | `Web.config` |
| Session state stored in-proc | Potential | `Web.config` |
| Local or network IO operations | Potential | `FileLogger.cs` |
| System.Data.SqlClient dependency (16) | Optional | `RosterRepository.cs`, `Web.config` |
| Connection strings without configuration builders | Optional | `Web.config` (plaintext password) |
| Upgrade to newer target framework | Optional | `.csproj` (.NET Framework 4.6) |
| Static content detected | Optional | `Content/` |

![Rostering aggregated report](../images/07/21-rostering-report.png)

## Step 6 - Code insights in Catalyst

After the upload, Catalyst creates a **code scan report** per web app (about 10 seconds after the CLI finishes)
and stores the counts on the discovered web app (`codeScanDetails`). In the assessment, the **Code changes**
column of Rostering shows **8**; selecting it opens **Code scan details** with *Issues (4)* = potential,
*Warnings (4)* = optional and *Information (0)*.

Right after the upload the **Web apps** list still shows `-` in **Code changes** - processing is asynchronous;
use **Refresh** after a few minutes:

![Code changes not yet available](../images/07/18-webapps-code-changes-pending.png)

![Code changes for Rostering](../images/07/22-code-changes-rostering.png)
![Code scan details](../images/07/24-code-scan-details.png)

> **Preview finding - Java reports are not ingested by the at-scale flow.** TimeClock (Tomcat) was uploaded
> three times (`Distribution complete: 1/1`, five files, HTTP 200 each time), but no code scan report was created
> and the web app keeps `codeScanDetails: null`, while the .NET report was processed in seconds. Removing the only
> incident without a file location (`No Dockerfile found`) did not change the result. You can check it yourself:
>
> ```powershell
> az rest --method get --url "https://management.azure.com/subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.ApplicationMigration/codeScanSites/<project>codescansite/codeScanReports?api-version=2026-05-12-preview" --query "value[].properties.{name:reportDetails.reportName,framework:configurations.reportFramework,status:reportDetails.status}"
> ```
>
> Workaround: upload the Java `report.json` with **Single code assessment with manual report upload** (ZIP); this
> path validates each file and shows the reason when a report is rejected.

### Step 6.1 - Manual ZIP upload for TimeClock

```powershell
$z = "$env:USERPROFILE\Downloads\timeclock-code-insights"
New-Item -ItemType Directory $z -Force | Out-Null
Copy-Item C:\lab-modernize\timeclock\reports-*\repos\contoso-timeclock-java\report.json "$z\contoso-timeclock-report.json"
Compress-Archive "$z\*" "$z.zip" -Force
```

In the assessment, row *Web apps to Azure Container Apps* > **Add code insights** > **GitHub Copilot
modernization** > **Single code assessment with manual report upload** > **Upload a ZIP file** > **Browse** >
**Upload**. When validation finishes, choose the report in the **Code insights report** list for `timeclock`,
then **Add** and **Recalculate**.

The manual panel also offers the third mode, **Request report via GitHub issue** (per web app, after
**Create new GitHub connection**), plus **View GitHub Copilot assessment reports** and **View GitHub connections**.

![Manual ZIP upload](../images/07/25-manual-zip-upload.png)

The ZIP is validated and the report (`contoso-timeclock-report`) appears in the **Code insights report** list -
the Java report itself is valid; only the at-scale ingestion fails.

![Report mapped to timeclock](../images/07/26-manual-report-mapped.png)

After **Add** + **Recalculate**, both web apps show code changes: **TimeClock -> Container Apps: 6**,
**Rostering -> App Service Code: 8**. TimeClock's readiness bar changes colour (from *Ready* to *Ready with
conditions*): the mandatory blockers found in the code (Java 8, file logging, local IO, no Dockerfile) now
condition the migration - something infrastructure discovery alone could not see.

![Code changes for both apps](../images/07/27-code-changes-both.png)

### Step 6.2 - Wave plan (first version)

**Generate wave plan** from the assessment creates `WavePlan_webapps-assessment_PaaSPreferred`: one wave, four
workloads, **136.28 USD/month**. The **Platform Landing Zone** (**451.95 USD/month**) is shown separately and must
exist before wave 1. The plan reports one risk - *partial inputs*: two workloads are not associated with an
application, there is no dependency data, and two workloads have no Production/Dev-Test environment tag. These
inputs are completed in later chapters and the plan is then regenerated.

![Wave plan](../images/07/23-wave-plan.png)

## Reference - how the integration works

1. A **web app assessment** must exist (code insights attach to it).
2. **Add code insights** > **GitHub Copilot modernization** offers three modes:
   - **At scale code assessment with automated report upload** - download a JSON config, add the repo paths,
     run it with the **Modernize CLI**; reports are uploaded to the project automatically. *(used in this lab)*
   - **Request via GitHub** - Catalyst opens an issue in the app repo through a GitHub App; the developer
     attaches the report to the issue and Catalyst syncs it.
   - **Single code assessment with manual report upload** - upload a ZIP with `report.json` files.
3. The **Code changes** column shows **Available**; the assessment is marked outdated > **Recalculate**.
4. The same agent then creates a **plan** (`plan.md`) and **executes** it (code changes, build validation,
   CVE fixes, commits) - chapters 11 to 13.

Install the agent (Windows x64/ARM64, requires `gh` authenticated):

```powershell
iex (irm 'https://raw.githubusercontent.com/microsoft/modernize-cli/main/scripts/install.ps1')
modernize --version   # 1.0.95 at the time of writing
```

Sources: [Add code insights by using GitHub Copilot modernization](https://learn.microsoft.com/azure/migrate/add-copilot-code-insights),
[Modernization agent quickstart](https://learn.microsoft.com/azure/developer/github-copilot-app-modernization/modernization-agent/quickstart).
