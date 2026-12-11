# 11 - Rostering: modernize in the cloud with the Copilot cloud agent

**Goal:** run the same **modernization agent** as in chapter 12, but **delegated to the GitHub Copilot cloud
agent** (`--delegate cloud`). The work runs on GitHub, in parallel with the local TimeClock run, and the result is
a **pull request**. Your machine can be switched off.

| | Chapter 12 (TimeClock) | Chapter 11 (Rostering) |
|--|--|--|
| Where | Local machine | GitHub Copilot cloud agent |
| Model | MAI Code 2 | GPT-6.2 Sol |
| Output | Commits on a local branch | Pull request |
| Limit | - | 1 hour per cloud agent job |

## Prerequisites

1. The code on a **github.com** repository, and a GitHub account **with access to it and a Copilot license that
   includes the cloud agent** (Pro, Pro+, Business or Enterprise).

   > In this lab the `gh` default account (an enterprise-managed user) cannot see the lab repository, so the cloud
   > run uses the repository owner's token **only in that terminal**:
   > `$env:GH_TOKEN = gh auth token -u <owner>` - `modernize` then shows `GitHub account: <owner> (env)`.
   > The local run in another terminal keeps its own account.

2. **Windows runner** for .NET Framework. The cloud agent runs on Ubuntu by default; the repo ships
   [`.github/workflows/copilot-setup-steps.yml`](../../.github/workflows/copilot-setup-steps.yml) with
   `runs-on: windows-latest` (it must be on the default branch).

3. **MCP server** - repository **Settings > Copilot > MCP servers**, paste and **Save MCP configuration**:

   ```json
   {
     "mcpServers": {
       "AppModDotNetUpgrade": {
         "type": "local",
         "command": "dotnet",
         "args": ["dnx", "Microsoft.GitHubCopilot.Modernization.Mcp", "--prerelease", "--yes", "--source", "https://api.nuget.org/v3/index.json"],
         "env": { "APPMOD_CALLER_TYPE": "modernize-cli" },
         "tools": ["*"]
       }
     }
   }
   ```

   ![MCP configuration](../images/11/01-mcp-config.png)

4. **Internet access** - **Settings > Copilot > Internet access**: disable the cloud agent firewall (Windows runners
   cannot use it and the tools download packages).

## Step 1 - Delegate plan creation

From a new terminal (any folder - the CLI clones the repository itself):

```powershell
$env:GH_TOKEN = gh auth token -u <owner>
modernize plan create "Modernize ContosoRostering (apps/contoso-roster-web) for Azure App Service: upgrade from .NET Framework 4.6 to .NET 10, move the SQL connection string to configuration with managed identity support, replace in-proc session state, log to console instead of local files. Keep SQL Server as the database." `
  --source https://github.com/<owner>/azure-catalyst-jumpstart --language dotnet `
  --plan-name rostering-appservice --model gpt-6.2-sol --delegate cloud
