package com.contoso.timeclock;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.CallableStatement;
import java.sql.Connection;
import java.sql.Date;
import java.sql.Driver;
import java.sql.DriverManager;
import java.sql.DriverPropertyInfo;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Statement;
import java.sql.Types;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Properties;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.logging.Logger;

/** Deterministic Oracle/JDBC boundary double selected by the frozen infra decision table. */
public final class MockOracleDriver implements Driver {
    static final String MOCK_URL = "jdbc:mock:timeclock";
    private static final ObjectMapper MAPPER = new ObjectMapper();
    private static final Object LOCK = new Object();

    private static volatile String scenario = "normal";
    private static volatile JsonNode seed;
    private static volatile JsonNode scenarios;
    private static final List<String> calls = new CopyOnWriteArrayList<>();
    private static final List<String> mutations = new CopyOnWriteArrayList<>();
    private static final AtomicInteger connectionAttempts = new AtomicInteger();
    private static final AtomicInteger failedConnections = new AtomicInteger();
    private static final AtomicInteger transientFailuresRemaining = new AtomicInteger();
    private static final AtomicInteger clockEventCount = new AtomicInteger();

    static {
        try {
            DriverManager.registerDriver(new MockOracleDriver());
        } catch (SQLException e) {
            throw new ExceptionInInitializerError(e);
        }
    }

    public static void reset(String mode) throws Exception {
        synchronized (LOCK) {
            scenario = mode;
            seed = fixture("seed-data/oracle-baseline.json");
            scenarios = fixture("mock-scenarios/oracle-mock.json");
            calls.clear();
            mutations.clear();
            connectionAttempts.set(0);
            failedConnections.set(0);
            transientFailuresRemaining.set("transientDaemonFailure".equals(mode) ? 1 : 0);
            clockEventCount.set(seed.get("clockEvents").size());
        }
    }

    static JsonNode fixture(String relative) throws Exception {
        Path file = Path.of("src/test/test-cases/testdata", relative).toAbsolutePath();
        return MAPPER.readTree(Files.readString(file));
    }

    static String currentScenario() {
        return scenario;
    }

    static int connectionAttempts() {
        return connectionAttempts.get();
    }

    static int failedConnections() {
        return failedConnections.get();
    }

    static int clockEventCount() {
        return clockEventCount.get();
    }

    static List<String> calls() {
        return Collections.unmodifiableList(new ArrayList<>(calls));
    }

    static List<String> mutations() {
        return Collections.unmodifiableList(new ArrayList<>(mutations));
    }

    static long countCallsContaining(String fragment) {
        return calls.stream().filter(value -> value.contains(fragment)).count();
    }

    @Override
    public Connection connect(String url, Properties info) throws SQLException {
        if (!acceptsURL(url)) {
            return null;
        }
        int attempt = connectionAttempts.incrementAndGet();
        calls.add("connection:" + attempt);
        System.out.println("[MOCK_ORACLE] connection=" + attempt);
        if ("databaseUnavailable".equals(scenario)
                || "transientDaemonFailure".equals(scenario) && transientFailuresRemaining.getAndDecrement() > 0) {
            failedConnections.incrementAndGet();
            System.out.println("[MOCK_ORACLE] connection=" + attempt + " outcome=failed");
            throw new SQLException("ORA-12541: TNS:no listener", null, 12541);
        }
        System.out.println("[MOCK_ORACLE] connection=" + attempt + " outcome=success");
        return proxy(Connection.class, new ConnectionHandler());
    }

    @Override
    public boolean acceptsURL(String url) {
        return MOCK_URL.equals(url);
    }

    @Override
    public DriverPropertyInfo[] getPropertyInfo(String url, Properties info) {
        return new DriverPropertyInfo[0];
    }

    @Override public int getMajorVersion() { return 1; }
    @Override public int getMinorVersion() { return 0; }
    @Override public boolean jdbcCompliant() { return false; }
    @Override public Logger getParentLogger() { return Logger.getGlobal(); }

    private static final class ConnectionHandler implements InvocationHandler {
        private boolean closed;

        @Override
        public Object invoke(Object proxy, Method method, Object[] args) throws Throwable {
            return switch (method.getName()) {
                case "createStatement" -> statementProxy();
                case "prepareStatement" -> preparedProxy((String) args[0]);
                case "prepareCall" -> callableProxy((String) args[0]);
                case "close" -> { closed = true; yield null; }
                case "isClosed" -> closed;
                case "unwrap" -> null;
                case "isWrapperFor" -> false;
                case "getAutoCommit" -> true;
                case "commit", "rollback", "clearWarnings", "setAutoCommit", "setReadOnly", "setTransactionIsolation", "setCatalog", "setSchema" -> null;
                default -> defaultValue(method.getReturnType());
            };
        }
    }

