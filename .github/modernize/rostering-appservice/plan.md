# Modernization Plan: rostering-appservice

**Project**: ContosoRostering (`apps/contoso-roster-web`)

## Technical Framework

- **Language**: C# on .NET Framework 4.6
- **Framework**: ASP.NET Web Forms on IIS
- **Build Tool**: MSBuild, with `packages.config`
- **Database**: SQL Server, accessed through ADO.NET and stored procedures
- **Key Dependencies**: System.Web, Newtonsoft.Json 9.0.1, and the TimeClock
  HTTP API

## Overview

Modernize ContosoRostering for Azure App Service on .NET 10 while retaining
SQL Server and the existing rostering workflows. Web Forms and System.Web are
not supported on .NET 10, so the UI and request lifecycle need a supported
replacement rather than a framework version change alone. The migration will:

- Preserve the roster, coverage, staff profile, assignment, and TimeClock
  compliance and override flows.
- Read the SQL connection from runtime configuration and support managed
  identity where the SQL deployment supports Microsoft Entra authentication.
- Replace in-process session state with a scale-out-safe approach, preserving
  the last-visit behavior and its 30-minute expiration.
- Emit application and error logs to the console instead of local files.
- Review dependency vulnerabilities before the application is considered ready.

Work is sequenced from runtime and UI migration through configuration, state,
logging, and security. The task list in `.metadata/tasks.json` defines the
execution order and validation criteria. This is a plan, not a deployment.

## Task 001 side-by-side application

The .NET 10 Razor Pages application is in `apps/contoso-roster-web-modernized`;
its dependency-free behavioral test harness is in
`apps/contoso-roster-web-modernized-tests`. The original
`apps/contoso-roster-web` remains unchanged: the host lab copies that entire
directory to IIS, so the new application is deliberately outside it. The lab
does not deploy the new application automatically.

Build and run it independently with the .NET 10 SDK:

```powershell
dotnet build apps\contoso-roster-web-modernized\ContosoRostering.Web.csproj
dotnet test apps\contoso-roster-web-modernized-tests\modern-tests.csproj
dotnet run --project apps\contoso-roster-web-modernized\ContosoRostering.Web.csproj
```

For an unconfigured local run, set `ASPNETCORE_ENVIRONMENT=Development`;
outside Development the shared key-ring setting described below is required.
Set `TimeClockApiBase` to the existing TimeClock service URL. Publish the
modern project separately and configure its own ASP.NET Core host; do not copy
it into the legacy IIS document root. Assignment is blocked when TimeClock is
unreachable unless the user explicitly overrides it.

Tasks 003 and 004 replace in-process session and local file logging as
described below. Task 005's scoped dependency review is recorded below; it is
not a production-readiness or comprehensive security assessment. The new JSON
client does not use Newtonsoft type-name deserialization; the legacy application is untouched.
The test harness uses in-memory SQL and TimeClock substitutes and a real local
HTTP server; it does not verify connectivity to the lab databases or API.

## Task 002 SQL runtime configuration

The modern app reads `ConnectionStrings:ContosoRoster` when opening each
connection. Supply **one** setting at runtime: the App Service application
setting `ConnectionStrings__ContosoRoster`, or an App Service connection
string named `ContosoRoster` of type SQL Server (injected as
`SQLCONNSTR_ContosoRoster`). Both map to the same ASP.NET Core configuration
key; avoid setting both. Use protected App Service settings or a Key Vault
reference for secrets. Do not commit credentials, print connection strings, or
put secrets in command-line arguments.

On an Entra-enabled SQL target, enable the App Service system-assigned
identity and configure a connection string like:

```text
Server=tcp:<sql-host>,1433;Database=ContosoRoster;Authentication=Active Directory Managed Identity;Encrypt=True;TrustServerCertificate=False
```

For a user-assigned managed identity, attach it to the app and add
`User ID=<managed-identity-client-id>` to that string. Omit `User ID` for
system-assigned identity. SqlClient 7.1.2 uses the separately referenced
Microsoft.Data.SqlClient.Extensions.Azure 7.1.0 provider. Provision the
identity as an Entra SQL principal and grant only the execution and data
permissions required by the existing procedures and queries, including archive
read access. Configure the SQL Entra administrator and directory permissions
needed to create principals. Verify authentication, both database mappings, and
effective permissions using that identity in the actual deployment.

