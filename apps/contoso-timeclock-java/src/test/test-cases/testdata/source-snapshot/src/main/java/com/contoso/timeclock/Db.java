package com.contoso.timeclock;

import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;

import org.apache.log4j.Logger;

/**
 * Legacy data access helper: reads a properties file from a fixed path and opens a new
 * physical JDBC connection per request (no pool, no secrets store).
 */
public final class Db {
    private static final Logger LOG = Logger.getLogger(Db.class);
    private static final String CONFIG_PATH = "/etc/contoso/timeclock.properties";
    private static Properties props;

    private Db() { }

    static synchronized Properties config() {
        if (props == null) {
            Properties p = new Properties();
            InputStream in = null;
            try {
                in = new FileInputStream(CONFIG_PATH);
                p.load(in);
            } catch (IOException e) {
                LOG.error("Cannot read " + CONFIG_PATH, e);
                throw new IllegalStateException("Missing configuration " + CONFIG_PATH, e);
            } finally {
                if (in != null) {
                    try { in.close(); } catch (IOException ignored) { }
                }
            }
            props = p;
        }
        return props;
    }

    public static Connection open() throws SQLException {
        try {
            Class.forName("oracle.jdbc.driver.OracleDriver");
        } catch (ClassNotFoundException e) {
            throw new SQLException("Oracle driver not found", e);
        }
        Properties p = config();
        return DriverManager.getConnection(p.getProperty("db.url"), p.getProperty("db.user"), p.getProperty("db.password"));
    }
}