    private static Object statementProxy() {
        return proxy(Statement.class, new StatementHandler(null));
    }

    private static Object preparedProxy(String sql) {
        return proxy(PreparedStatement.class, new StatementHandler(sql));
    }

    private static Object callableProxy(String sql) {
        return proxy(CallableStatement.class, new StatementHandler(sql));
    }

    private static final class StatementHandler implements InvocationHandler {
        private final String sql;
        private final Map<Integer, Object> parameters = new LinkedHashMap<>();
        private final Map<Integer, Object> outputs = new LinkedHashMap<>();
        private boolean closed;

        private StatementHandler(String sql) {
            this.sql = sql;
        }

        @Override
        public Object invoke(Object proxy, Method method, Object[] args) throws Throwable {
            String name = method.getName();
            if (name.startsWith("set") && args.length >= 2 && args[0] instanceof Integer index) {
                parameters.put(index, args[1]);
                return null;
            }
            return switch (name) {
                case "registerOutParameter" -> { outputs.put((Integer) args[0], null); yield null; }
                case "executeQuery" -> {
                    String actual = args == null ? sql : (String) args[0];
                    yield query(actual, parameters);
                }
                case "execute" -> {
                    executeCall(args == null ? sql : (String) (args.length == 1 && args[0] instanceof String ? args[0] : sql), parameters, outputs);
                    yield true;
                }
                case "getString", "getInt", "getLong", "getDouble" -> outputValue(name, (Integer) args[0], outputs);
                case "close" -> { closed = true; yield null; }
                case "isClosed" -> closed;
                case "unwrap" -> null;
                case "isWrapperFor" -> false;
                case "getConnection" -> null;
                default -> defaultValue(method.getReturnType());
            };
        }
    }

    private static Object outputValue(String name, int index, Map<Integer, Object> outputs) {
        Object value = outputs.get(index);
        if (value == null) {
            return defaultValue(name.equals("getString") ? String.class : name.equals("getLong") ? long.class : name.equals("getDouble") ? double.class : int.class);
        }
        if (name.equals("getString")) return value.toString();
        if (name.equals("getLong")) return Long.valueOf(((Number) value).longValue());
        if (name.equals("getDouble")) return Double.valueOf(((Number) value).doubleValue());
        return Integer.valueOf(((Number) value).intValue());
    }

    private static ResultSet query(String rawSql, Map<Integer, Object> parameters) throws SQLException {
        String sql = compact(rawSql);
        calls.add("select:" + sql + parameterSuffix(parameters));
        if (sql.contains("sys_context('userenv','con_name')")) {
            JsonNode health = health();
            return rows(List.of(List.of(health.get("employees").longValue(), health.get("clockEvents").longValue(), health.get("container").asText())));
        }
        if (sql.contains("select 1 from dual")) {
            return rows(List.of(List.of(1)));
        }
        if (sql.contains("round(pkg_timeclock.week_minutes")) {
            String employee = (String) parameters.get(1);
            JsonNode row = employee(employee);
            if (row == null) return rows(List.of());
            String status = "EMP-1001".equals(employee) ? "ON_SHIFT" : "OFF_SHIFT";
            double weekHours = "EMP-1001".equals(employee) ? 32.5 : 0.0;
            return rows(List.of(List.of(fullName(row), row.get("role").asText(), unitName(row.get("unitId").asInt()), row.get("contractHoursWeek").doubleValue(), weekHours, status)));
        }
        if (sql.contains("from worked_days")) return rows(workedDays((String) parameters.get(1)));
        if (sql.contains("from compliance_alerts") && sql.contains("where employee_no =")) return rows(employeeAlerts((String) parameters.get(1)));
        if (sql.contains("from org_units u where u.unit_type")) return rows(dashboardDepartments());
        if (sql.contains("from mv_hours_by_unit")) return rows(dashboardHours());
        if (sql.contains("where a.alert_date >= trunc(sysdate) - ?")) return rows(globalAlerts(((Number) parameters.get(1)).intValue()));
        if (sql.contains("from compliance_alerts a join employees")) {
            return rows(dashboardAlerts());
        }
        if (sql.contains("start with parent_id is null")) return rows(units());
        throw new SQLException("Unsupported mock SELECT: " + compact(rawSql));
    }

