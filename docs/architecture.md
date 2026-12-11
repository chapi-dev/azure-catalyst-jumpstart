# Architecture

## Azure layer (`rg-app-catalyst-jumpstart`)

| Resource | Name | Purpose |
|----------|------|---------|
| Virtual network | `vnet-catjs` 10.10.0.0/16 | `snet-hyperv-host` 10.10.1.0/24, `snet-private-endpoints` 10.10.2.0/24, `AzureBastionSubnet` 10.10.254.0/26 |
| NAT Gateway | `ng-catjs` | Outbound internet for the host and, through Hyper-V NAT, every nested VM (no default outbound access) |
| NSG | `nsg-catjs-hvhost` | Only Bastion may reach the host (RDP/SSH); internet inbound denied |
| Azure Bastion (Basic) | `bas-catjs` | The only way in. No public IP on the host |
| Hyper-V host | `vm-catjs-hvhost` (`HVHOST01`) | Windows Server 2022 Datacenter Azure Edition, D16s_v5, Standard security (nested virtualization is documented as unsupported with Trusted Launch), 512 GB Premium data disk `V:` for nested VMs |
| Key Vault | `kv-catjs-<suffix>` | `host-admin-username`, `host-admin-password`, `lab-guest-password` (RBAC; the host reads them with its managed identity) |
| Storage account | `stcatjs<suffix>` | Private `artifacts` container: bootstrap script + zipped `host/` and `apps/`. Shared-key access disabled; RBAC only |
| DevTest schedule | `shutdown-computevm-vm-catjs-hvhost` | Daily auto-shutdown |

## Build pipeline

```
scripts/deploy.ps1
  ├─ region/SKU/quota selection
  ├─ az deployment sub create  (infra/main.bicep)
  ├─ upload Bootstrap-Host.ps1 + catalyst-lab-artifacts.zip   (RBAC, managed identity)
  └─ Custom Script Extension ─► host/Bootstrap-Host.ps1   (phase 1)
                                  ├─ data disk V:, Hyper-V role, host tweaks
                                  ├─ registers startup task "CatalystLab-Build"
                                  └─ reboot
                                host/Build-Lab.ps1         (phase 2, idempotent steps)
                                  ├─ internal switch "CatalystLab" + NAT 192.168.100.0/24
                                  ├─ ORA01: OL8 boot ISO + kickstart from an OEMDRV disk
                                  │         first boot installs Oracle Free + TIMECLOCK schema
                                  ├─ JAVA01: Ubuntu 18.04 cloud image + cloud-init (CIDATA disk)
                                  │         builds the WAR with Maven, deploys to Tomcat 8
                                  ├─ WS2016 / WS2022 VHDX built from evaluation ISOs (DISM)
                                  ├─ SQL01: SQL Server 2016 SP3 + ContosoRoster databases
                                  ├─ WEB01: IIS + Contoso Rostering + traffic generator
                                  ├─ APPL01/APPL02: ready for the Catalyst appliance installer
                                  └─ end-to-end HTTP checks of both apps -> status.json "ready"
```

Progress is written to `C:\CatalystLab\status.json` (read remotely by `scripts/Get-LabStatus.ps1`) and logs to
`C:\CatalystLab\logs`. Every step leaves a marker in `C:\CatalystLab\state`; rebooting the host or running
`Start-ScheduledTask CatalystLab-Build` resumes from the first unfinished step.

## Nested "Contoso datacenter"

| VM | IP | OS | Role | vCPU / RAM |
|----|----|----|------|-----------|
| HVHOST01 | 192.168.100.1 | Windows Server 2022 | Hyper-V host, NAT gateway | - |
| APPL01 | 192.168.100.10 | Windows Server 2022 (eval) | Catalyst appliance - Hyper-V scenario | 8 / 16 GB |
| APPL02 | 192.168.100.11 | Windows Server 2022 (eval) | **Azure Catalyst Collector** for Oracle discovery (chapter 05). Off by default after the build | 8 / 16 GB |
| WEB01 | 192.168.100.21 | Windows Server 2016 (eval) | IIS 10, ASP.NET 4.x, Contoso Rostering | 2 / 4 GB |
| SQL01 | 192.168.100.22 | Windows Server 2016 (eval) | SQL Server 2016 SP3 Express (default instance, port 1433) | 2 / 6 GB |
| JAVA01 | 192.168.100.31 | Ubuntu 18.04 LTS (EOL) | Tomcat 8.5, OpenJDK 8, Contoso TimeClock | 2 / 3 GB |
| ORA01 | 192.168.100.32 | Oracle Linux 8.10 | Oracle AI Database 26ai Free, PDB `FREEPDB1` | 4 / 8 GB |

Name resolution uses hosts files (`*.contoso.local`). Guests use public DNS through the host NAT.

## Azure Catalyst projects (created in the guide)

