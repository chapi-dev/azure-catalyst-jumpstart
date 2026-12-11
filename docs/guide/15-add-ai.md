# 15 - Add AI: a staffing assistant on the modernized data

> **Status: design - not yet run in the lab.** This chapter explains how it would be built, with the concepts and
> the pieces already in place. No screenshots yet.

**Goal:** show *why* the migration was worth it. On-premises, the roster lived in SQL Server 2016 behind a Web Forms
app and the working-time rules were buried in Oracle PL/SQL. After the migration they are **managed Azure services
with APIs and Entra ID identities** - so an AI agent can use them safely.

| Who | Where | What |
|-----|-------|------|
| Developer / architect | Microsoft Foundry (`aif-catjs-...`, created in chapter 13), Container Apps | Agent, tools, evaluation |
| Ward manager (user) | Rostering app or Microsoft Teams | Asks questions in natural language |

## The scenario

A ward manager needs cover for tonight's ICU night shift. Today she opens the roster, looks for free staff, and
checks one by one in TimeClock whether they can work without breaking the **11-hour rest** or **48-hour week**
rules. The assistant does it for her:

> *"Who can cover the ICU night shift tomorrow without breaking the working-time rules?"*

The agent answers with the 2-3 best candidates, their hours this week, and why the others are excluded - and, in a
second phase, offers to **assign the shift after she confirms**.

Other questions it should handle:

| Question | Data it needs |
|----------|---------------|
| "Which units are below minimum staffing on Friday?" | Roster coverage (SQL MI, `usp_GetCoverage`) |
| "How many hours has Ana Patel worked this week? Any overtime?" | TimeClock `/api/attendance` |
| "Show the working-time alerts of the last 7 days for Pediatrics" | TimeClock `/api/alerts` |
| "Can EMP-1019 do the night shift on the 12th?" | TimeClock `/api/compliance` |
| "Who in Maternity has the fewest hours this month?" | Roster + attendance |

## Concepts

| Concept | What it means here |
|---------|--------------------|
| **Microsoft Foundry Agent Service** | Hosts the agent: instructions + a model + tools. Foundry runs the loop (the model decides which tool to call, Foundry calls it, the model reads the result and answers). |
| **Model** | `gpt-5.2`, already deployed in chapter 13 for the schema conversion - the same resource can serve the agent. |
| **Tool** | Something the agent can call. Here: an **OpenAPI tool** for TimeClock and an **MCP tool** for the roster database. |
| **OpenAPI tool** | You give Foundry an OpenAPI spec; each operation becomes a function the model can call. Only expose what the agent needs (read-only first). |
| **MCP (Model Context Protocol)** | Standard way to expose tools and data to agents. **Data API builder** can publish SQL tables, views and stored procedures as an MCP server (*SQL MCP Server*) - no custom code. |
| **Grounding** | The agent answers from tool results, not from what the model "remembers". The instructions require it to cite the data it used. |
| **Managed identity** | Every hop authenticates with Entra ID - agent -> tools, Data API builder -> SQL MI - same passwordless model as chapters 11 and 13. |
| **Human in the loop** | Reading is automatic; **writing** (assign a shift) requires the user's explicit confirmation. |
| **Evaluation and tracing** | Foundry evaluations run a set of test questions and score groundedness and task success; traces go to Application Insights. |

## Architecture

```
 Ward manager ─► Rostering (App Service) "Ask the assistant" panel ─► Foundry Agent Service
                 or Microsoft Teams                                    │  model: gpt-5.2
                                                                       │  instructions: staffing rules, cite data, never invent
                                                                       │
                     ┌──────────── OpenAPI tool (read-only) ──────────┼──────────── MCP tool ───────────────┐
                     ▼                                                                                        ▼
       TimeClock API (Container Apps)                                       Data API builder - SQL MCP Server (Container Apps)
       /api/compliance /api/attendance                                      views + procs: vw_RosterDetail, usp_GetCoverage,
       /api/alerts /api/units                                               usp_GetWeeklyRoster, usp_GetStaffProfile, usp_SearchStaff
                     │ managed identity                                                    │ managed identity, read-only role
                     ▼                                                                     ▼
       Azure Database for PostgreSQL (chapter 13)                           Azure SQL Managed Instance (chapter 10)
```