    private static void executeCall(String rawSql, Map<Integer, Object> parameters, Map<Integer, Object> outputs) throws SQLException {
        String sql = compact(rawSql);
        if (sql.equals("select 1 from dual")) {
            calls.add("heartbeat");
            System.out.println("[MOCK_ORACLE] heartbeat");
            return;
        }
        if (sql.contains("pkg_timeclock.clock")) {
            calls.add("call:pkg_timeclock.clock" + parameterSuffix(parameters));
            if ("invalidClockSequence".equals(scenario)) {
                throw new SQLException("ORA-20002: invalid IN/OUT sequence", null, 20002);
            }
            clockEventCount.incrementAndGet();
            mutations.add("clock:" + parameters.get(1) + ":" + parameters.get(2) + ":" + parameters.get(3));
            return;
        }
        if (sql.contains("pkg_timeclock.simulate_terminals")) {
            calls.add("call:pkg_timeclock.simulate_terminals");
            int generated = simulationCount();
            outputs.put(1, generated);
            clockEventCount.addAndGet(generated);
            mutations.add("simulate:" + generated);
            System.out.println("[MOCK_ORACLE] simulate=" + generated);
            return;
        }
        if (sql.contains("pkg_timeclock.can_work_shift")) {
            calls.add("call:pkg_timeclock.can_work_shift" + parameterSuffix(parameters));
            String key = parameters.get(2) + "|" + date(parameters.get(3)) + "|" + parameters.get(4);
            String result = scenario.equals("normal") && key.equals("EMP-1019|2026-12-03|N") ? "REST_11H" : "OK";
            outputs.put(1, result);
            return;
        }
        if (!sql.isEmpty()) throw new SQLException("Unsupported mock call: " + sql);
    }

    private static String date(Object value) {
        if (value instanceof Date date) return date.toString();
        return String.valueOf(value);
    }

    private static JsonNode health() {
        return switch (scenario) {
            case "empty" -> scenarios.get("empty").get("health");
            case "specialText" -> scenarios.get("specialText").get("health");
            default -> scenarios.get("normal").get("health");
        };
    }

    private static int simulationCount() {
        return switch (scenario) {
            case "empty" -> scenarios.get("empty").get("simulateTerminals").asInt();
            case "specialText" -> scenarios.get("specialText").get("simulateTerminals").asInt();
            default -> scenarios.get("normal").get("simulateTerminals").asInt();
        };
    }

    private static JsonNode employee(String employeeNo) {
        for (JsonNode row : seed.get("employees")) if (row.get("employeeNo").asText().equals(employeeNo)) return row;
        return null;
    }

    private static String fullName(JsonNode employee) {
        return employee.get("firstName").asText() + " " + employee.get("lastName").asText();
    }

    private static String unitName(int id) {
        for (JsonNode row : seed.get("orgUnits")) if (row.get("unitId").asInt() == id) return row.get("name").asText();
        return null;
    }

    private static List<List<Object>> dashboardDepartments() {
        if (scenario.equals("empty")) return List.of();
        if (scenario.equals("specialText")) return List.of(List.of("Ω-ICU", "Unit Ω & Critical", 2, 1), List.of("ADM", "Administration", 1, 0), List.of("ED", "Emergency Department", 1, 0));
        return List.of(List.of("ADM", "Administration", 1, 0), List.of("ED", "Emergency Department", 1, 0), List.of("ICU", "Intensive Care", 2, 2));
    }

    private static List<List<Object>> dashboardHours() {
        if (scenario.equals("empty")) return List.of();
        List<List<Object>> rows = new ArrayList<>();
        for (JsonNode h : seed.get("hoursByUnit")) rows.add(List.of(h.get("unitCode").asText(), h.get("weekStart").asText(), h.get("staff").asInt(), h.get("hours").doubleValue(), h.get("overtimeHours").doubleValue(), h.get("nightHours").doubleValue()));
        return rows;
    }

    private static List<List<Object>> dashboardAlerts() {
        if (scenario.equals("empty")) return List.of();
        List<List<Object>> result = new ArrayList<>();
        for (JsonNode alert : seed.get("complianceAlerts")) {
            result.add(List.of(alert.get("alertDate").asText(), alert.get("employeeNo").asText(), fullName(employee(alert.get("employeeNo").asText())), alert.get("ruleCode").asText(), alert.get("detail").asText()));
        }
        return result;
    }

    private static List<List<Object>> workedDays(String employeeNo) {
        List<List<Object>> rows = new ArrayList<>();
        for (JsonNode day : seed.get("workedDays")) if (day.get("employeeNo").asText().equals(employeeNo)) rows.add(List.of(day.get("workDate").asText(), day.get("minutesWorked").asInt(), day.get("nightMinutes").asInt(), day.get("overtimeMinutes").asInt(), day.get("incompleteFlag").asText()));
        return rows;
    }

