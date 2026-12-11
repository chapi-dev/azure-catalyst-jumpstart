# 12 - TimeClock: modernize with the GitHub Copilot modernization agent

**Goal:** let the **modernization agent** (Modernize CLI) turn the legacy TimeClock (Java 8, Tomcat, file
logging) into an app ready for **Azure Container Apps**, using the code insights from chapter 07 as input.
The agent writes the plan, changes the code, builds with Maven, fixes its own errors and commits.

| Mode | Command | Used for |
|------|---------|----------|
| Local | `modernize plan create` -> `modernize plan execute` | **TimeClock (this chapter)** - every step visible |
| Cloud | same commands with `--delegate cloud` (Copilot cloud agent opens a PR) | Rostering (chapter 11) |

Oracle stays as the database here; the Oracle -> Azure HorizonDB conversion is chapter 13.

## Prerequisites

1. **Modernize CLI** and authenticated `gh` / `az` (chapter 07, Step 5).
2. **JDK 21** and **Maven** - the agent builds after each change to validate it. *Maven* is the standard Java build
   tool: it reads `pom.xml`, downloads the libraries from Maven Central and packages `timeclock.war`.

   ```powershell
   winget install --id Microsoft.OpenJDK.21 -e
   # Maven: download apache-maven-3.9.x-bin.zip from https://maven.apache.org/download.cgi, extract it and add <folder>\bin to PATH
   # open a NEW terminal, then:
   java -version   # 21
   mvn -v          # 3.9.x
   ```

   Check that Maven Central is reachable from your network (`Invoke-WebRequest https://repo.maven.apache.org/maven2/`).
3. **Work on a branch.** The lab build deploys the *legacy* code from `main` (`apps/`). Keep the modernized code on
   its own branch so the lab stays repeatable:

   ```powershell
   git switch -c modernize/timeclock
   ```

## Step 1 - Create the modernization plan

The code assessment from chapter 07 (`report.json`) is passed as context so the plan addresses its findings:

```powershell
modernize plan create "Modernize TimeClock for Azure Container Apps: upgrade to Java 21 LTS, log to console instead of files, remove local file system dependencies, externalize configuration to environment variables, and add a Dockerfile. Keep Oracle as the database for now." `
  --source apps\contoso-timeclock-java --language java --plan-name timeclock-aca `
  --assess-file-path C:\lab-modernize\timeclock\reports-<timestamp>\repos\contoso-timeclock-java\report.json `
  --model mai-code-2 --overwrite
