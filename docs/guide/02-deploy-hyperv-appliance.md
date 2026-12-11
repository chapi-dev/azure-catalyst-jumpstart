# 02 - Deploy the Hyper-V appliance (APPL01)

**Goal:** install the Azure Catalyst appliance on `APPL01`, register it with the project over **private endpoints**
and start continuous discovery of the Contoso General Hospital datacenter: servers, installed software,
SQL Server, web apps and agentless dependencies.

**Time:** 45 minutes (+ discovery runs in the background). **Prerequisite:** [chapter 01](01-create-catalyst-project.md).

---

## Step 1 - Generate the project key

1. Project > **Start discovery** (or **Discover** in the menu).
2. *Are your servers virtualized?* **Yes, with Hyper-V**.
3. *Name your appliance*: `APPL01` > **Generate key**. Do not close the page: it creates the appliance Key Vault,
   storage and the private endpoints in `vnet-catjs` (2-5 minutes).

![Generating the key](../images/02/01-generate-key.png)

4. When *All resources have been created successfully* appears, **copy the project key**.

![Project key](../images/02/02-project-key.png)

> You do **not** need *Download*: the jumpstart already copied the installer to `APPL01:C:\AzureCatalystAppliance`.

Check the private endpoints from your machine:

```powershell
az network private-endpoint list -g rg-app-catalyst-jumpstart --query "[].name" -o table
```

## Step 2 - Open APPL01

From the Hyper-V host (Bastion): **Hyper-V Manager > APPL01 > Connect**, or `mstsc /v:192.168.100.10`
(Remote Desktop shares the clipboard, handy to paste the key). User `Administrator`, the *Windows guests*
password from `./scripts/Get-LabCredential.ps1`.

The desktop shows `README-Catalyst-Appliance.txt` with the credentials map used later.

![APPL01 desktop](../images/02/03-appliance-readme.png)

> Make sure you are **inside APPL01** (`hostname` returns `APPL01`), not on the Hyper-V host.

## Step 3 - Run the installer

PowerShell **as Administrator** on APPL01:

```powershell
cd C:\AzureCatalystAppliance
.\AzureMigrateInstaller.ps1
```

![Run the installer](../images/02/04-run-installer.png)

| Prompt | Answer |
|--------|--------|
| Scenario | **2** - Hyper-V |
| Cloud | **1** - Azure Public |
| Configuration | **2** - project created with **private endpoint** connectivity |
| Confirmations | **Y** |

![Installer scenario](../images/02/05-installer-scenario.png)

It takes 10-15 minutes (IIS, the appliance services and the configuration manager).

📸 `images/02/06-installer-private-endpoint.png` - scenario, cloud and private endpoint selected.

At the end the installer says the configuration manager **does not support Internet Explorer 11** and offers to
remove it. Answer **Y**: it disables the IE feature with DISM and **reboots APPL01 after 60 seconds**. Edge is
already installed, so nothing else is needed.

![Installer done - IE removed, reboot](../images/02/07-installer-done.png)

## Step 4 - Register the appliance

Reconnect to APPL01 after the reboot (1-2 minutes). Open the **Azure Migrate Appliance Configuration Manager**
desktop shortcut, or browse in Edge to `https://APPL01:44368` (self-signed certificate: *Advanced > Continue*).

1. Accept the terms. **Set up prerequisites** runs connectivity, time sync and update checks. With private
   endpoints the connectivity check goes to the `*.privatelink.*` addresses resolved by Azure DNS.
2. Paste the **project key** > **Verify** > *Azure Migrate project key has been verified*. The appliance then runs
   **auto-update** of its services (~5 minutes); **Login** stays disabled until it finishes.

   ![Project key verified, auto-update running](../images/02/08-key-verified.png)

   > **Seen in this lab:** *Failed to update some appliance services*. **View appliance services** showed only
   > **Microsoft Azure Execution Service** at version `0.0`. `C:\ProgramData\Microsoft Azure\Logs\AutoUpdate\AgentUpdater.log`
   > had the MSI signature validated and then **exit code 1618** (*another installation is already in progress*): the
   > updater collided with a parallel MSI install. Not a network issue. Click **Rerun prerequisites**. Discovery and
   > assessment do not depend on that service, so you can also continue and rerun later. *ASR DRA agent* = Stopped
   > is normal until replication. After **Rerun prerequisites** it installed and the status turned green:

   ![Auto-update OK after rerun](../images/02/08b-autoupdate-ok.png)