    private static List<List<Object>> employeeAlerts(String employeeNo) {
        List<List<Object>> rows = new ArrayList<>();
        for (JsonNode alert : seed.get("complianceAlerts")) if (alert.get("employeeNo").asText().equals(employeeNo)) rows.add(List.of(alert.get("alertDate").asText(), alert.get("ruleCode").asText(), alert.get("detail").asText()));
        return rows;
    }

    private static List<List<Object>> units() {
        if (scenario.equals("empty")) return List.of();
        if (scenario.equals("specialText")) {
            JsonNode special = scenarios.get("specialText").get("specialUnit");
            return List.of(List.of(special.get("code").asText(), special.get("label").asText(), special.get("level").asInt(), special.get("path").asText(), special.get("staff").asInt()));
        }
        return List.of(
                List.of("GH", "General Hospital", 1, "/GH", 4),
                List.of("ADM", "  Administration", 2, "/GH/ADM", 1),
                List.of("ED", "  Emergency Department", 2, "/GH/ED", 1),
                List.of("ICU", "  Intensive Care", 2, "/GH/ICU", 2));
    }

    private static List<List<Object>> globalAlerts(int days) {
        List<List<Object>> rows = new ArrayList<>();
        for (JsonNode alert : seed.get("complianceAlerts")) {
            String date = alert.get("alertDate").asText();
            if (days == 0 && !date.equals("2026-12-02")) continue;
            if (date.compareTo("2026-11-26") == 0 && days == 7) continue;
            JsonNode employee = employee(alert.get("employeeNo").asText());
            JsonNode unit = null;
            for (JsonNode candidate : seed.get("orgUnits")) if (candidate.get("unitId").asInt() == employee.get("unitId").asInt()) unit = candidate;
            rows.add(List.of(date, alert.get("employeeNo").asText(), fullName(employee), unit.get("code").asText(), alert.get("ruleCode").asText(), alert.get("detail").asText()));
        }
        return rows;
    }

    private static ResultSet rows(List<List<Object>> rows) {
        return proxy(ResultSet.class, new ResultSetHandler(rows));
    }

    private static final class ResultSetHandler implements InvocationHandler {
        private final List<List<Object>> rows;
        private int index = -1;
        private boolean closed;

        private ResultSetHandler(List<List<Object>> rows) {
            this.rows = rows;
        }

        @Override
        public Object invoke(Object proxy, Method method, Object[] args) {
            String name = method.getName();
            return switch (name) {
                case "next" -> ++index < rows.size();
                case "getString", "getInt", "getLong", "getDouble" -> resultValue(name, (Integer) args[0]);
                case "close" -> { closed = true; yield null; }
                case "isClosed" -> closed;
                case "wasNull" -> false;
                case "unwrap" -> null;
                case "isWrapperFor" -> false;
                default -> defaultValue(method.getReturnType());
            };
        }

        private Object resultValue(String name, int column) {
            Object value = rows.get(index).get(column - 1);
            if (value == null) return name.equals("getString") ? null : defaultValue(name.equals("getLong") ? long.class : name.equals("getDouble") ? double.class : int.class);
            if (name.equals("getString")) return value.toString();
            if (name.equals("getLong")) return Long.valueOf(((Number) value).longValue());
            if (name.equals("getDouble")) return Double.valueOf(((Number) value).doubleValue());
            return Integer.valueOf(((Number) value).intValue());
        }
    }

    private static String parameterSuffix(Map<Integer, Object> parameters) {
        if (parameters.isEmpty()) return "";
        List<String> values = new ArrayList<>();
        parameters.keySet().stream().sorted().forEach(index -> values.add(index + "=" + date(parameters.get(index))));
        return "[" + String.join(",", values) + "]";
    }

    private static String compact(String sql) {
        return sql == null ? "" : sql.replaceAll("\\s+", " ").trim().toLowerCase(Locale.ROOT);
    }

    @SuppressWarnings("unchecked")
    private static <T> T proxy(Class<T> type, InvocationHandler handler) {
        return (T) Proxy.newProxyInstance(type.getClassLoader(), new Class[]{type}, handler);
    }

    private static Object defaultValue(Class<?> type) {
        if (!type.isPrimitive()) return null;
        if (type == boolean.class) return false;
        if (type == byte.class) return (byte) 0;
        if (type == short.class) return (short) 0;
        if (type == int.class) return 0;
        if (type == long.class) return 0L;
        if (type == float.class) return 0F;
        if (type == double.class) return 0D;
        if (type == char.class) return '\0';
        return null;
    }
}
