# 00 - Tour the legacy estate

**Goal:** see Contoso General Hospital's "on-premises" datacenter and its two internal apps running before we
touch anything. These are the "before" pictures of the migration.

**Time:** 15 minutes. **Prerequisite:** the lab is `READY` (`./scripts/Get-LabStatus.ps1`).

---

## Step 1 - Get the credentials

From your machine, in the repo folder:

```powershell
./scripts/Get-LabCredential.ps1
```

Use the **Hyper-V host (Bastion)** line: user `labadmin` plus its password.

## Step 2 - Connect to the Hyper-V host with Azure Bastion

1. Azure portal > resource group `rg-app-catalyst-jumpstart` > virtual machine **`vm-catjs-hvhost`**.
2. **Connect** > **Connect via Bastion**.
3. Authentication type **VM Password**, user `labadmin`, the password from step 1 > **Connect**.
4. A new browser tab opens with the host desktop. It shows `README-Catalyst-Lab.txt` with the inventory.

> If the VM is stopped (it auto-shuts down daily), start it first: `./scripts/Set-LabPower.ps1 -State Start`
> and wait ~5 minutes for the nested VMs.

![Connect via Bastion](../images/00/01-bastion-connect.png)
![Host desktop with the lab inventory](../images/00/02-host-desktop.png)

## Step 3 - The datacenter: Hyper-V Manager

1. Start menu > **Hyper-V Manager** > `HVHOST01`.
2. You see the six "on-premises" servers:

| VM | OS | Role |
|----|----|------|
| WEB01 | Windows Server 2016 | IIS + Contoso Rostering (ASP.NET 4.x) |
| SQL01 | Windows Server 2016 | SQL Server 2016 SP3 |
| JAVA01 | Ubuntu 18.04 | Tomcat 8 + Contoso TimeClock (Java 8) |
| ORA01 | Oracle Linux 8 | Oracle Database (TIMECLOCK schema) |
| APPL01 | Windows Server 2022 | Azure Catalyst appliance (used in chapter 02) |
| APPL02 | Windows Server 2022 | Azure Catalyst appliance for Oracle (off until chapter 05) |

The same view from PowerShell on the host:

```powershell
Get-VM | Format-Table Name, State, CPUUsage, @{n='MemoryGB';e={$_.MemoryAssigned/1GB}}, Uptime
```

![Hyper-V Manager with the six on-premises VMs](../images/00/03-hyperv-manager.png)

## Step 4 - Contoso Rostering (staff shifts)

On the host, open **Microsoft Edge** and go to **`http://192.168.100.21/`**.

1. **Weekly roster**: pick *Intensive Care Unit*, move between weeks. M = Morning 07-15, E = Evening 15-23,
   N = Night 23-07. The footer shows `Microsoft SQL Server 2016 (SP3)`.

   ![Contoso Rostering - weekly roster](../images/00/04-roster.png)

2. **Coverage**: click *next day* until next week. Red rows are understaffed shifts (approved leave).

   ![Staffing coverage with understaffed shifts](../images/00/05-coverage.png)

3. **Staff profile** `EMP-1019`: rota from SQL Server (left) next to hours worked and working-time alerts that come
   live from the TimeClock app and its Oracle database (right). **This is the dependency between the two apps.**

   ![Staff profile: SQL Server rota next to TimeClock/Oracle data](../images/00/06-staff-profile.png)

4. **Assign shift**: employee `EMP-1019`, department *Emergency Department*, tomorrow's date, *Morning* >
   **Assign shift**. TimeClock blocks it: `REST_11H: only 0h rest since previous shift...` (11h rest rule).

   ![Extra shift blocked by the TimeClock 11h rest rule](../images/00/07-assign-blocked.png)


## Step 5 - Contoso TimeClock (time & attendance)

Go to **`http://192.168.100.31:8080/timeclock/`**.

- Staff clocked in right now per department (badge terminals are simulated every 5 minutes).
- Hours, overtime and night hours per department.
- Latest working-time alerts (`REST_11H`, `MAX_48H`, `MISSING_OUT`).

![Contoso TimeClock](../images/00/08-timeclock.png)

The REST API the Rostering app calls:

```powershell
Invoke-RestMethod http://192.168.100.31:8080/timeclock/api/health
Invoke-RestMethod "http://192.168.100.31:8080/timeclock/api/attendance?employee=EMP-1019"
```

## Step 6 - The technical debt (optional)

Open a session on WEB01: **Hyper-V Manager > WEB01 > Connect**, user `Administrator`, the *Windows guests* password.

```powershell
notepad C:\inetpub\ContosoRostering\Web.config     # plaintext SQL password, debug="true"
Get-ChildItem C:\ContosoLogs                        # logs written to a local folder
```

---

## What we just saw

- **Two teams, two stacks, two databases, one business process**: staff scheduling and labour-law compliance.
- Everything is end-of-support or close to it: Windows Server 2016, SQL Server 2016, Ubuntu 18.04, Java 8.
- The apps depend on each other at runtime. Nobody has documented it. Discovering this is the first job for
  Azure Catalyst.

**Next:** 01 - Create the Azure Catalyst project.