3. **Login** > *Copy code & Login* > sign in with the device code in the new tab.
4. *Logged in as ...* > *Initiating appliance registration* (up to 10 minutes). With private endpoints the
   registration goes through the `*.privatelink.prod.migration.windowsazure.com` endpoints and the project Key Vault.

   ![Registering the appliance](../images/02/09-registering.png)

5. Wait for *Appliance has been successfully registered*.

📸 `images/02/09b-registered.png`

## Step 5 - Hyper-V host

> Friendly names only accept letters and digits (no `-`).

| Field | Value |
|-------|-------|
| **Step 1 - Add credentials** | Friendly name `hypervhost`, user `labadmin`, the *Hyper-V host* password |
| **Step 2 - Add discovery source** | *Add single item*: `192.168.100.1`, credentials `hypervhost` > **Save** |
| HTTPS slider | Leave **off**: the host only exposes WinRM over HTTP (5985) |

![Hyper-V host credentials](../images/02/10-hyperv-host-credentials.png)

The appliance stores the user as `.\labadmin` (local account):

![Credentials saved](../images/02/11-infra-credentials-saved.png)

Then **Add discovery source**:

![Add discovery source](../images/02/12-add-discovery-source.png)

The host must show **Validation successful** (port `5986/5985`: HTTPS first, HTTP fallback). The jumpstart already
enabled PowerShell remoting and WinRM 5985 on the host; the VMs' disks are local, so CredSSP is not needed.

![Hyper-V host validated](../images/02/13-hyperv-host-validated.png)

## Step 6 - Server credentials (software inventory, dependencies, SQL, web apps)

Keep the slider **on**. The appliance explains three levels; we want **In-depth guest discovery** (elevated accounts:
full dependency data and .NET / Tomcat web apps) and **In-depth database discovery**.

![Guest discovery levels](../images/02/14a-guest-discovery-levels.png)

**Add credentials** (use **Add more** to chain them):

![Credential types](../images/02/14b-credential-types.png)

| Source type | Friendly name | User | Password | Used for |
|-------------|---------------|------|----------|----------|
| **Windows (Non-domain)** | `winguests` | `Administrator` | *Windows guests* | WEB01, SQL01: software inventory, dependencies, IIS web apps |
| **Linux (Non-domain)** | `linuxguests` | `labadmin` | *Linux guests* | JAVA01, ORA01: software inventory, dependencies, Tomcat web apps |
| **SQL Server Authentication** | `sqldiscovery` | `catalyst_discovery` | *Windows guests* | SQL Server instances and databases |

> SQL Server 2016 uses a self-signed certificate. If SQL discovery reports a certificate trust error, use
> **Edit SQL Server connection properties** on the appliance and trust the server certificate.

![Server credentials](../images/02/14-server-credentials.png)

> **Oracle:** the Hyper-V appliance credential list offers Windows, Linux, SQL Server and MySQL credentials (plus
> PostgreSQL / MongoDB per the notes), but **no Oracle credential type**, even though the page mentions Oracle
> scripts. This matches the Oracle discovery documentation: Oracle is discovered with the **Physical** appliance
> (APPL02, chapter 05). The Hyper-V appliance still inventories ORA01 as a server and its installed software.

## Step 7 - Start discovery

**Step 4 - Onboard to Azure Local** stays **off** (only for migrations to Azure Local). Note the *Prepare VMs for
migrating static IPs* section: all lab VMs use static IPs, we come back to it in the migration chapter.

**Start discovery** > *Discovery has been successfully initiated*.

![Discovery started](../images/02/15-discovery-started.png)

Then, in the portal:

| What | When |
|------|------|
| Servers (WEB01, SQL01, JAVA01, ORA01, APPL01, APPL02) | ~15 minutes (in this lab: < 15 minutes) |
| Software inventory, web apps | ~1 hour after server discovery |
| SQL Server instances and databases | within 24 hours |
| Performance data for performance-based assessments | keep the appliance running; more days = better sizing |

Project > **Discover > All inventory**:

![All inventory](../images/02/16-portal-inventory.png)

What the first view already tells us:

- **Operating systems** detected inside the guests (Windows Server 2016/2022, Ubuntu 18.04, Oracle Linux).
- **Security risks** from software inventory and pending updates already appear: **JAVA01 has 16** (Ubuntu 18.04 +
  Java 8 + Tomcat 8), WEB01 and SQL01 one each.
- **Dependencies: View dependencies** - agentless dependency analysis is already active on the validated servers.
- **APPL02: Validation failed** - expected, that VM is powered off until the Oracle chapter.

**Next:** 03 - Inventory, software and dependencies.
