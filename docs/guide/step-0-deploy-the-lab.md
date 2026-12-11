# Step 0 - Deploy the lab

**Goal:** build the fake "on-premises" datacenter of Contoso General Hospital inside Azure, with one script, and
understand what it creates and why - before Azure Catalyst sees it in chapter 01.

| Who | Where | Time |
|-----|-------|------|
| Whoever runs the lab | Your PC (PowerShell 7 + Azure CLI) | 10 min of work, 60-90 min of waiting |

## The idea

Azure Catalyst needs an estate to discover. Instead of a real datacenter, the jumpstart builds one **inside a single
Azure VM** with nested Hyper-V. For Catalyst it looks like any on-premises Hyper-V host: an appliance discovers the
virtual machines, their software, SQL Server, web apps and the network connections between them.

```
Azure (rg-app-catalyst-jumpstart)
 ├─ Azure Bastion ──────────────► the only way in (no public IP on the host)
 ├─ NAT Gateway ────────────────► outbound internet for the host and the nested VMs
 ├─ Key Vault (private endpoint) ► passwords, read by the host's managed identity
 └─ vm-catjs-hvhost (Windows Server 2022, D16s_v5, Hyper-V)
      └─ "Contoso datacenter" 192.168.100.0/24 (internal switch + NAT)
           WEB01  Windows Server 2016 + IIS + ASP.NET 4.x   Contoso Rostering
           SQL01  Windows Server 2016 + SQL Server 2016     ContosoRoster, ContosoRosterArchive
           JAVA01 Ubuntu 18.04 + Tomcat 8 + Java 8          Contoso TimeClock
           ORA01  Oracle Linux 8 + Oracle Database Free     TIMECLOCK schema (PL/SQL)
           APPL01 Azure Catalyst appliance (Hyper-V discovery)      - registered in chapter 02
           APPL02 Azure Catalyst Collector (Oracle discovery)       - used in chapter 05
```

The two applications are **real and connected**: Rostering calls TimeClock's REST API before assigning a shift,
simulated badge terminals clock staff in and out every few minutes, and both databases share the same 120
employees. That traffic is what Catalyst's dependency analysis maps later. Details and the deliberate technical
debt: [architecture.md](../architecture.md).

> **Why nested Hyper-V?** It gives you a repeatable "on-premises" source with old operating systems and databases
> in any subscription, and it can be deleted in one step. It is a lab topology: discovery and assessment behave as
> on-premises; replication of nested VMs is best effort.

## The template: `infra/`

| File | Scope | What it creates |
|------|-------|-----------------|
| [infra/main.bicep](../../infra/main.bicep) | Subscription | The resource group and the `lab` module |
| [infra/modules/lab.bicep](../../infra/modules/lab.bicep) | Resource group | VNet + NSG, NAT Gateway, Bastion, Key Vault with private endpoint and DNS zone, three secrets, the Hyper-V host VM (512 GB data disk for the nested VMs), daily auto-shutdown, Key Vault role assignments for the host and for you |
| [infra/watchdog.bicep](../../infra/watchdog.bicep) | Resource group (optional) | Logic App that starts the host every few minutes - for tenants whose automation deallocates VMs at night (`Keep-LabRunning.ps1 -Cloud`) |

Main parameters (`deploy.ps1` fills them):

| Parameter | Default | Meaning |
|-----------|---------|---------|
| `location` | first region with capacity | Region of the whole lab |
| `vmSize` | `Standard_D16s_v5` | Host size - 16 vCPU / 64 GB is enough for six nested VMs; must support nested virtualization |
| `adminPassword` / `labPassword` | generated | Host admin and nested-VM passwords, stored only in Key Vault (and in a local copy, see below) |
| `deployerObjectId` | you | Gets *Key Vault Secrets User* |
| `autoShutdownTime` | `1900` UTC | Daily shutdown to save money; empty string disables it |
| `useHybridBenefit` | `false` | Windows licence you already own |

You can deploy the template alone (infrastructure only, no nested datacenter):

```powershell
az deployment sub create -n catjs -l swedencentral -f infra/main.bicep `
  -p location=swedencentral adminPassword='<pwd>' labPassword='<pwd>' deployerObjectId=$(az ad signed-in-user show --query id -o tsv)