```

![Delegating to the cloud agent](../images/11/02-cloud-delegate.png)

The CLI clones the repo, prepares it for the cloud agent and creates the job; it prints the **pull request** and
the **agent session** links:

![Plan creation submitted](../images/11/03-cloud-submitted.png)

> **Monorepo behaviour.** With a repository URL as `--source`, the CLI auto-detects **every** assessable app
> (*root has no project file. Auto-detected 2 assessable sub-repos*) and delegates one job per app with the same
> prompt. In this run the second job (TimeClock) failed locally with *Branch 'rostering-appservice' already exists*,
> so only Rostering was delegated - which is what we wanted. To be deterministic, press **Ctrl+C** once the first
> job is submitted (the cloud job keeps running), or keep each app in its own repository.

## Step 2 - Watch the agent session

**Agents** tab (or the agent session link): the cloud agent sets up the environment, starts the MCP servers -
including **AppModDotNetUpgrade** - activates the same **create-modernization-plan** skill used locally, and
pushes `plan.md` + `tasks.json` to the PR branch. **Steer active session** lets you send instructions while it
works.

![Agent session](../images/11/04-agent-session.png)

> The PR also contains the modernization **skills** (`apps/contoso-roster-web/.github/skills/...`) - the CLI pushes
> them so the cloud agent can use them offline. That is why the PR shows thousands of added lines.

## Step 3 - Review the plan in the pull request

After about 25 minutes the session ends with *Created the modernization plan and task list*. Before finishing,
the cloud agent ran **secret scanning** and a **CodeQL** scan on its own changes, and removed the temporary skills -
the PR is down to `plan.md` + `tasks.json` (+156 lines).

![Plan created in the cloud](../images/11/05-plan-done.png)

The plan has **5 tasks**: upgrade to .NET 10, externalize SQL with managed identity, replace in-proc session state,
console logging, CVE remediation. It correctly flags the real difficulty: **ASP.NET Web Forms and `System.Web` do
not exist on .NET 10**, so the UI has to be migrated, not just retargeted. It also lists risks a human must
confirm: the cross-database query to `ContosoRosterArchive`, the TimeClock API dependency, and the lack of tests.

> **Findings.**
> - **Model:** `--model gpt-6.2-sol` was requested, but the session footer shows **GPT-6.1 Terra**. The CLI model
>   option does not reach the cloud agent, which uses the model configured on GitHub.
> - *Strict schema validation remains blocked by conflicting constraints in the supplied schema* - the agent
>   validated structure and dependencies, but not the strict JSON schema.
> - Migrating Web Forms is a rewrite; with the **1-hour job limit** the execution may need more than one session.

## Step 4 - Execute in the cloud

In the agent session box (*What would you like to do next?*), ask the same agent to continue on the same PR:

```text
Execute the modernization plan .github/modernize/rostering-appservice (tasks.json in order). Commit after each task. If the 1-hour limit is close, stop at a buildable state and summarize what remains.
```

## Step 5 - What the cloud agent produced

About 15 minutes later the PR has one commit per task plus a fix the agent found in its own review:

| Commit | Task |
|--------|------|
| `Upgrade rostering app to .NET 10` | 1 - .NET 10 (Web Forms rewritten as **Razor Pages**) |
| `Add managed identity SQL configuration` | 2 - `Microsoft.Data.SqlClient` 7 + Azure extension (`Authentication=Active Directory Managed Identity`) |
| `Replace in-process last-visit state` | 3 - in-proc session replaced by a validated, HttpOnly/Secure cookie |
| `Emit rostering logs to console` | 4 - structured JSON console logging |
| `Review modernized app dependency security` | 5 - Newtonsoft.Json 9.0.1 (CVE-2024-21907) gone, `System.Text.Json` |
| `Fix scale-out antiforgery and audit classification` | self-review - shared Data Protection key ring so antiforgery works across instances |

The agent **did not modify the legacy app**: it created a side-by-side project,
`apps/contoso-roster-web-modernized` (+ a test project), so both versions can be compared (28 files, +1,573 lines).

## Step 6 - Review the pull request (human in the loop)

Check out the PR branch in a separate worktree and verify it yourself:

```powershell
git fetch origin copilot/create-modernization-plan
git worktree add ..\pr1 origin/copilot/create-modernization-plan
cd ..\pr1\apps
dotnet build contoso-roster-web-modernized\modern.csproj -c Release           # 0 warnings, 0 errors
dotnet run --project contoso-roster-web-modernized-tests\modern-tests.csproj   # all PASS
dotnet list contoso-roster-web-modernized\modern.csproj package --vulnerable --include-transitive   # no vulnerable packages
```

Then run it in **Production** mode without a reachable database to see how it fails:

```powershell
cd contoso-roster-web-modernized
$env:ASPNETCORE_ENVIRONMENT = 'Production'; $env:ASPNETCORE_URLS = 'http://127.0.0.1:18081'
$env:DataProtection__KeyRingPath = "$env:TEMP\roster-keys"; mkdir $env:DataProtection__KeyRingPath -Force
$env:ConnectionStrings__ContosoRoster = 'Server=tcp:sql01.contoso.local,1433;Database=ContosoRoster;Authentication=Active Directory Managed Identity;Encrypt=True;Connect Timeout=3'
$env:TimeClockApiBase = 'http://localhost:9/timeclock'
dotnet run -c Release --no-build
# another terminal: Invoke-WebRequest http://127.0.0.1:18081/   -> 500, generic error page, no secrets
```

| Check | Result |
|-------|--------|
| Build (.NET 10) | OK - 0 warnings |
| Agent tests (custom console runner) | All PASS - config/managed identity, antiforgery across hosts, last-visit cookie, console logging, workflows |
| Vulnerable packages | None |
| All four pages exist (roster, coverage, assign shift, staff profile) | OK |
| SQL access | Parameterized stored procedures, as before |
| Failure without database | Generic error page, no secrets leaked, JSON logs on the console |

> **Review findings.**
> 1. **Errors are not diagnosable.** The log line is only *Unhandled request failure; request ID ...* - no exception
>    type or message. The agent's log filter removes all framework categories (including the exception handler
>    middleware), so an operator cannot tell a SQL login failure from a bug. Ask for the exception to be logged
>    (or add Application Insights).
> 2. **Tests are a custom console program**, not xUnit/MSTest - `dotnet test` does not discover them and CI test
>    reports will not show them.
> 3. **Cross-database query kept.** `GetStats` still reads `ContosoRosterArchive.dbo.ArchivedAssignments`; that works
>    on SQL Server / Azure SQL Managed Instance but **not on Azure SQL Database**. The agent flagged it as a risk in the
>    plan - the target database decision (chapter 10) must take it into account.
> 4. **Data Protection keys on a file path.** Fine on App Service (`/home` is shared by all instances), but for
>    containers prefer Azure Blob Storage + Key Vault for the key ring.
> 5. Generic names (`modern.csproj`, namespace `Modern`) - cosmetic, rename before merging.

## Step 7 - Ask the agent to fix the review findings

Comment on the pull request and mention **@copilot**:

```text
@copilot Review fixes before merge:
1. Log unhandled exceptions with type and message (keep secrets out) so operators can diagnose failures; do not filter out Microsoft.AspNetCore.Diagnostics.
2. Convert the custom test runner to an xUnit project discoverable by `dotnet test`.
3. Rename modern.csproj / namespace Modern to ContosoRostering.Web.
```

The agent reacts with 👀, starts a new session on the same branch and pushes one commit, *Address rostering review
feedback*:

![Review comment for the agent](../images/11/06-pr-review-comment.png)

| Finding | Fix by the agent |
|---------|------------------|
| Errors not diagnosable | New `SafeConsoleLoggerProvider` - logs exception type and message, redacts secrets |
| Custom test runner | xUnit project - `dotnet test` discovers **16 tests, all passing** |
| Generic names | `modern.csproj` -> `ContosoRostering.Web.csproj`, namespace `ContosoRostering.Web` |

Verify again before merging (same worktree commands as Step 6, now with `dotnet test`). The PR is no longer a draft.

Merge the PR into its base branch `rostering-appservice` (`main` keeps the legacy app so the lab can be rebuilt):

![PR merged](../images/11/07-pr-merged.png)

## Step 8 - Deploy to Azure App Service with a managed identity to SQL MI
> **Scripted path.** `./scripts/Deploy-Rostering.ps1` does this whole step from `main` (it checks out the merged
> branch in a temporary worktree): plan with SKU fallback, web app, VNet integration, settings, Directory Readers,
> server login + users through a temporary public endpoint that is always closed again, deploy, smoke test.
> Re-deploy code only with `-SkipDatabaseAccess`. See [Automation](../automation.md).


The databases are already on the SQL Managed Instance (chapter 09). The app connects **without passwords**, with
the web app's system-assigned managed identity, through the private VNet.

**App Service** (Spain Central, Linux, .NET 10, VNet-integrated into `vnet-catjs-migrated`):

```powershell
$rg = 'rg-catjs-migrated'; $app = 'app-catjs-rostering-<nnnn>'
az network vnet subnet create -g $rg --vnet-name vnet-catjs-migrated -n snet-appsvc --address-prefixes 10.20.2.0/24 `
  --delegations Microsoft.Web/serverFarms
az appservice plan create -g $rg -n asp-catjs-rostering -l spaincentral --is-linux --sku P0v3
az webapp create -g $rg -p asp-catjs-rostering -n $app --runtime "DOTNETCORE:10.0" --assign-identity '[system]'
az webapp vnet-integration add -g $rg -n $app --vnet vnet-catjs-migrated --subnet snet-appsvc
az webapp config set -g $rg -n $app --always-on true --vnet-route-all-enabled true --min-tls-version 1.2 --ftps-state Disabled
az webapp update -g $rg -n $app --https-only true
```

