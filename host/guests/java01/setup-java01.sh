#!/bin/bash
# Runs once on JAVA01 from cloud-init. Builds and deploys the legacy Contoso TimeClock WAR.
set -euxo pipefail
SEED=/mnt/seed
J8=/usr/lib/jvm/java-8-openjdk-amd64

# Hyper-V KVP daemon so the Hyper-V host (and the Catalyst appliance) see IP and OS details.
apt-get install -y "linux-cloud-tools-$(uname -r)" linux-cloud-tools-common || true

grep -q catalyst-lab /etc/hosts || cat "$SEED/hosts.lab" >> /etc/hosts

# Force Java 8 everywhere (tomcat8/maven pull a newer default JRE as a dependency).
update-alternatives --set java "$J8/jre/bin/java" || true
update-alternatives --set javac "$J8/bin/javac" || true
sed -i '/^JAVA_HOME=/d' /etc/default/tomcat8
echo "JAVA_HOME=$J8" >> /etc/default/tomcat8
echo 'JAVA_OPTS="-Djava.awt.headless=true -Xmx768m -Duser.timezone=UTC"' >> /etc/default/tomcat8

# Legacy config file in a hard-coded path, plaintext credentials (on purpose).
mkdir -p /etc/contoso
cp "$SEED/timeclock.properties" /etc/contoso/timeclock.properties
chmod 640 /etc/contoso/timeclock.properties
chgrp tomcat8 /etc/contoso/timeclock.properties
mkdir -p /var/log/contoso && chown tomcat8:tomcat8 /var/log/contoso

rm -rf /opt/contoso-timeclock-src
cp -r "$SEED/app" /opt/contoso-timeclock-src
cd /opt/contoso-timeclock-src
JAVA_HOME=$J8 mvn -B -q -DskipTests package
cp target/timeclock.war /var/lib/tomcat8/webapps/timeclock.war

systemctl enable tomcat8
systemctl restart tomcat8

# Badge terminal sync daemon: long-lived Oracle session (heartbeat 30 s, terminal simulator every 5 min).
# The persistent JAVA01 -> ORA01:1521 connection is what agentless dependency analysis can observe.
rm -f /etc/cron.d/contoso-badge-terminals
cat > /etc/systemd/system/contoso-terminal-sync.service <<'EOF'
[Unit]
Description=Contoso TimeClock badge terminal sync daemon
After=network-online.target tomcat8.service
Wants=network-online.target

[Service]
User=tomcat8
ExecStartPre=/bin/sleep 30
ExecStart=/usr/lib/jvm/java-8-openjdk-amd64/jre/bin/java -cp /var/lib/tomcat8/webapps/timeclock/WEB-INF/classes:/var/lib/tomcat8/webapps/timeclock/WEB-INF/lib/* com.contoso.timeclock.TerminalSyncDaemon
Restart=always
RestartSec=30

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now contoso-terminal-sync.service
touch /var/log/lab-java01.done
