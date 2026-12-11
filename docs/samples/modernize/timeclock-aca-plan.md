# Modernization Plan: TimeClock for Azure Container Apps

**Project**: Contoso TimeClock

---

## Technical Framework

- **Language**: Java 8
- **Framework**: Java Servlet/JSP application; no application framework
- **Build Tool**: Maven
- **Database**: Oracle
- **Key Dependencies**: Servlet 3.1, Oracle JDBC, Log4j 1.x, Jackson

---

## Overview

This modernization prepares Contoso TimeClock for Azure Container Apps while
retaining Oracle as its database. The application currently requires an older
Java runtime, writes logs and reads configuration from the local file system,
and has no container packaging. The resulting application will:

- Run on Java 21 LTS.
- Send operational logs to the container console.
- Obtain runtime configuration from environment variables without local files.
- Provide a Dockerfile suitable for Azure Container Apps.
- Retain Oracle connectivity and address known dependency vulnerabilities.

The work is sequenced from runtime upgrade through cloud-ready application
behavior, verification, security remediation, and containerization.

---

## Migration Impact Summary

| App | Original | Azure target | Auth | Change |
|-----|----------|--------------|------|--------|
| TimeClock | Tomcat WAR | Container Apps | Env vars | Java 21 |
| Logs | File | Console | N/A | Cloud logging |
| Config | Local file | Env vars | App supplied | No file dependency |

---

## Open Questions & Questionnaire

- [x] Q: Include infrastructure provisioning? → A: No; code migration only.
- [x] Q: Include integration verification? → A: Yes; mock-mode testing.
- [x] Q: Include CVE remediation? → A: Yes; use the default security scope.
- [x] Q: Which deployment target? → A: Prepare for Azure Container Apps.
- [x] Q: Include containerization? → A: Yes; a Dockerfile is explicitly required.
- [x] Q: Should the database change? → A: No; retain Oracle.