> `B1` returned *No available instances to satisfy this request* in Spain Central at the time; `P0v3` had capacity.

**Configuration** - the keys the modernized app reads:

```powershell
$cs = "Server=tcp:<mi>.<dns-zone>.database.windows.net,1433;Database=ContosoRoster;Authentication=Active Directory Managed Identity;Encrypt=True"
az webapp config connection-string set -g $rg -n $app -t SQLAzure --settings "ContosoRoster=$cs"
az webapp config appsettings set -g $rg -n $app --settings ASPNETCORE_ENVIRONMENT=Production `
  "DataProtection__KeyRingPath=/home/data/keys" "TimeClockApiBase=<timeclock-url>" WEBSITES_ENABLE_APP_SERVICE_STORAGE=true
az webapp config set -g $rg -n $app --startup-file "mkdir -p /home/data/keys && dotnet ContosoRostering.Web.dll"
```

`/home` is shared by all instances, so the Data Protection key ring (antiforgery across instances) works on App
Service.

**Database access for the managed identity.** The SQL MI identity needs the Entra role **Directory Readers** to
resolve Entra principals - assigning it requires **Privileged Role Administrator** or **Global Administrator**
(activate it in PIM):

```powershell
az rest --method post --url https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments `
  --body '{"principalId":"<sql-mi-principal-id>","roleDefinitionId":"88d8e3e3-8f55-4a1e-953a-9b9898b8876b","directoryScopeId":"/"}'
```