The legacy apps could not do this: TimeClock's rules were callable only from inside the datacenter, the roster had
no API at all, and every connection used a password in a config file.

## How it would be built

### 1. Read-only access to the data

- SQL MI: a database role `ai_reader` with `SELECT` on `dbo.vw_RosterDetail` and `EXECUTE` on the read procedures
  only (not `usp_AssignShift`, not `usp_ArchiveOldRoster`). The Data API builder's managed identity gets a login and
  that role - same pattern as `Deploy-Rostering.ps1`.
- TimeClock: the agent uses only the **GET** operations. The spec in
  [docs/samples/ai/timeclock-openapi.json](../samples/ai/timeclock-openapi.json) leaves out `POST /api/clock` and
  `/api/simulate` on purpose.

### 2. The roster as an MCP server

Run **Data API builder** as a container in the existing Container Apps environment, configured with the views and
procedures above and MCP enabled. Its connection string uses `Authentication=Active Directory Managed Identity`, so
there is no password. The MCP endpoint is internal to the environment or protected with Entra ID.

### 3. Protect the TimeClock API

Chapter 14 left TimeClock public without authentication. Before an agent calls it: turn on Container Apps
authentication (Entra ID) or put it behind API Management, and let the Foundry project's identity call it.

### 4. Create the agent in Foundry

In the Foundry project: **Agents** > **New agent**, model `gpt-5.2`, add the OpenAPI tool (paste the spec, auth:
managed identity) and the MCP tool (the Data API builder endpoint). Instructions, for example:

```text
You are the staffing assistant of Contoso General Hospital.
- Answer only from tool results. If the data is not available, say so.
- Before proposing anyone for a shift, call checkCompliance for that employee, date and shift.
- Shifts: M 07-15, E 15-23, N 23-07. Rules: 11 h rest between shifts, max 48 h per week.
- Show employee number, name, unit, hours this week and the compliance result.
- Never assign or change a shift yourself. If the user wants to assign, summarize the change and ask them to confirm.
- Do not reveal data of units the user did not ask about.
```

Test it in the **playground** with the questions of the scenario table.

### 5. Evaluate before anyone uses it

Write 20-30 test questions with the expected facts (from the lab data - 120 employees, 6 units, the alerts of the
last week). Run a Foundry **evaluation** for groundedness, relevance and tool-call accuracy; turn on **tracing** to
Application Insights to see every tool call. Add **content safety** filters (default on the deployment).

### 6. Put it where people work

- **In Rostering**: a Razor page "Ask the assistant" that calls the agent with the Azure AI Projects SDK, using the
  web app's managed identity (it already has one). Cloud-agent task, like chapter 11's UI refresh.
- **In Teams / Microsoft 365 Copilot**: publish the agent from Foundry.

### 7. Phase 2 - let it act, with a human in the loop

Add one write tool: `usp_AssignShift` through Data API builder (or a TimeClock-checked API). The agent proposes, the
user confirms in the UI, the app performs the call with the **user's** identity, and the audit (chapter 14) records
it.

## Security and cost

| Topic | Approach |
|-------|----------|
| Least privilege | Read-only role for the agent's data access; write only in phase 2, with confirmation |
| Identity | Managed identities end to end; no keys in the agent configuration |
| Network | Data API builder and TimeClock internal to the Container Apps environment or behind Entra ID auth |
| Personal data | Staff names and hours are personal data: limit columns in the views, log prompts and answers with care, keep data in the EU region |
| Cost | Pay per token on the existing `gpt-5.2` deployment; a question with 2-3 tool calls is a few thousand tokens. Data API builder runs on Container Apps consumption (scales to zero) |

## Why this closes the story

Catalyst's assessments chose **Modernize (AI ready)** as the migration preference (chapters 06-07). This is what
"AI ready" means in practice: the data is in managed services, exposed through APIs, protected with Entra ID, and
an agent can be added in days without touching the legacy code again.
