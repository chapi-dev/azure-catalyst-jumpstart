# Modernization Plan: timeclock-postgres

**Project**: Contoso TimeClock

---

## Technical Framework

- **Language**: Java 21
- **Framework**: Java Servlet 3.1 application on Apache Tomcat 9
- **Build Tool**: Maven
- **Database**: Oracle source; Azure Database for PostgreSQL target
- **Key Dependencies**: Oracle JDBC, raw JDBC, Log4j 2, Jackson, JUnit 5

---

## Overview

> This migration converts the TimeClock application's Oracle-dependent data
> access layer to Azure Database for PostgreSQL while preserving its existing
> HTTP, daemon, configuration, and authentication behavior. The new
> architecture will:
>
> - Replace Oracle JDBC and Oracle-specific SQL with PostgreSQL-compatible
>   application access grounded in the repository's deployed target DDL.
> - Preserve converted package-member, synonym/view, and error contracts,
>   including HTTP 409 for invalid clock sequences.
> - Verify real application JDBC paths against a disposable local PostgreSQL
>   container populated only with synthetic test data.
>
> The migration uses the offline application adapter with the original Oracle
> DDL as source evidence and `database/postgres/timeclock-schema.sql` as the
> authoritative deployed `timeclock` target schema. It does not access
> customer or production databases, provision or deploy Azure infrastructure,
> change authentication policy, or perform unrelated framework upgrades.

---

## Migration Impact Summary

| App | Source | Target | Auth | Note |
|---|---|---|---|---|
| TimeClock | Oracle | Azure PostgreSQL | Existing | Offline DDL migration |

---

## Scope and Constraints

- Treat `database/oracle` as the original Oracle contract.
- Treat `database/postgres/timeclock-schema.sql` as the deployed target
  contract for schema `timeclock`.
- Convert every referenced `PKG_TIMECLOCK` member to its corresponding
  `timeclock."pkg_timeclock$<member>"` routine, using `CALL` for procedures and
  `SELECT` for functions.
- Replace references to the Oracle synonym `CE` with the `timeclock.ce` view.
- Preserve the Oracle `ORA-20002` conflict behavior through PostgreSQL SQLSTATE
  `U0002`, which must continue to produce HTTP 409.
- Keep database configuration exclusively in `DB_URL`, `DB_USER`, and
  `DB_PASSWORD`.
- Permit only disposable, task-owned local PostgreSQL Docker containers for
  database-path verification. Use synthetic data and remove containers and
  task-created volumes after validation.
- Do not access customer or production databases, provision cloud
  infrastructure, deploy the application, alter authentication policy, or
  perform unrelated framework upgrades.

---

## Open Questions & Questionnaire

- [x] Q: Should the plan include infrastructure provisioning? -> A: No; code
  migration only, with no cloud infrastructure provisioning.
- [x] Q: Should the plan include integration testing? -> A: Yes; TestContainer
  mode using a disposable local PostgreSQL Docker container and synthetic data.
- [x] Q: Should the plan include security/CVE remediation? -> A: Yes; limit
  remediation to minimum patched dependency versions and avoid unrelated
  framework upgrades.
- [x] Q: Which Azure deployment target should the plan use? -> A: No
  deployment; migration only.
- [x] Q: Should the plan include application containerization? -> A: No;
  Docker is allowed only for a disposable PostgreSQL validation dependency.

---

## Security Compliance

Scan project dependencies for known CVEs after the database migration and
remediate confirmed vulnerabilities with the minimum patched versions. Any
major-version requirement must be documented rather than expanded into an
unrelated framework upgrade. The application must continue to build and pass
its tests after remediation.