Then, connected as the MI Entra admin (temporarily through the public endpoint on port 3342, restricted by NSG to
your IP - or from inside the VNet):

```sql
-- master: a SERVER login, needed because the app queries ContosoRosterArchive from ContosoRoster
CREATE LOGIN [app-catjs-rostering-<nnnn>] FROM EXTERNAL PROVIDER;
-- ContosoRoster
CREATE USER [app-catjs-rostering-<nnnn>] FROM LOGIN [app-catjs-rostering-<nnnn>];
ALTER ROLE db_datareader ADD MEMBER [app-catjs-rostering-<nnnn>];
ALTER ROLE db_datawriter ADD MEMBER [app-catjs-rostering-<nnnn>];
GRANT EXECUTE TO [app-catjs-rostering-<nnnn>];
-- ContosoRosterArchive
CREATE USER [app-catjs-rostering-<nnnn>] FROM LOGIN [app-catjs-rostering-<nnnn>];
ALTER ROLE db_datareader ADD MEMBER [app-catjs-rostering-<nnnn>];
```

> **Finding - contained users break the cross-database query.** With `CREATE USER ... FROM EXTERNAL PROVIDER` (no
> server login) the staff and coverage pages worked but the home page returned 500: *The server principal ... is not
> able to access the database "ContosoRosterArchive" under the current security context* (Msg 916). The cross-database
> query the code review flagged (chapter 11, Step 6) needs a **server login** mapped in both databases - one more
> reason why the target is SQL Managed Instance and not Azure SQL Database.

**Deploy** the published app:

```powershell
dotnet publish apps\contoso-roster-web-modernized\ContosoRostering.Web.csproj -c Release -o publish
Compress-Archive publish\* rostering.zip -Force
az webapp deploy -g $rg -n $app --src-path rostering.zip --type zip
```

Close the temporary public endpoint afterwards (`az sql mi update ... --public-data-endpoint-enabled false`).

**Result:** `https://app-catjs-rostering-<nnnn>.azurewebsites.net` - all four pages (weekly roster, coverage, assign
shift, staff profile) return 200 with the real roster data, reading **SQL Managed Instance privately with a managed
identity** and no password anywhere. The TimeClock API is wired in chapter 12.

## Step 9 - A modern look and feel with a second cloud agent task

The migrated pages still looked like 2013, and the staff profile said *Time & attendance (TimeClock / Oracle)* after
chapter 13 had moved TimeClock to PostgreSQL. Both are UI work - a good second task for the cloud agent, this time
started from the CLI against the deployment branch:

```powershell
gh agent-task create -F docs/samples/modernize/rostering-ui-refresh-task.md --base rostering-appservice
```

The brief ([rostering-ui-refresh-task.md](../samples/modernize/rostering-ui-refresh-task.md)) asks for cards, a
navigation bar that marks the current page, M/E/N shift chips, coverage badges, a responsive two-column profile, WCAG
AA contrast, optional dark mode, the stale Oracle label fixed and a source caption per panel - **CSS only** (no
framework, no CDN), no change to page models, data access or routes, and the existing tests kept green.

The session starts four MCP servers - including **Playwright** to look at the rendered pages - reads the Razor views
and CSS, and delegates finding the test command to a subagent:

![Cloud agent session](../images/11/08-ui-refresh-agent-session.png)

About 20 minutes later: PR #2, 8 files (`_Layout.cshtml`, `site.css`, the five pages, one new test). Review before
merging: no `.cs` file under the web project changed, no "Oracle" left, and `dotnet test` passes **17 of 17** (16
existing + 1 new).

![PR ready](../images/11/10-ui-refresh-pr-ready.png)

Merge, then redeploy the code only:

```powershell
./scripts/Deploy-Rostering.ps1 -SkipDatabaseAccess
```

![Staff profile - rota from SQL MI, attendance from TimeClock on PostgreSQL; no more "Oracle"](../images/11/15-ui-refresh-staff.png)

![Weekly roster](../images/11/12-ui-refresh-weekly-roster.png)

![Coverage - status badges](../images/11/13-ui-refresh-coverage.png)

![Assign shift](../images/11/14-ui-refresh-assign-shift.png)

> *TimeClock service is not available* on the staff profile: TimeClock answers but cannot reach PostgreSQL - the
> flexible server had been stopped (lab cost automation). `./scripts/Repair-LabStorageAccess.ps1` starts it.
