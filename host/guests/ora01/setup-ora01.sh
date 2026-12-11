#!/bin/bash
# Runs once on ORA01 at first boot (systemd lab-oracle-setup.service).
# Installs Oracle AI Database Free, creates the users and loads the legacy TIMECLOCK schema.
set -euxo pipefail
SEED=/opt/labseed
source "$SEED/ora.env"   # ORACLE_RPM_URL, LAB_PASSWORD, PDB

if ! rpm -qa | grep -q '^oracle-ai-database-free\|^oracle-database-free'; then
  curl -L --fail --retry 5 -o /tmp/oracle-free.rpm "$ORACLE_RPM_URL"
  dnf -y localinstall /tmp/oracle-free.rpm
  rm -f /tmp/oracle-free.rpm
fi

INIT=$(ls /etc/init.d/oracle-free-* | head -1)
if [ ! -d /opt/oracle/oradata/FREE ]; then
  (echo "$LAB_PASSWORD"; echo "$LAB_PASSWORD") | "$INIT" configure
fi
systemctl enable "$(basename "$INIT")" || chkconfig "$(basename "$INIT")" on || true

SQLPLUS=$(find /opt/oracle/product -type f -name sqlplus -path '*/bin/*' | head -1)
export ORACLE_HOME=$(dirname "$(dirname "$SQLPLUS")")
export ORACLE_SID=FREE
export PATH=$ORACLE_HOME/bin:$PATH
cat > /etc/profile.d/oracle.sh <<EOF
export ORACLE_HOME=$ORACLE_HOME
export ORACLE_SID=FREE
export PATH=\$ORACLE_HOME/bin:\$PATH
EOF

run_sql() {  # $1 = connect string, $2 = file
  sed "s/{{PASSWORD}}/$LAB_PASSWORD/g" "$2" > /tmp/lab.sql
  chmod 644 /tmp/lab.sql
  su oracle -c "NLS_LANG=AMERICAN_AMERICA.AL32UTF8 ORACLE_HOME=$ORACLE_HOME ORACLE_SID=FREE $ORACLE_HOME/bin/sqlplus -s -L '$1' @/tmp/lab.sql"
  rm -f /tmp/lab.sql
}

run_sql "/ as sysdba" "$SEED/oracle/00-users.sql"
for f in "$SEED"/oracle/[1-9]*.sql; do
  run_sql "timeclock/$LAB_PASSWORD@//localhost:1521/$PDB" "$f"
done

touch /var/log/lab-ora01.done