For a SQL target without Entra authentication, configure SQL authentication in
the same runtime setting using `Server`, `Database=ContosoRoster`,
`User ID`, and `Password`, plus `Encrypt=True;TrustServerCertificate=False`.
Store the password only in protected configuration, rotate it, and grant the
SQL login the same least-privilege rights. Do not set `Authentication=Active
Directory Managed Identity` or integrated security for this fallback.

`GetStats` still reads
`ContosoRosterArchive.dbo.ArchivedAssignments` by three-part name. Azure SQL
Managed Instance or a suitably configured SQL Server can support this
cross-database access; ordinary Azure SQL Database does not support this
three-part cross-database query. Both databases must be accessible on the same
instance, and the identity/login must have effective access in both, including
any permissions needed by stored procedures. Test ownership chains and
cross-database access for the chosen principals rather than granting broad
privileges. Preserve the existing procedures and schemas.

Require TLS with a trusted server certificate whose name matches the SQL
endpoint; use a trusted CA and configure DNS/certificate names correctly.
Avoid `TrustServerCertificate=True` and disabling encryption in production.
The SQL Server 2016 lab may require a trusted certificate or an explicitly
accepted isolated-lab-only exception. App Service must have network routing,
DNS, firewall/NSG and SQL port access to the target (for example via VNet
integration and a private endpoint or other approved route). SQL Server 2016
in the existing lab uses mixed SQL authentication and is not an Entra managed
identity target; its SQL fallback and cross-database permissions must be
validated on the lab network. The legacy lab and its deployment remain
unchanged.

The tests verify configuration mapping, SQL-authentication and managed-identity
connection string parsing, provider registration, and safe malformed-setting
errors, including a real HTTP error path. They do not establish a live SQL or
managed identity connection, validate TLS/network or database permissions, or
prove the procedures work against a deployed database.

## Task 003 last-visit state

The modern app stores the previous page-render timestamp in the anonymous
browser's `Contoso.LastVisit` cookie, not in an instance-local session. Each
render refreshes its 30-minute `Max-Age` and timestamp; requests to static
files do not refresh it. The footer displays the previous timestamp in the
serving instance's local time as `HH:mm`. The cookie is HttpOnly, SameSite=Lax,
and Secure outside Development; production therefore requires HTTPS. Configure
the same time zone and synchronized clocks on all instances.

The cookie contains an unsigned, strictly formatted 13-digit Unix-millisecond
timestamp. Malformed timestamps, those at least 30 minutes old, and those more
than one minute in the future are treated as a first visit. Up to one minute
of future clock skew is tolerated, so server-side acceptance can extend up to
31 minutes from the true previous visit under skew. The browser may also
discard or block the cookie. It is client-controlled and is only an
informational display: never use it for authorization, security decisions, or
trusted auditing. There is no shared secret, Redis, or affinity requirement.
The existing lab is unchanged.

The test harness uses a controllable clock and alternates real HTTP requests
between independently built and separately listening app hosts. It checks
first/subsequent visits, sliding expiry and boundary, invalid and future
values including skew, and cookie attributes. These hosts run in one test
process, not a deployed App Service or production HTTPS environment.

### Razor antiforgery and Data Protection key ring

The informational last-visit cookie does not use Data Protection, but Razor
antiforgery cookies and form tokens do. Every non-Development instance must
set `DataProtection__KeyRingPath` to the same **absolute, existing directory**
on durable shared storage, accessible to the application identity on every
instance. Set the literal resolved path, not `%HOME%` or `$HOME` in the
setting: configuration values are not shell-expanded. The app uses the
fixed Data Protection application name `ContosoRoster.Modern` for configured
key rings. Startup rejects missing, relative, nonexistent or unwritable paths
and checks that a usable persisted key can be read; it does not fall back to
the default key store in non-Development environments. A directory existing
on each machine is not proof it is shared or durable: deployment must verify
that all instances actually see the same files and new keys.

For App Service, provision a dedicated directory on a verified persistent,
shared App Service storage mount, such as a properly configured shared
`HOME` location, and set its actual absolute path for the OS and deployment.
App Service HOME defaults and persistence differ by hosting OS and container
configuration; do not assume a default HOME or that a container's writable
layer is shared. In particular, verify persistent storage is enabled and
mounted for Linux custom containers where applicable. Slots and separately
deployed apps may have distinct storage: configure and verify the intended
sharing explicitly. App Service affinity is not a substitute. Development
without this setting keeps the framework's local defaults and is not intended
for scale-out; Development may set the path explicitly for cross-host tests.