```

## The script: `scripts/deploy.ps1`

```powershell
git clone https://github.com/chapi-dev/azure-catalyst-jumpstart.git
cd azure-catalyst-jumpstart
az login
az account set --subscription "<subscription>"
./scripts/deploy.ps1
```

What it does, in order:

1. **Finds capacity.** Walks the region list (`swedencentral, francecentral, eastus2, italynorth, polandcentral,
   japaneast, southeastasia`) and the size list (`D16s_v5 -> D16ds_v5 -> D16as_v5`) and takes the first pair where
   the SKU is not restricted **and** your vCPU quota is enough. Change the order with `-Regions` / `-VmSizes`.
2. **Deploys the Bicep template** with generated passwords (or yours).
3. **Sends the lab artifacts to the host** - host scripts, guest templates and the legacy application code -
   through `az vm run-command`. No storage account or public endpoint is needed, which matters in tenants whose
   policy disables public network access.
4. **Starts the bootstrap.** The host installs Hyper-V, reboots and builds the datacenter by itself.

It is safe to re-run: Bicep is idempotent and the host build resumes from its last completed step
(`-SkipInfra` only re-sends the artifacts and resumes).

**Prerequisites:** Owner on the subscription (the template creates role assignments), Azure CLI 2.60+ with Bicep,
PowerShell 7+, ~16 vCPU of Dv5 quota in one candidate region. For the guide you also need Azure Copilot enabled in
the tenant (the Catalyst agent) and a GitHub Copilot licence (chapters 07, 11, 12).

## What happens on the host (60-90 minutes)

```powershell
./scripts/Get-LabStatus.ps1 -Watch
```

| Phase | What |
|-------|------|
| `host-network` | Hyper-V, internal switch, NAT 192.168.100.0/24 |
| `media-linux` | Ubuntu 18.04 cloud image and Oracle Linux 8 ISO |
| `vm-ORA01`, `vm-JAVA01` | Unattended Linux installs (kickstart / cloud-init), Oracle Database Free with the TIMECLOCK schema, Tomcat + TimeClock |
| `media-windows`, `base-WS2016`, `base-WS2022` | Evaluation media, sysprepped base disks |
| `vm-SQL01`, `vm-WEB01` | SQL Server 2016 Express with both databases and seed data; IIS + Rostering |
| `vm-APPL01`, `vm-APPL02` | Empty Windows Server 2022 VMs for the Catalyst appliance and Collector |
| `verify-apps` | Waits until Oracle answers and both applications return data |
| **READY** | Done |

## Connect and check

```powershell
./scripts/Get-LabCredential.ps1        # host admin + lab passwords (local copy written by deploy.ps1)
```

Portal > `vm-catjs-hvhost` > **Connect** > **Bastion**, user `labadmin`. On the host, open Edge:

- Rostering: `http://192.168.100.21/` - weekly roster, coverage, staff profile, assign shift
- TimeClock: `http://192.168.100.31:8080/timeclock/`

**Hyper-V Manager** shows the nested VMs. Chapter 00 tours them.

## Day to day

| Need | Command |
|------|---------|
| Stop / start the whole lab (clean nested shutdown, then deallocate) | `./scripts/Set-LabPower.ps1 -State Stop` / `Start` |
| Keep it running overnight (discovery, 24 h Oracle collection) | `./scripts/Keep-LabRunning.ps1 -WatchUntil (Get-Date).AddHours(12)` |
| Status of the host and the nested VMs | `./scripts/Get-LabStatus.ps1` |
| Start of each session in managed tenants (policy closes storage, PostgreSQL stops) | `./scripts/Repair-LabStorageAccess.ps1` |
| Delete everything | [Chapter 16](16-cleanup-and-costs.md) |

## Cost of this step

| Item | Running | Stopped |
|------|---------|---------|
| Host `D16s_v5` Windows (Linux rate with `-UseHybridBenefit`) | ~1.5 USD/h (~0.8) | 0 |
| Azure Bastion Basic | ~0.19 USD/h | ~0.19 USD/h |
| NAT Gateway + public IPs | ~0.06 USD/h | ~0.06 USD/h |
| Premium SSD 128 + 512 GB | ~3 USD/day | ~3 USD/day |

Indicative pay-as-you-go prices; check the [pricing calculator](https://azure.microsoft.com/pricing/calculator/).
The target resources created during the guide are listed in [chapter 16](16-cleanup-and-costs.md).

Next: [00 - Tour the legacy estate](00-tour-the-legacy-estate.md).
