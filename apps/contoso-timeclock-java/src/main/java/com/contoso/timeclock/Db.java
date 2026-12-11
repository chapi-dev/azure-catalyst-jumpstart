package com.contoso.timeclock;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;

/**
 * PostgreSQL data access helper configured exclusively from runtime environment variables.
 * A new physical JDBC connection is opened for every request.
 * <p>
 * Passwordless (Microsoft Entra ID / managed identity): when DB_URL names the Azure Identity JDBC plugin
 * ({@code authenticationPluginClassName=...AzurePostgresqlAuthenticationPlugin}), DB_PASSWORD is not needed -
 * the plugin gets an access token for the managed identity and DB_USER is its PostgreSQL role.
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
        if (password == null && !usesTokenAuthentication(url)) {
            missing.add(DB_PASSWORD_ENV);
        }
        if (!missing.isEmpty()) {
            throw new IllegalStateException(
                    "Missing required database environment variable(s): "
                            + String.join(", ", missing));
        }

        return new DatabaseConfig(url, user, password);
    }

    static boolean usesTokenAuthentication(String url) {
        return url != null && url.contains("authenticationPluginClassName=");
    }

    public static Connection open() throws SQLException {
        DatabaseConfig database = config();
        try {
            Class.forName("org.postgresql.Driver");
        } catch (ClassNotFoundException e) {
            throw new SQLException("PostgreSQL driver not found", e);
        }
        java.util.Properties properties = new java.util.Properties();
        properties.setProperty("user", database.user());
        if (database.password() != null) {
            properties.setProperty("password", database.password());
        }
        return DriverManager.getConnection(database.url(), properties);
    }

    /**
     * First line of the first SQL failure in the chain: the real PostgreSQL text, never translated. PostgreSQL adds
     * "Where:" context lines (routine name, line number) that do not belong in an API response.
     */
    public static String errorMessage(Throwable failure) {
        SQLException sqlFailure = findSqlException(failure);
        Throwable source = sqlFailure != null ? sqlFailure : failure;
        String message = source == null ? null : source.getMessage();
        if (message == null || message.isBlank()) {
            return "Database operation failed";
        }
        int newline = message.indexOf('\n');
        return newline < 0 ? message : message.substring(0, newline).strip();
    }

    public static boolean isDependencyUnavailable(Throwable failure) {
        SQLException sqlFailure = findSqlException(failure);
        if (sqlFailure == null) {
            return false;
        }
        String state = sqlFailure.getSQLState();
        return state != null
                && (state.startsWith("08")
                    || state.startsWith("28")
                    || "57P01".equals(state)
                    || "57P02".equals(state)
                    || "57P03".equals(state));
    }

    private static SQLException findSqlException(Throwable failure) {
        for (Throwable current = failure; current != null; current = current.getCause()) {
            if (current instanceof SQLException) {
                return (SQLException) current;
            }
        }
        return null;
    }

    record DatabaseConfig(String url, String user, String password) { }
}