Explicit filesystem persistence disables Data Protection's automatic
at-rest key encryption: the XML key material can be plaintext. Protect the
shared storage and backups with verified encryption at rest (and encryption
in transit for remote mounts), restrict directory read/write/delete and
backup access to the app identity and authorized operators, and prevent
other apps or untrusted users from accessing or modifying it. Storage-level
encryption does not protect keys from principals with filesystem access. If
the threat model requires application-level key encryption, implement and
operate a shared certificate or key-management protector before deployment;
this application does not configure one. Anyone who can read or alter keys
can compromise protected payloads. Treat the key ring as secret material.

Provision permissions before startup, retain old keys across restarts, scale
events, rotation, backups and recovery, and preserve access to any
key-encryption material for the lifetime of those keys. Do not delete keys
to perform routine rotation; loss or inconsistent restoration invalidates
outstanding antiforgery tokens. Monitor storage availability, permissions,
key rotation and cross-instance behavior; a successful startup check cannot
guarantee future storage availability, secure ACLs, encryption or shared
mount semantics. Limit sharing to instances of the same trust boundary.
The real HTTP harness checks missing and isolated rings and submits a form
issued by one independently built host to a second host using persisted keys.
It does not validate App Service storage, encryption, permissions or failover.

## Task 004 console logging

The modern app uses a JSON console logger for startup, TimeClock
warnings, successful shift assignments and unhandled errors. Assignment entries
contain the numeric assignment ID, override flag and a bounded compliance
classification (`OK`, `REST_11H`, `MAX_48H`, `unknown` or `other`), not
employee identifiers or untrusted compliance text. TimeClock failures and
unhandled errors do not include URLs or request data.
Unhandled errors include the server-generated request ID displayed on the
error page, rather than a potentially client-supplied activity ID.
Framework categories other than ASP.NET Core diagnostics and HttpClient logging
are suppressed. Diagnostics pass through the console provider without their
untrusted formatted state or scopes. Exception entries contain types and only
explicitly allowlisted, constant safe application messages, including SQL
configuration errors, and a few fixed runtime messages for up to eight inner
exceptions. All other messages are withheld because arbitrary third-party or
user-controlled exception text can contain secrets. Diagnostics include the
same request ID shown on the error page. The provider never renders an
exception or stack trace. Non-exception diagnostic
events retain their severity and event ID, but not their untrusted message.
For each `SqlException` in that chain, at most eight SQL errors are recorded
with their numeric code and severity. Known codes have bounded classifications
for timeout, deadlock, login failure, database access failure, duplicate key,
and constraint violation; unknown codes are `other`. A truncation flag signals
omitted errors. SQL messages, server, database, procedure and connection
information are never included. Handled SQL assignment failures also emit
these diagnostics before the existing safe user-facing error is returned.
Application log messages are reconstructed only from reviewed templates and
bounded primitive fields; arbitrary state, formatters and objects are not
rendered or serialized. Any future logging category, template or provider
must be reviewed for sensitive data.
The two rule classifications accept only exact codes or the ordinal,
case-sensitive code followed immediately by `:`; all suffix text is discarded,
including newlines and other untrusted content.

No local log folder is used. **Standard output is not durable audit storage.**
Configure App Service console collection and an appropriate protected,
centralized destination, retention, access controls, monitoring and delivery
verification before relying on these records for audit; collection and
retention are not provisioned by this task. Console output can be lost when
collection is unavailable or the process terminates, and entries are not
transactionally coupled to SQL commits. Audit requirements may require a
separate durable transactional design.

The tests capture actual JSON console output for assignment classifications and
override, failed TimeClock requests containing a test employee query, and a
synthetic sensitive exception through real HTTP in Production and Development.
They check severity, structured fields, bounded synthetic SQL errors, hostile
formatted state and objects, error-page correlation including an
untrusted request ID header, redaction and absence of a local log directory, but
do not validate App Service collection or retention.

## Task 005 dependency and TimeClock security review

On 2026-12-03, .NET SDK 11.0.100 restored the modern test project and its
modern application project with NuGet auditing enabled at the `low` threshold
and `all` dependency mode. The modern application has two direct package
references, Microsoft.Data.SqlClient 7.1.2 and
Microsoft.Data.SqlClient.Extensions.Azure 7.1.0; the test project has no
additional direct packages. Both project graphs were scanned, including
transitive packages. NuGet reported **no known vulnerable packages** for
either project. No package was added or upgraded, so no major-version change
or associated new breaking-change risk was introduced.