```

**Choosing the model.** Every command accepts `--model <id>` (or press **M** in the interactive menu); the default
is `claude-sonnet-5`. `modernize help models` lists them all (Claude, GPT, Gemini, Grok, MAI Code). This lab uses
**MAI Code 2** for TimeClock and **GPT-6.2 Sol** for Rostering (chapter 11). `--overwrite` replaces a previous plan
with the same name.

The agent loads the **create-modernization-plan** skill and reads the repository and the assessment report:

![Plan creation with MAI Code 2](../images/12/01-plan-create-running.png)

After about 4 minutes the agent prints the **Modernization plan summary** and writes the plan to
`apps/contoso-timeclock-java/.github/modernize/timeclock-aca/` (`plan.md` + `.metadata/tasks.json`; ignored by git).
Copies: [plan.md](../samples/modernize/timeclock-aca-plan.md), [tasks.json](../samples/modernize/timeclock-aca-tasks.json).

![Plan summary](../images/12/02-plan-summary.png)

| # | Task (type) | Skill / notes |
|---|-------------|---------------|
| 1 | Upgrade to Java 21 LTS (*upgrade*) | Keeps javax Servlet/JSP, no Jakarta migration |
| 2 | Capture pre-modernization baseline (*setupBaseline*) | Test cases + mock strategy for Oracle |
| 3 | Console-only logging (*transform*) | `migration-log-to-console` |
| 4 | Environment configuration, no local files (*transform*) | Replaces `/etc/contoso/timeclock.properties` |
| 5 | Integration tests in mock mode (*integrationTest*) | No live Azure resources |
| 6 | CVE scan and remediation (*security*) | `validate-cves-and-fix` - catches the CVEs the quick assessment missed |
| 7 | Dockerfile for Container Apps (*containerization*) | Non-root, configurable port |

The agent answered its own questionnaire from the prompt (no infrastructure provisioning, mock verification,
CVE remediation included, keep Oracle). **Review the plan before executing** - edit `plan.md`/`tasks.json` if
something is not what you want.

## Step 2 - Execute the plan

```powershell
modernize plan execute --source apps\contoso-timeclock-java --language java --plan-name timeclock-aca --model mai-code-2
```

The agent runs the tasks in dependency order and shows them as a checklist:

![Executing the plan](../images/12/03-execute-running.png)

**Self-review.** After each change the agent reviews its own diff hunk by hunk - does it change behaviour, is it in
the scope of the task, does it break a *rulebook*? Below it flags an out-of-scope test file as *Major* and accepts
a UTF-8 fix in `ClockServlet`. (*Rulebook compliance: not evaluated* - rulebooks let an organization enforce its
own standards; see `modernize rulebook`.)

![Self-review of each change](../images/12/04-execute-self-review.png)

Each completed task becomes **one commit** on the branch, so the history reads as a migration log:

| Commit | Task |
|--------|------|
| `modernize: upgrade TimeClock to Java 21` | 1 - Java 21 |
| `test: freeze TimeClock migration baseline` | 2 - baseline (snapshot of the original source + test cases + Oracle mock data) |
| `Transform TimeClock logging to console only` | 3 - console logging |
| `chore(timeclock): externalize database configuration` | 4 - environment configuration |
| `fix(timeclock): decode clock form as UTF-8` | found during self-review |
| `test: verify TimeClock migration behavior` | 5 - integration tests |

Total duration with MAI Code 2: about **1 h 40 min** for the 7 tasks. Do not edit the app folder while the plan is
executing.

## Step 3 - Results

The agent ends with an **execution summary** - all 7 tasks *Success* - and the command to list the changes per
commit:

![Execution summary](../images/12/05-execute-summary.png)

| Area | Before | After |
|------|--------|-------|
| Runtime | Java 1.8 | **Java 21** (`maven.compiler.release` 21, enforcer `[21,22)`) |
| Logging | log4j **1.2.17** to `/var/log/contoso/timeclock.log` | **log4j 2.26** to the console |
| Configuration | `/etc/contoso/timeclock.properties` on the host | `DB_URL`, `DB_USER`, `DB_PASSWORD` environment variables, clear error if missing |
| Dependencies | jackson-databind 2.9.8, commons-collections 3.2.1, ... | **107 CVEs remediated**, final scan 0 CVEs |
| Tests | none | **36** frozen-baseline scenarios (JUnit 5 + embedded Tomcat + Failsafe), Oracle mocked |
| Packaging | WAR copied to a VM | Multi-stage **Dockerfile** + `.dockerignore`, non-root user, `PORT`, health check on `/api/health` |

Note how the **CVE task found what the quick assessment did not** (chapter 07): the vulnerable libraries planted in
the legacy app are all fixed.

The modernized code lives on branch
[`modernize/timeclock`](https://github.com/chapi-dev/azure-catalyst-jumpstart/tree/modernize/timeclock) -
`main` keeps the legacy app so the lab can be rebuilt.

## Step 4 - Verify (human in the loop)

Never merge agent output without checking it yourself:

```powershell
cd apps\contoso-timeclock-java
mvn -B clean verify                                   # Tests run: 36, Failures: 0, Errors: 0
docker build --platform linux/amd64 -t timeclock:modernized .
docker run -d --name tc-test -p 18080:8080 timeclock:modernized
Invoke-WebRequest http://localhost:18080/api/health   # 503 until DB_* are set (expected)
docker exec tc-test id                                # uid=10001(timeclock) - not root
docker logs tc-test                                   # Tomcat logs on the console
docker rm -f tc-test
```

> **Finding - the agent's image did not start.** The first image built fine (the agent reported *verified image
> build*) but the container exited at once: `env: 'bash': No such file or directory`. The Dockerfile copied Tomcat
> onto an **Alpine** JRE image, and Tomcat's `catalina.sh` needs bash. The 36 tests use *embedded* Tomcat, so they
> could not catch it. Fix (commit `fix(timeclock): run on the Tomcat image ...`): use the official
> `tomcat:9-jdk21-temurin-noble` image as the runtime stage, keep the non-root user. After the fix the container
> starts as `uid=10001`, logs to the console, and `/api/health` answers
> `503 {"status":"DOWN","error":"Missing required Oracle database environment variable(s): DB_URL, DB_USER, DB_PASSWORD"}`
> - exactly the externalized-configuration behaviour we asked for.

## Step 5 - Re-assess the modernized code (before / after)

Run the same assessment on the modernized code - here the final branch `modernize/timeclock-postgres` (chapter 13
moved it from Oracle to PostgreSQL):

```powershell
cd <worktree>\apps\contoso-timeclock-java
modernize assess --source . --output-path C:\lab-modernize\timeclock-after --format markdown --delegate local --no-tty
```

It takes about 1.5 minutes. Result (`report.json` kept in
[docs/samples/modernize/timeclock-postgres-report.json](../samples/modernize/timeclock-postgres-report.json)):

| | Before (legacy, chapter 07) | After (modernized) |
|---|---|---|
| Java | 1.8 - *end of support* (mandatory) | 21 - *not the latest LTS* (optional) |
| Logging | log4j 1.x to a file - 6 mandatory incidents | console - none |
| Local file IO (`Db.java`) | mandatory | none (config from environment variables - optional note) |
| Dockerfile | missing (mandatory) | present - none |
| Oracle database | found (potential) | none - PostgreSQL |
| Mandatory incidents | **10** | **4**, all in `TimeClockPostMigrationIT.java` |
| Total issues / incidents | 6 / 12 | 8 / 10 |

Read the "after" column with care - **the tool is a scanner, a human decides**:

- The 4 mandatory incidents (*hardcoded IP*, *local HTTP calls*, *unsecure protocol*) are the integration test
  calling the embedded Tomcat at `http://127.0.0.1:<port>`. They are false positives - test code never runs in Azure.
