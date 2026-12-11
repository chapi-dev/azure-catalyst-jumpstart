# syntax=docker/dockerfile:1

ARG MAVEN_IMAGE=maven:3.9.11-eclipse-temurin-21-alpine@sha256:922927df2c662cdd47ddb116443d6bec4696cfae3de1a0ddac8fcc7b87ce61ae
ARG TOMCAT_IMAGE=tomcat:9.0.121-jdk21-temurin-noble@sha256:6ca2d4996ae97ced79c8f57035d64809e7484e33c9d399bf62576e4544ec0cee

FROM ${MAVEN_IMAGE} AS builder

WORKDIR /workspace
COPY pom.xml ./
RUN mvn -B -ntp dependency:go-offline
COPY src/main ./src/main
RUN mvn -B -ntp -DskipTests package

# Tomcat scripts (catalina.sh) need bash, so the runtime is the official Tomcat image (Ubuntu), not Alpine.
FROM ${TOMCAT_IMAGE} AS runtime

LABEL org.opencontainers.image.title="Contoso TimeClock" \
      org.opencontainers.image.description="Java 21 Tomcat 9 WAR for Azure Container Apps with PostgreSQL connectivity" \
      org.opencontainers.image.version="2.3.1"

ENV PORT=8080 \
    CATALINA_HOME=/usr/local/tomcat \
    CATALINA_BASE=/opt/timeclock \
    CATALINA_TMPDIR=/opt/timeclock/temp

RUN groupadd --system --gid 10001 timeclock \
    && useradd --system --uid 10001 --gid timeclock --no-create-home --home-dir /opt/timeclock --shell /usr/sbin/nologin timeclock \
    && mkdir -p "${CATALINA_BASE}/conf" "${CATALINA_BASE}/logs" "${CATALINA_BASE}/temp" "${CATALINA_BASE}/webapps" "${CATALINA_BASE}/work" \
    && cp -a "${CATALINA_HOME}/conf/." "${CATALINA_BASE}/conf/" \
    && sed -i \
       -e 's/port="8080"/port="${tomcat.http.port}"/' \
       -e 's/<Server port="8005" shutdown="SHUTDOWN">/<Server port="-1" shutdown="SHUTDOWN">/' \
       "${CATALINA_BASE}/conf/server.xml" \
    && rm -rf "${CATALINA_HOME}/webapps"/* \
       "${CATALINA_BASE}/logs"/* "${CATALINA_BASE}/temp"/* "${CATALINA_BASE}/work"/* \
    && chown -R 10001:10001 "${CATALINA_BASE}"

COPY --from=builder --chown=10001:10001 /workspace/target/timeclock.war /opt/timeclock/webapps/ROOT.war

USER 10001:10001
WORKDIR /opt/timeclock
EXPOSE 8080

# Set a numeric PORT at runtime; Tomcat receives it as a system property.
# Database settings (DB_URL, DB_USER, DB_PASSWORD) are intentionally not embedded.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=5 \
  CMD curl -fsS -m 3 -o /dev/null "http://127.0.0.1:${PORT}/api/health" || exit 1

CMD ["/bin/sh", "-c", "case \"${PORT:-8080}\" in ''|*[!0-9]*) echo 'PORT must be a numeric TCP port' >&2; exit 1;; esac; if [ \"${PORT:-8080}\" -lt 1 ] || [ \"${PORT:-8080}\" -gt 65535 ]; then echo 'PORT must be between 1 and 65535' >&2; exit 1; fi; export CATALINA_OPTS=\"${CATALINA_OPTS:-} -Dtomcat.http.port=${PORT:-8080}\"; exec \"${CATALINA_HOME}/bin/catalina.sh\" run"]
