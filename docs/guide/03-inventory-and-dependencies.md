# 03 - Inventory, software and dependencies

**Goal:** read what the appliance found inside the Contoso General Hospital servers, take the discovery
appliances out of scope, enable agentless dependency analysis and let the Catalyst agent summarise the estate.

**Time:** 30 minutes + a few hours for the dependency map to fill. **Prerequisite:** [chapter 02](02-deploy-hyperv-appliance.md).

---

## Step 1 - Action center: coverage and issues

Project > **Action center** shows what blocks or degrades discovery: *Software inventory coverage*,
*Dependency analysis coverage* and the open issues with affected workloads and remediation.

![Action center](../images/03/01-action-center.png)

In this lab the first issues were about **APPL02**, the Oracle appliance VM that was powered off at discovery time
(*Guest OS type is not supported*, *VM is not powered on*). Clicking the affected workload count shows it:

![Affected workload: APPL02](../images/03/02-action-center-appl02.png)

Fix: start APPL02 (Hyper-V Manager > APPL02 > Start). The next discovery cycles pick up its OS. It is needed in
chapter 05 anyway.

## Step 2 - Take the appliances out of scope

APPL01 and APPL02 are **lab infrastructure**, not workloads to migrate (APPL01 even reports 2 "web apps": the
appliance's own IIS). Catalyst has a **reserved tag** for this: `AzM_MigrationIntent` with value `Retain` or
`Retire` excludes a workload from migration-related calculations.

> **Catalyst agent finding (private project):** asked to tag the appliances, the agent answered that the
> project had *no discovered inventory yet*, while **All inventory** listed 6 servers. Either the agent's data
> lags behind discovery or it cannot read inventory while the project's public network access is disabled. It
> did point us to the reserved `AzM_MigrationIntent` tag. Tracked in [Private networking](../private-networking.md).
>
> ![Agent cannot see inventory yet](../images/03/03-agent-no-inventory.png)

Tag them manually: **All inventory** > open **APPL01** > **Tags**:

| Name | Value | Type |
|------|-------|------|
| `AzM_MigrationIntent` | `Retain` | Reserved |
| `Role` | `CatalystAppliance` | Custom |

![Tags on APPL01](../images/03/04-tags-appliance.png)

Repeat for **APPL02**:

![Tags on APPL02](../images/03/05-tags-appl02.png)

## Step 3 - Enable agentless dependency analysis

Agentless dependency analysis is **enabled automatically** on every server whose credentials validated. Check it in
**All inventory > Manage dependencies > Enable dependencies**: WEB01, SQL01, JAVA01 and ORA01 show *View dependencies*
and cannot be selected (already on). APPL02 shows *Validation failed* (out of scope anyway). You only use this page
to enable servers left in *Disabled* or *Not initiated*.

![Dependencies auto-enabled](../images/03/06-enable-dependencies.png)

> The `dependencyMapping` property returned by the `Microsoft.OffAzure` machines API stays `Disabled`: it refers to
> the legacy agent-based mode, not to agentless dependency analysis. Use the portal (or the *Dependency analysis
> coverage* in Action center) to check agentless status.

The appliance then polls TCP connections every few minutes. First connections show in 1-2 hours; give it ~6 hours
for a useful map. The lab traffic generators produce the flows to look for:

| From | To | Port |
|------|----|------|
| WEB01 (Contoso Rostering) | SQL01 | 1433 |
| WEB01 | JAVA01 (Contoso TimeClock) | 8080 |
| JAVA01 | ORA01 | 1521 |

## Step 4 - Check the project properties (private projects)

Project > **Manage > Properties**. In this lab it showed **The linked storage account is unreachable** under
*Artifact store details*:

![Properties - artifact store unreachable](../images/03/07-properties-private.png)

What we did:

1. **Network access > Update > Enabled** (planned anyway for the GitHub Copilot chapters; the appliance keeps using
   the private endpoint):

   ![Network access enabled](../images/03/08-properties-network-enabled.png)

2. Granted the **project managed identity** (*Managed identity ID* on this page) **Storage Blob Data Contributor** on
   the artifact storage account - it had no role:

   ```powershell
   $sid = az storage account show -n <artifact-storage> -g rg-azcatalyst-project --query id -o tsv
   az role assignment create --assignee-object-id <project-managed-identity-id> `
       --assignee-principal-type ServicePrincipal --role "Storage Blob Data Contributor" --scope $sid
   ```

3. The storage account itself stays at `publicNetworkAccess = Disabled` because of the tenant policy, so the warning
   remains. See [Private networking](../private-networking.md#findings-in-this-lab).

## Step 5 - Read the dependency map

**Discover > Dependency analysis** draws the servers and the connections the appliance observed (agentless, from
the guests' network connections). After the first upload with the persistent connections in place, the map shows
the real call chain of the hospital apps:

**WEB01 (Rostering, IIS) -> JAVA01 (TimeClock API, Tomcat :8080) -> ORA01 (Oracle :1521)**

plus a loop on ORA01 (the listener and the database talking locally).

![Dependency map](../images/03/09-dependency-map.png)

> **Timing.** The appliance samples connections every 5 minutes but **uploads dependency data about every 6 hours**,
> and only connections that stay open across samples are kept. In this lab the map was empty for the first day:
> the simulated traffic used millisecond connections. The fix was to add persistent connections (the
> `TerminalSyncDaemon` on JAVA01 and the `Rostering-Notifier` on WEB01, see [architecture](../architecture.md)).
> Expect the first map **6-12 hours after** traffic starts.

> **What the map is used for.** Dependencies feed the **wave plan** (servers that talk to each other go in the
> same wave - its *Risk 01* complained that *dependency analysis data isn't available*) and **automatic application
> discovery** (chapter 04), which groups servers into applications from these connections.

Next: [04 - Applications discovered by AI](04-applications-discovered-by-ai.md) groups these servers into applications.
The security view of the same inventory (end-of-support software, vulnerabilities, missing security software) is
**Decide > Security Insights** - see [chapter 14](14-security.md).