- *Java version not the latest LTS* and *Jakarta EE version* also match `src/test/test-cases/testdata/source-snapshot/pom.xml`,
  a copy of the legacy source that the agent kept as test data.
- *Environment variables/system properties* is the externalized configuration we asked for (optional, informational).

So the real cloud blockers went from 10 to 0; the issue count went up only because the new tests are scanned too.

### Upload the "after" report to Catalyst

Same path as chapter 07, Step 6.1: ZIP the `report.json` and use **Add code insights** > **GitHub Copilot
modernization** > **Single code assessment with manual report upload** > **Upload a zip file**. The assessment still
shows the "before" numbers (14 code changes for the two apps):

![Code insights before](../images/12/06-code-insights-before.png)

The report is validated, and it can be selected for `timeclock`:

![After report uploaded](../images/12/07-after-report-uploaded.png)
![After report mapped](../images/12/08-after-report-mapped.png)

> **Finding - you cannot add code insights to a source that is gone.** **Add** fails with *Failed to add the GitHub
> Copilot assessment reports*. The activity log has the real reason - `ResourceNotFoundException: The requested
> resource 'WebApp' does not exist`. Chapter 13's cutover (`Start-OracleDataCutover.ps1`) stopped `tomcat8` on
> JAVA01, and the appliance's next discovery removed the Tomcat web app from the inventory
> (`tomcatWebApplications` is now empty). Code insights are attached to the **discovered source web app**, so they
> describe the estate *before* migration; after cutover they are frozen. Re-assess the modernized code **before**
> the cutover if you want the "after" numbers in Catalyst, or keep the before/after comparison in the CLI reports
> as above.
>
> ```powershell
> az monitor activity-log list -g <rg> --offset 1h --query "[?contains(resourceId,'codeScanMappings')].properties.statusMessage"
> ```
