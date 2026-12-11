# Deploy the jumpstart

## 1. Prerequisites

- Azure subscription with **Owner** (or Contributor + User Access Administrator) on the subscription.
- Azure CLI 2.60+ (`az bicep install`), PowerShell 7+, Git.
- Quota: 16 vCPU of `standardDSv5Family` (or DDSv5 / DASv5) in at least one candidate region.
- For the guide: **Azure Copilot** enabled in the tenant (needed by the Azure Catalyst agent).

```powershell
az login
az account set --subscription "<your subscription>"
```

## 2. Deploy

```powershell
./scripts/deploy.ps1
```

Useful parameters:

| Parameter | Default | Notes |
|-----------|---------|-------|
| `-Regions` | `swedencentral, francecentral, eastus2, italynorth, polandcentral, japaneast, southeastasia` | First region with SKU availability and quota wins. An existing resource group keeps its region |
| `-VmSizes` | `Standard_D16s_v5, Standard_D16ds_v5, Standard_D16as_v5` | All support nested virtualization |
| `-ResourceGroupName` | `rg-app-catalyst-jumpstart` | |
| `-AdminPassword` / `-LabPassword` | generated | Stored only in Key Vault. `LabPassword`: letters, digits, `_`, 12-30 chars |
| `-UseHybridBenefit` | off | Azure Hybrid Benefit for the Windows host |
| `-AutoShutdownTime` | `1900` (UTC) | Empty string disables auto-shutdown |
| `-SkipBootstrap` | off | Infra only |
| `-SkipInfra` | off | Existing lab: skip Bicep, only re-send host scripts/apps and resume the build |

The script is safe to re-run: Bicep is idempotent and the host build resumes from its last completed step.

## 3. Follow the build (60-90 min)

```powershell
./scripts/Get-LabStatus.ps1 -Watch
```

Typical order: `host-network` -> `media-linux` -> `vm-ORA01` -> `vm-JAVA01` -> `media-windows` -> `base-WS2016`
-> `base-WS2022` -> `vm-SQL01` -> `vm-WEB01` -> `vm-APPL01` -> `vm-APPL02` -> `verify-apps` (waits for Oracle
and the Java app) -> **READY**.

## 4. Connect and verify

1. Portal > `vm-catjs-hvhost` > **Connect** > **Bastion**. User `labadmin`, password:
   `az keyvault secret show --vault-name <kv> -n host-admin-password --query value -o tsv`
2. On the host desktop open `README-Catalyst-Lab.txt`.
3. In Edge on the host:
   - Contoso Rostering: `http://192.168.100.21/` (weekly roster, coverage, staff profile, assign shift)
   - Contoso TimeClock: `http://192.168.100.31:8080/timeclock/`
4. **Hyper-V Manager** shows the six nested VMs (APPL02 is off until the Oracle chapter).
   Use `vmconnect` or RDP (`mstsc /v:192.168.100.21`) for Windows guests, `ssh labadmin@192.168.100.31` for Linux.

Smoke test from the host:

```powershell
Invoke-RestMethod http://192.168.100.31:8080/timeclock/api/health
Invoke-RestMethod "http://192.168.100.31:8080/timeclock/api/compliance?employee=EMP-1019&date=$((Get-Date).AddDays(1).ToString('yyyy-MM-dd'))&shift=M"
(Invoke-WebRequest http://192.168.100.21/Staff.aspx?emp=EMP-1019 -UseBasicParsing).StatusCode
```

Next: [the Azure Catalyst guide](guide/README.md).

## Operate

```powershell
./scripts/Set-LabPower.ps1 -State Stop     # clean nested shutdown + deallocate host
./scripts/Set-LabPower.ps1 -State Start
./scripts/Remove-Lab.ps1                   # delete everything (see cleanup.md)
```