| Project | Connectivity | Discovery | Contents |
|---------|--------------|-----------|----------|
| `azure-catalyst-jumpstart-project` | Private endpoint (`vnet-catjs`) | Hyper-V appliance **APPL01** (continuous) | All servers, software, SQL Server, web apps, dependencies, assessments, business case, migration |
| `azure-catalyst-jumpstart-oracle` | Public endpoint | **Azure Catalyst Collector** on APPL02 (offline ZIP) | Oracle `TIMECLOCK` database (preview) - the Collector cannot be used on a project that already has an appliance |

## Application flows (what dependency analysis should find)

| From | To | Port | Why |
|------|----|------|-----|
| Users / WEB01 traffic task | WEB01 | 80 | Ward managers browsing the roster (every 5 min) |
| WEB01 (IIS app + **Rostering notifier**) | SQL01 | 1433 | Rostering data (`ContosoRoster`, `ContosoRosterArchive`). The notifier keeps a **persistent** session |
| WEB01 (IIS app + **Rostering notifier**) | JAVA01 | 8080 | `/timeclock/api/attendance`, `/api/compliance`; the notifier keeps an HTTP keep-alive session |
| JAVA01 (Tomcat + **terminal sync daemon**) | ORA01 | 1521 | TIMECLOCK schema (JDBC thin, PL/SQL). The daemon (`contoso-terminal-sync` systemd service) keeps a **persistent** session and runs the badge terminal simulator every 5 min |
| ORA01 | ORA01 | - | `JOB_HOURLY_COMPLIANCE` Scheduler job |

> **Why persistent connections:** agentless dependency analysis samples the established TCP connections every few
> minutes. Request-scoped connections that open and close in milliseconds are rarely caught, so the lab runs two
> long-lived legacy services (`Rostering-Notifier.ps1` on WEB01, `TerminalSyncDaemon` on JAVA01).

## Data model

**SQL Server `ContosoRoster`**: `Departments`, `ShiftTypes` (M 07-15, E 15-23, N 23-07), `Staff`,
`ShiftAssignments`, `LeaveRequests`, `ShiftSwapRequests`, `AuditLog` (trigger), plus
`ContosoRosterArchive.dbo.ArchivedAssignments`. Procedures: `usp_GetWeeklyRoster` (PIVOT), `usp_GetCoverage`,
`usp_GetStaffProfile`, `usp_AssignShift`, `usp_ArchiveOldRoster` (cross-database dynamic SQL), `usp_SearchStaff`.

**Oracle `TIMECLOCK`**: `ORG_UNITS` (hierarchy), `EMPLOYEES`, `BADGE_TERMINALS`, `CLOCK_EVENTS`, `WORKED_DAYS`,
`COMPLIANCE_ALERTS`, `APP_LOG`; package `PKG_TIMECLOCK` (`clock`, `calc_worked_day`, `recalc_range`,
`check_compliance`, `can_work_shift`, `simulate_terminals`); views `V_ORG_TREE`, `V_EMPLOYEE_WEEK`;
materialized view `MV_HOURS_BY_UNIT`; synonym `CE`; Scheduler job `JOB_HOURLY_COMPLIANCE`.

Seed: 120 employees, 8 weeks of history and 4 weeks of planned roster; ~10,000 clock events; ~100 compliance
alerts (rest < 11h after urgent cover shifts, > 48h weeks, missing clock-outs). `EMP-1019` is a good demo
employee (repeated rest violations).

## Intentional legacy debt

| Area | Debt | Expected finding / modernization |
|------|------|-----------------------------------|
| OS | Windows Server 2016, Ubuntu 18.04 (EOL) | End-of-support flags, rehost vs. replatform |
| Database | SQL Server 2016 (end of support July 2026) | SQL MI vs. SQL DB readiness; cross-DB query blocks SQL DB |
| Database | `TEXT`/`NTEXT`/`IMAGE`, scalar UDF in queries, PIVOT, triggers | Assessment warnings, schema modernization |
| Database | Oracle PL/SQL packages, `CONNECT BY`, `DECODE`, `MERGE`, autonomous transactions, Scheduler, MV | Oracle -> PostgreSQL / HorizonDB conversion effort |
| Security | Concatenated dynamic SQL (`usp_SearchStaff`) | SQL injection finding |
| Security | Plaintext credentials in `Web.config` and `/etc/contoso/timeclock.properties` | Key Vault + managed identity |
| Security | Newtonsoft.Json 9.0.1 `TypeNameHandling.All`; jackson-databind 2.9.8; log4j 1.2.17; commons-collections 3.2.1 | CVE flags, dependency upgrade with Copilot |
| App | .NET Framework Web Forms, `debug=true`, `customErrors Off`, InProc session, logs to `C:\ContosoLogs` | .NET modernization -> container-friendly config, App Insights |
| App | Java 8, javax.servlet, JSP scriptlets with SQL, connection per request, file logs | Java upgrade (17/21), Jakarta, pooling, Container Apps |
| Integration | Synchronous chatty HTTP calls between apps | Resilience patterns after migration |
