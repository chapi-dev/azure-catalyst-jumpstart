package com.contoso.timeclock;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;

import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * Badge terminal sync daemon (runs next to Tomcat as a systemd service).
 * Keeps a long-lived PostgreSQL session, like the terminal concentrators:
 * a heartbeat every 30 seconds and the terminal simulator every 5 minutes.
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
                        st.execute("SELECT 1");
                    }
                    if (tick % SIMULATE_EVERY == 0) {
                        try (PreparedStatement ps = c.prepareStatement(
                                "SELECT timeclock.\"pkg_timeclock$simulate_terminals\"()");
                             ResultSet rs = ps.executeQuery()) {
                            rs.next();
                            LOG.info("Terminal sync: " + rs.getInt(1) + " clock events");
                        }
                    }
                    tick++;
                    Thread.sleep(HEARTBEAT_MS);
                }
            } catch (Exception e) {
                if (Db.isDependencyUnavailable(e)) {
                    LOG.error("Terminal sync failed, reconnecting in 60s: " + Db.errorMessage(e));
                } else {
                    LOG.error("Terminal sync failed, reconnecting in 60s", e);
                }
                Thread.sleep(60000L);
            }
        }
    }
}
