package com.contoso.timeclock;

import java.sql.CallableStatement;
import java.sql.Connection;
import java.sql.Statement;
import java.sql.Types;

import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Badge terminal sync daemon (runs next to Tomcat as a systemd service).
 * Keeps a long-lived Oracle session, like the terminal concentrators of the original system:
 * a heartbeat every 30 seconds and the terminal simulator every 5 minutes.
 * The persistent JAVA01 -> ORA01:1521 connection is also what agentless dependency analysis sees.
 */
public final class TerminalSyncDaemon {
    private static final Logger LOG = LogManager.getLogger(TerminalSyncDaemon.class);
    private static final long HEARTBEAT_MS = 30000L;
    private static final int SIMULATE_EVERY = 10;

    private TerminalSyncDaemon() { }

    public static void main(String[] args) throws InterruptedException {
        LOG.info("Terminal sync daemon starting");
        while (true) {
            try (Connection c = Db.open()) {
                LOG.info("Connected to TIMECLOCK");
                int tick = 0;
                while (true) {
                    try (Statement st = c.createStatement()) {
                        st.execute("SELECT 1 FROM dual");
                    }
                    if (tick % SIMULATE_EVERY == 0) {
                        try (CallableStatement cs = c.prepareCall("{? = call pkg_timeclock.simulate_terminals}")) {
                            cs.registerOutParameter(1, Types.NUMERIC);
                            cs.execute();
                            LOG.info("Terminal sync: " + cs.getInt(1) + " clock events");
                        }
                    }
                    tick++;
                    Thread.sleep(HEARTBEAT_MS);
                }
            } catch (Exception e) {
                LOG.error("Terminal sync failed, reconnecting in 60s", e);
                Thread.sleep(60000L);
            }
        }
    }
}