The configured nuget.org source and its vulnerability index were reachable;
the base and update vulnerability pages returned HTTP 200. The other
configured source was the local Visual Studio offline package source. These
results are a point-in-time NuGet advisory check of resolved packages, not
proof that all software or deployment components are vulnerability-free.
The scan does not assess the .NET shared runtime, operating system, container,
SQL Server, external TimeClock service, future advisories, or the legacy lab.
The separate CodeQL check timed out and produced no result; it is not part of
the successful NuGet dependency audit. Repeat the dependency scan during
deployment and ongoing maintenance.

The modern TimeClock client uses `System.Net.Http.Json` to deserialize into
concrete `Attendance` and `ComplianceResponse` records using default
`System.Text.Json` settings, without type-name activation configuration.
The harness exercises `$type` metadata on both responses and nested
attendance data and checks that a named canary type is not instantiated.
This does not assess the external TimeClock service itself.

The original `apps/contoso-roster-web` source and packaging remain untouched
and still use Newtonsoft.Json 9.0.1 with `TypeNameHandling.All`. This
intentionally vulnerable legacy lab is explicitly excluded from the modern
application security results and must not be treated as remediated.

Validation commands, from the repository root:

```powershell
dotnet restore apps\contoso-roster-web-modernized-tests\modern-tests.csproj --force --no-http-cache -p:NuGetAudit=true -p:NuGetAuditMode=all -p:NuGetAuditLevel=low
dotnet list apps\contoso-roster-web-modernized\ContosoRostering.Web.csproj package --vulnerable --include-transitive --no-restore
dotnet list apps\contoso-roster-web-modernized-tests\modern-tests.csproj package --vulnerable --include-transitive --no-restore
dotnet build apps\contoso-roster-web-modernized\ContosoRostering.Web.csproj --no-restore
dotnet test apps\contoso-roster-web-modernized-tests\modern-tests.csproj --no-restore
```

Restore, both audits, build and the complete behavioral harness passed. The
build reported zero warnings and errors. The harness uses substitutes for SQL
and TimeClock and local HTTP hosts, not deployed production services.

## Migration Impact Summary

| Application | Original service | Target | Authentication | Comments |
|---|---|---|---|---|
| Rostering | IIS / Web Forms | App Service / .NET 10 | Unchanged | UI migration |
| Rostering | SQL Server | SQL Server | Managed identity | When supported |
| Rostering | In-process session | Scale-out-safe state | N/A | Last visit |
| Rostering | Local log files | Console | N/A | App and error logs |
| Rostering | TimeClock HTTP API | Existing API | Unchanged | Preserve behavior |

## Decisions and Risks

- The modern application preserves the legacy anonymous access model: it does
  not authenticate users or authorize roster viewing, assignment, or overrides.
  Do not expose it to untrusted users before an appropriate access-control
  solution is implemented and verified.
- The unchanged lab `dbo.usp_AssignShift` checks for an existing staff/date
  row before inserting, without concurrency protection. Concurrent requests
  can both pass the check; `UX_SA_Staff_Date_Shift` includes `ShiftCode` and
  therefore permits different shifts for the same staff member and date.
  Before production, agree on the business invariant and remediate it in the
  production database, for example by cleaning existing conflicting data and
  enforcing a unique `(StaffId, ShiftDate)` constraint, with appropriate
  conflict handling and concurrent integration tests. If multiple shifts per
  date are legitimate, design and enforce the intended overlap rule
  transactionally instead. Assess existing seed/archive data and deployment
  impact first. The legacy lab SQL is intentionally unchanged; the in-memory
  harness does not test concurrent SQL transactions.
- Confirm the SQL Server hosting model and Microsoft Entra authentication
  support. Provision the managed identity as a least-privilege database
  principal and grant access to the required procedures, tables, and archive.
  Until supported, supply any fallback credentials through protected runtime
  configuration, never source control.
- `GetStats` queries `ContosoRosterArchive` across databases. Verify that the
  selected SQL Server environment supports this access before changing
  hosting; preserve the query's behavior or agree on an equivalent.
- The TimeClock API is an existing external dependency. Its unavailable
  response blocks assignments unless the user selects override; preserve and
  verify this behavior. Review the security implications with the owner.
- The existing application has no automated test project. During execution,
  add focused verification for changed behavior, including multi-instance
  state, SQL authentication and connectivity, logging, and assignment flows.
- The App Service resource, SQL network path, identity permissions, deployment
  process, and production authentication policy require owner confirmation;
  provisioning and deployment are not part of this plan.
