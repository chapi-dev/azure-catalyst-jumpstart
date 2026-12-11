# 01 - Create the Azure Catalyst project

**Goal:** create the Azure Catalyst project that will hold everything we discover, assess and migrate from the
Contoso General Hospital datacenter, using **private endpoint connectivity**.

**Time:** 10 minutes. **Read first:** [Private networking](../private-networking.md) (what changes with private endpoints).

---

## Step 1 - Create the project

1. Azure portal > search **Azure Catalyst** > **All projects** > **Create project**.
2. Fill in:

| Field | Value |
|-------|-------|
| Subscription | your lab subscription |
| Resource group | **Create new** > `rg-azcatalyst-project` (keep it separate from the lab resource group) |
| Project | `azure-catalyst-jumpstart-project` |
| Geography | **Europe** (or the geography of your lab region) |
| Artifact store | *Use same subscription and resource group as project*, storage account name of your choice (globally unique) |

![Create project](../images/01/01-create-project.png)

3. Expand **Advanced**:

| Field | Value |
|-------|-------|
| Connectivity method | **Private endpoint** (cannot be changed later) |
| Disable public network access | **Yes** - we re-enable it in the GitHub Copilot chapters, see [Private networking](../private-networking.md) |
| Virtual network subscription | your lab subscription |
| Virtual network | `vnet-catjs` |
| Subnet | `snet-private-endpoints` |

![Private endpoint settings](../images/01/02-create-project-private-endpoint.png)

4. **Create**. It takes a few minutes.

## Step 2 - The project

When it finishes, open the project. The menu follows the modernization journey: **Discover**, **Decide**, **Plan**,
**Execute**, **Manage**. The *Catalyst agent* cards (AI Assisted Modernization) are the entry points to the agent.

![Project overview](../images/01/03-project-overview.png)

Check what was created so far:

```powershell
az resource list -g rg-azcatalyst-project --query "[].{type:type,name:name}" -o table
```

Only the project and its artifact storage account exist yet. The Key Vault and the private endpoints used by
the appliance are created in the next chapter, when the appliance key is generated.

## Step 3 - Ask the Catalyst agent where to start

On the project overview, the **AI Assisted Modernization** card > **Accelerate modernization** opens the
**Catalyst Agent** pane, already scoped to the project (selector at the bottom of the chat).

Ask:

```text
Our on-premises environment is Hyper-V (Windows Server 2016 + SQL Server 2016, Ubuntu 18.04 + Tomcat,
Oracle Linux + Oracle Database). How should I start discovery?
```

![Catalyst agent](../images/01/04-catalyst-agent.png)

> **Tip:** with an empty project the agent assumes a **VMware** estate and offers collector, RVTools or appliance
> discovery. Collector and RVTools are VMware-only paths. Tell it explicitly that you run **Hyper-V** (and which
> workloads) so it recommends the **Hyper-V appliance**, which is also the only option that discovers guest
> software, SQL Server, web apps and dependencies.

**Next:** [02 - Deploy the Hyper-V appliance (APPL01)](02-deploy-hyperv-appliance.md).
