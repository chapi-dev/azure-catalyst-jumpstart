package com.contoso.timeclock;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;

/**
 * Oracle data access helper configured exclusively from runtime environment variables.
 * A new physical JDBC connection is opened for every request.
 */
public final class Db {
    static final String DB_URL_ENV = "DB_URL";
    static final String DB_USER_ENV = "DB_USER";
    static final String DB_PASSWORD_ENV = "DB_PASSWORD";

    private Db() { }

    private static String environmentValue(String name) {
        String value = System.getenv(name);
        return value == null || value.isBlank() ? null : value;
    }

    static DatabaseConfig config() {
        String url = environmentValue(DB_URL_ENV);
        String user = environmentValue(DB_USER_ENV);
        String password = environmentValue(DB_PASSWORD_ENV);

        List<String> missing = new ArrayList<>(3);
        if (url == null) {
            missing.add(DB_URL_ENV);
        }
        if (user == null) {
            missing.add(DB_USER_ENV);
        }
        if (password == null) {
            missing.add(DB_PASSWORD_ENV);
        }
        if (!missing.isEmpty()) {
            throw new IllegalStateException(
                    "Missing required Oracle database environment variable(s): "
                            + String.join(", ", missing));
        }

        return new DatabaseConfig(url, user, password);
    }

    public static Connection open() throws SQLException {
        DatabaseConfig database = config();
        try {
            Class.forName("oracle.jdbc.driver.OracleDriver");
        } catch (ClassNotFoundException e) {
            throw new SQLException("Oracle driver not found", e);
        }
        return DriverManager.getConnection(database.url(), database.user(), database.password());
    }

    record DatabaseConfig(String url, String user, String password) { }
}
