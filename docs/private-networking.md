# Private networking

This jumpstart runs the Azure Catalyst project with **private endpoint connectivity**, the way a regulated
organisation such as a hospital would. This page explains what that means for the lab and what to watch for.

## Why private

- The jumpstart itself already works in tenants where Azure Policy forces `publicNetworkAccess = Disabled` on
  Storage and Key Vault: its Key Vault only has a private endpoint and bootstrap artifacts travel through
  `az vm run-command`.
- The Azure Catalyst project is created with **Connectivity method = Private endpoint** in `vnet-catjs` /
  `snet-private-endpoints`, so the appliance talks to Azure Catalyst over Private Link.
- Every nested "on-prem" VM uses **Azure DNS (`168.63.129.16`)** through the host NAT. That resolves the
  `privatelink.*` zones linked to `vnet-catjs`, which is what an on-premises DNS forwarder does in a real
  ExpressRoute / VPN deployment.

## Project settings used in the guide

| Setting | Value | Why |
|---------|-------|-----|
| Resource group | `rg-azcatalyst-project` | Separate from the lab, survives `Remove-Lab.ps1` |
| Geography | Europe | The lab runs in an EU region |
| Connectivity method | Private endpoint | Enterprise scenario; cannot be changed after creation |
| Virtual network / subnet | `vnet-catjs` / `snet-private-endpoints` | Up to 15 IPs needed; the subnet is a /24 |
| Disable public network access | **Yes** (until the modernization chapters) | Appliance traffic is private only |

## Disclaimer - what changes with private endpoints

> **Read this before you start.** Microsoft documents private endpoint support for discovery, assessment,
> agentless dependency analysis and migration (VMware, Hyper-V, physical). Some capabilities behave
> differently. Source: [Support requirements and considerations for private endpoint connectivity](https://learn.microsoft.com/azure/migrate/how-to-use-azure-migrate-with-private-endpoints).

| Capability | Impact | What we do in this lab |
|------------|--------|------------------------|
| **Integrated tools (GitHub Copilot modernization, partner tools)** | May not be able to upload data to the project while **public network access is disabled** | Before the GitHub Copilot chapters: project > **Manage > Properties > Disable public network access = No > Save**. The appliance keeps using the private endpoint |
| **Export to CSV** in the portal | May fail from a machine outside the virtual network | Export from the Hyper-V host (Bastion), which is inside `vnet-catjs` |
| **Agent-based dependency analysis** | Needs internet or Azure Monitor Private Link Scope | We use **agentless** dependency analysis (natively supported over Private Link) |
| **New preview features** (Catalyst agent, AI application discovery, business case + Value Uplift, Oracle / MongoDB / file share discovery) | Not listed in the private endpoint support table - not documented either way | Validated chapter by chapter. Findings are recorded in the guide and in the table below |
| **PowerShell** | Not supported for Private Link projects | Portal and REST only |
| **Tenant policy** | Storage accounts and Key Vaults that Catalyst creates stay private even if you re-enable public access on the project. The **artifact store** then shows *unreachable* | Grant the project managed identity **Storage Blob Data Contributor** on the artifact storage account. If your tenant forces `publicNetworkAccess = Disabled` on storage, ask for a policy exemption for the artifact storage account, or create the project with **public endpoint** |

### Findings in this lab

| Capability | Works with private endpoint? | Notes |
|------------|------------------------------|-------|
| Project creation (private endpoint, public access disabled) | Yes | Chapter 01 |
| Catalyst agent (Azure Copilot) on the project | Yes | Chapter 01 - works from the portal with public access disabled |
| Appliance key generation (Hyper-V) | Yes | Chapter 02 - creates 5 private endpoints in `vnet-catjs` (project, discovery, assessment, Key Vault, storage) and the `privatelink.prod.migration.windowsazure.com` / `privatelink.blob.core.windows.net` zones; reuses the existing `privatelink.vaultcore.azure.net` zone. APPL01 resolves all of them through Azure DNS |
| Appliance install, auto-update, registration (Hyper-V, private endpoint) | Yes | Chapter 02 - one transient auto-update failure (MSI exit 1618), fixed with *Rerun prerequisites* |
| Hyper-V server discovery | Yes | Chapter 02 - the 6 VMs appear minutes after *Start discovery* |
| Catalyst agent reading discovered inventory | **Under investigation** | Chapter 03 - ~9 h after discovery the agent still reported *no discovered inventory* while the portal listed 6 servers. Project public network access re-enabled at 11:00 UTC to test |
| Artifact store (project storage account) | **No, in policy-locked tenants** | Chapter 03 - *Properties* shows *The linked storage account is unreachable*. Two causes: (1) the project managed identity had **no role** on the storage account - fixed by granting **Storage Blob Data Contributor**; (2) the storage account has `publicNetworkAccess = Disabled`, enforced by tenant policy. Catalyst reaches its artifact store from the service side, not through the VNet private endpoint, so it stays unreachable. *Storage account can only be configured for public endpoint projects*. **Resolved** after excluding the artifact storage account from the tenant policy and setting it to public access *Enabled* (shared key stays disabled; Catalyst uses its managed identity) |
| Agentless dependency collection on the appliance | Yes | Chapter 03 - `DependencyMapSummaryTelemetryEvent`: 5/5 machines collected every 5 minutes, 0 failures |
| Dependency map in the portal | **Under investigation** | Chapter 03 - *No dependency data available* ~9 h after collection started. Root cause found in the **lab**, not in private networking: the simulated traffic used millisecond connections, never caught by the 5-minute sampling. Fixed with persistent connections (see architecture) |
| Oracle discovery with the **physical appliance** (preview) | **No** (not network related) | Chapter 05 - the appliance update catalog lists `amoraclesvc 2.0.03582.586` but never installs it (*service does not exist*, `IsUpdateAttempted: False`); no *Oracle* credential type. Same on the Hyper-V appliance |
| Oracle discovery with the **Azure Catalyst Collector** (preview) | **Yes** - *Oracle Server (Password based)* credential available (feature flag `EnableOracleDeepDiscovery`); 1 Oracle instance with database details collected in ~10 minutes; ZIP imported in ~2 minutes; inventory shows `ora01:1521` (Oracle server) and user database `FREEPDB1` | Chapter 05 - collector 20261112.1 ships and starts `amoraclesvc` and `ampgsqlsvc`. Collector data is imported as a ZIP into a **new** project: the portal blocks the collector on a project already connected to an appliance (*Create a new migration journey for using Azure Migrate Collector discovery*) |
| Code insights with the **Modernize CLI** (at scale, preview) | **Partial** - .NET (IIS) report ingested in ~10 seconds; **Java (Tomcat) report uploaded but never ingested** | Chapter 07 - three uploads with `Distribution complete: 1/1` and HTTP 200, yet no `codeScanReport` is created and the web app keeps `codeScanDetails: null`. Not network related (the project was public by then). Workaround **verified**: manual ZIP upload of the same `report.json` is validated and mapped (6 code changes) (Step 6.1) |

*This table is updated as each guide chapter is validated.*

## Simpler alternative

If your organisation has no private networking requirement, create the project with **Public endpoint**. Every
chapter works the same; skip the DNS checks and the *Properties* toggle. The appliance then only needs outbound
HTTPS to the [public endpoint URLs](https://learn.microsoft.com/azure/migrate/migrate-appliance#public-cloud-urls).
