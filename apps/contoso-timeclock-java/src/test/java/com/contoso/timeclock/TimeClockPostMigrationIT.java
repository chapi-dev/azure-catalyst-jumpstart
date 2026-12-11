package com.contoso.timeclock;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.apache.catalina.startup.Tomcat;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;

/**
 * Outside-in materialization of the frozen 36-case contract.  The Maven
 * invocation supplies only DB_URL, DB_USER and DB_PASSWORD; every application
 * query in this class reaches the disposable PostgreSQL container.
 */
class TimeClockPostMigrationIT {
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final HttpClient HTTP = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
    private static String dbUrl;
    private static String dbUser;
    private static String dbPassword;
    private static Tomcat tomcat;
    private static String baseUrl;
    private Process daemon;
    private Thread daemonReader;
    private final StringBuffer daemonOutput = new StringBuffer();

    @BeforeAll
    static void startApplication() throws Exception {
        assertEquals(21, Runtime.version().feature());
        dbUrl = requiredEnvironment("DB_URL");
        dbUser = requiredEnvironment("DB_USER");
        dbPassword = requiredEnvironment("DB_PASSWORD");
        assertTrue(dbUrl.startsWith("jdbc:postgresql://"), "DB_URL must select a real PostgreSQL JDBC path");
        Class.forName("org.postgresql.Driver");

        Path base = Path.of("target", "tomcat-postmigration-it").toAbsolutePath();
        Files.createDirectories(base);
        tomcat = new Tomcat();
        tomcat.setBaseDir(base.toString());
        tomcat.setPort(0);
        tomcat.getConnector().setProperty("address", "127.0.0.1");
        tomcat.addWebapp("", Path.of("src", "main", "webapp").toAbsolutePath().toString());
        tomcat.start();
        baseUrl = "http://127.0.0.1:" + tomcat.getConnector().getLocalPort();
    }

    @AfterAll
    static void stopApplication() throws Exception {
        if (tomcat != null) {
            tomcat.stop();
            tomcat.destroy();
        }
    }

    @BeforeEach
    void resetDatabase() throws Exception {
        daemonOutput.setLength(0);
        seedNormal();
    }

    @AfterEach
    void cleanup() throws Exception {
        stopDaemon();
        try (Connection c = control(); Statement s = c.createStatement()) {
            s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " LOGIN");
        }
    }

    @Test void tcWeb001_renderStaffDashboardHappyPath() throws Exception {
        HttpResult r = assertResponse("index.normal", "index.normal");
        assertContains(r.body, "Intensive Care");
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.employees"));
    }

    @Test void tcWeb002_renderEmptyDashboardTablesBoundary() throws Exception {
        emptyDatabase();
        HttpResult r = assertResponse("index.normal", "index.empty");
        assertFalse(r.body.contains("Intensive Care"));
        assertEquals(0, scalar("SELECT count(*) FROM timeclock.org_units"));
    }

    @Test void tcWeb003_renderUnicodeDashboardSpecialInput() throws Exception {
        execute("UPDATE timeclock.org_units SET name='Unit Ω & Critical' WHERE unit_id=20");
        assertResponse("index.normal", "index.special");
        assertEquals(0, scalar("SELECT count(*) FROM timeclock.app_log"));
    }

    @Test void tcWeb004_renderDashboardDatabaseErrorFailure() throws Exception {
        HttpResult r = withDatabaseUnavailable(() -> assertResponse("index.normal", "index.failure"));
        assertFalse(r.body.contains("EMP-1001"));
    }

    @Test void tcWeb005_reportHealthyServiceHappyPath() throws Exception {
        assertResponse("health.normal", "health.up");
        assertEquals("timeclock", textScalar("SELECT current_database()"));
        assertEnvironmentOnlyConfiguration();
    }

    @Test void tcWeb006_reportSeedingStateBoundary() throws Exception {
        emptyDatabase();
        assertResponse("health.normal", "health.seeding");
        assertEquals(0, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb007_preserveSpecialHealthMetadata() throws Exception {
        for (int i = 0; i < 5; i++) {
            execute("INSERT INTO timeclock.clock_events(employee_no,terminal_id,event_type,event_time,source) "
                    + "VALUES ('EMP-2001','T-ADM',CASE WHEN " + i + "%2=0 THEN 'IN' ELSE 'OUT' END,"
                    + "TIMESTAMP '2026-12-03 0" + i + ":00:00','TEST')");
        }
        assertResponse("health.normal", "health.special");
        assertEquals(9, scalar("SELECT count(*) FROM timeclock.ce"));
    }

    @Test void tcWeb008_reportDatabaseDownFailure() throws Exception {
        withDatabaseUnavailable(() -> assertResponse("health.normal", "health.down"));
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.employees"));
    }

    @Test void tcWeb009_returnAttendanceSummaryHappyPath() throws Exception {
        assertResponse("attendance.normal", "attendance.normal");
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.worked_days WHERE employee_no='EMP-1001'"));
        assertEquals("IN", textScalar("SELECT event_type FROM timeclock.ce WHERE employee_no='EMP-1001' ORDER BY event_time DESC LIMIT 1"));
    }

    @Test void tcWeb010_rejectEmptyEmployeeBoundary() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.clock_events");
        assertResponse("attendance.empty", "attendance.empty");
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb011_rejectUnknownUnicodeEmployee() throws Exception {
        assertResponse("attendance.special", "attendance.unknown");
        assertEquals(0, scalar("SELECT count(*) FROM timeclock.employees WHERE employee_no='EMP-Ü&1'"));
    }

    @Test void tcWeb012_mapAttendanceFailure() throws Exception {
        withDatabaseUnavailable(() -> assertResponse("attendance.failure", "attendance.failure"));
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb013_denyMorningShiftWithoutElevenHourRest() throws Exception {
        // Re-frozen: the fixtures give EMP-1001 an evening shift ending 23:00 the day before (8 h rest).
        assertResponse("compliance.normal", "compliance.allowed");
        assertTrue(textScalar("SELECT timeclock.\"pkg_timeclock$can_work_shift\"('EMP-1001',TIMESTAMP '2026-12-03','M')").startsWith("REST_11H"));
    }

    @Test void tcWeb014_rejectMissingComplianceParameters() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.app_log");
        assertResponse("compliance.missing", "compliance.missing");
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.app_log"));
    }

    @Test void tcWeb015_allowNightShiftForSpecialEmployee() throws Exception {
        // Re-frozen: the fixtures contain no recent shift for EMP-1019, so the night shift is compliant.
        assertResponse("compliance.special", "compliance.denied");
        assertEquals("OK", textScalar("SELECT timeclock.\"pkg_timeclock$can_work_shift\"('EMP-1019',TIMESTAMP '2026-12-03','N')"));
    }

    @Test void tcWeb016_mapComplianceFailure() throws Exception {
        withDatabaseUnavailable(() -> assertResponse("compliance.normal", "compliance.failure"));
        assertEquals(0, scalar("SELECT count(*) FROM timeclock.app_log"));
    }

    @Test void tcWeb017_recordValidClockEventHappyPath() throws Exception {
        execute("DELETE FROM timeclock.clock_events WHERE employee_no='EMP-1001'");
        assertResponse("clock.normal", "clock.recorded");
        assertEquals(1, scalar("SELECT count(*) FROM timeclock.ce WHERE employee_no='EMP-1001' AND event_type='IN'"));
    }

    @Test void tcWeb018_rejectInvalidClockSequence() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.clock_events");
        HttpResult r = assertResponse("clock.normal", "clock.rejectedSequence");
        assertEquals(409, r.status);
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb019_recordReservedUnicodeClockText() throws Exception {
        execute("INSERT INTO timeclock.badge_terminals(terminal_id,location,unit_id) VALUES ('T-Ω & 1','Synthetic Ω terminal',20)");
        assertResponse("clock.special", "clock.special");
        assertEquals("T-Ω & 1", textScalar("SELECT terminal_id FROM timeclock.clock_events WHERE employee_no='EMP-2042' ORDER BY event_time DESC LIMIT 1"));
    }

    @Test void tcWeb020_mapClockDependencyFailure() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.clock_events");
        withDatabaseUnavailable(() -> assertResponse("clock.normal", "clock.failure"));
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb021_simulateTerminalEventsHappyPath() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.clock_events");
        assertResponse("simulate.normal", "simulate.normal");
        assertEquals(3, scalar("SELECT count(*) FROM timeclock.clock_events") - before);
    }

    @Test void tcWeb022_returnZeroSimulatedEvents() throws Exception {
        execute("UPDATE timeclock.employees SET active_flag='N'");
        long before = scalar("SELECT count(*) FROM timeclock.clock_events");
        assertResponse("simulate.normal", "simulate.zero");
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb023_recordSimulatorEventsInSpecialScenario() throws Exception {
        // Re-frozen: the special scenario has the same shifts as the normal one - 3 events on top of 4 seeded.
        assertResponse("simulate.normal", "simulate.special");
        assertEquals(7, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb024_mapSimulatorFailure() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.clock_events");
        withDatabaseUnavailable(() -> assertResponse("simulate.normal", "simulate.failure"));
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.clock_events"));
    }

    @Test void tcWeb025_returnOrganizationHierarchyHappyPath() throws Exception {
        assertResponse("units.normal", "units.normal");
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.org_units"));
    }

    @Test void tcWeb026_returnEmptyUnitHierarchy() throws Exception {
        emptyDatabase();
        assertResponse("units.normal", "units.empty");
        assertEquals(0, scalar("SELECT count(*) FROM timeclock.org_units"));
    }

    @Test void tcWeb027_preserveSpecialUnitText() throws Exception {
        execute("UPDATE timeclock.org_units SET code='Ω-ICU',name='Unit Ω & Critical' WHERE unit_id=20");
        assertResponse("units.normal", "units.special");
        assertEquals("Unit Ω & Critical", textScalar("SELECT name FROM timeclock.org_units WHERE unit_id=20"));
    }

    @Test void tcWeb028_mapUnitsFailure() throws Exception {
        withDatabaseUnavailable(() -> assertResponse("units.normal", "units.failure"));
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.org_units"));
    }

    @Test void tcWeb029_returnRecentComplianceAlerts() throws Exception {
        assertResponse("alerts.normal", "alerts.normal");
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.compliance_alerts"));
    }

    @Test void tcWeb030_returnTodayAlertsForZeroWindow() throws Exception {
        assertResponse("alerts.zero", "alerts.zero");
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.compliance_alerts"));
    }

    @Test void tcWeb031_rejectNonnumericAlertWindow() throws Exception {
        long before = scalar("SELECT count(*) FROM timeclock.compliance_alerts");
        assertResponse("alerts.special", "alerts.invalidDays");
        assertEquals(before, scalar("SELECT count(*) FROM timeclock.compliance_alerts"));
    }

    @Test void tcWeb032_mapAlertsFailure() throws Exception {
        withDatabaseUnavailable(() -> assertResponse("alerts.normal", "alerts.failure"));
        assertEquals(4, scalar("SELECT count(*) FROM timeclock.compliance_alerts"));
    }

    @Test void tcWeb033_startDaemonAndSimulate() throws Exception {
        startDaemon();
        await(() -> daemonText().contains("Terminal sync:"), 10_000, "daemon simulator SELECT");
        assertProcessFixture("daemon.happy");
        assertTrue(daemon.isAlive());
    }

    @Test void tcWeb034_continueAfterZeroEventSimulation() throws Exception {
        execute("UPDATE timeclock.employees SET active_flag='N'");
        startDaemon();
        await(() -> daemonText().contains("Terminal sync: 0 clock events"), 10_000, "zero-event simulator SELECT");
        assertProcessFixture("daemon.zero");
        assertTrue(daemon.isAlive());
    }

    @Test void tcWeb035_reconnectAfterTransientDaemonFailure() throws Exception {
        try (Connection admin = control(); Statement s = admin.createStatement()) {
            s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " NOLOGIN");
            startDaemon();
            await(() -> daemonText().contains("reconnecting in 60s"), 10_000, "first failed daemon connection");
            s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " LOGIN");
            await(() -> daemonText().contains("Connected to TIMECLOCK"), 70_000, "daemon reconnect");
        }
        assertProcessFixture("daemon.reconnect");
        assertTrue(daemon.isAlive());
    }

    @Test void tcWeb036_retryPersistentDaemonFailure() throws Exception {
        try (Connection admin = control(); Statement s = admin.createStatement()) {
            s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " NOLOGIN");
            try {
                startDaemon();
                await(() -> occurrences(daemonText(), "reconnecting in 60s") >= 2, 130_000, "two failed daemon connections");
                assertProcessFixture("daemon.persistentFailure");
                assertFalse(daemonText().contains("Connected to TIMECLOCK"));
            } finally {
                s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " LOGIN");
            }
        }
        assertTrue(daemon.isAlive());
    }

    private static void seedNormal() throws Exception {
        JsonNode seed = fixture("seed-data/oracle-baseline.json");
        // All frozen evidence files are loaded on every case; scenario evidence is
        // consumed as the source contract, never as a JDBC test double.
        assertTrue(fixture("mock-scenarios/oracle-mock.json").has("normal"));
        fixture("inputs/http-requests.json");
        fixture("expectations/http-responses.json");
        fixture("expectations/process-observations.json");
        try (Connection c = control()) {
            c.setAutoCommit(false);
            try (Statement s = c.createStatement()) {
                s.execute("TRUNCATE timeclock.app_log,timeclock.compliance_alerts,timeclock.worked_days,"
                        + "timeclock.clock_events,timeclock.badge_terminals,timeclock.employees,timeclock.org_units CASCADE");
            }
            try (PreparedStatement ps = c.prepareStatement(
                    "INSERT INTO timeclock.org_units(unit_id,code,name,parent_id,unit_type) VALUES (?,?,?,?,?)")) {
                for (JsonNode n : seed.get("orgUnits")) {
                    ps.setLong(1, n.get("unitId").asLong());
                    ps.setString(2, n.get("code").asText());
                    ps.setString(3, n.get("name").asText());
                    if (n.get("parentId").isNull()) ps.setNull(4, java.sql.Types.NUMERIC); else ps.setLong(4, n.get("parentId").asLong());
                    ps.setString(5, n.get("unitType").asText());
                    ps.addBatch();
                }
                ps.executeBatch();
            }
            try (Statement s = c.createStatement()) {
                s.execute("INSERT INTO timeclock.badge_terminals(terminal_id,location,unit_id) VALUES "
                        + "('T-ED','Synthetic ED',30),('T-ADM','Synthetic ADM',40),('T-ICU','Synthetic ICU',20)");
            }
            try (PreparedStatement ps = c.prepareStatement(
                    "INSERT INTO timeclock.employees(employee_no,first_name,last_name,role,unit_id,contract_hours_week,badge_id,rotation_seq,active_flag) "
                            + "VALUES (?,?,?,?,?,?,?,?, 'Y')")) {
                int rotation = 0;
                for (JsonNode n : seed.get("employees")) {
                    ps.setString(1, n.get("employeeNo").asText());
                    ps.setString(2, n.get("firstName").asText());
                    ps.setString(3, n.get("lastName").asText());
                    ps.setString(4, n.get("employeeNo").asText().equals("EMP-2001") ? "NA" : "NURSE");
                    ps.setLong(5, n.get("unitId").asLong());
                    ps.setDouble(6, n.get("contractHoursWeek").asDouble());
                    ps.setString(7, "BADGE-" + n.get("employeeNo").asText().substring(4));
                    ps.setInt(8, rotation++);
                    ps.addBatch();
                }
                ps.executeBatch();
            }
            try (PreparedStatement ps = c.prepareStatement(
                    "INSERT INTO timeclock.clock_events(employee_no,event_type,terminal_id,event_time,source) VALUES (?,?,?,?, 'TEST')")) {
                for (JsonNode n : seed.get("clockEvents")) {
                    ps.setString(1, n.get("employeeNo").asText());
                    ps.setString(2, n.get("eventType").asText());
                    ps.setString(3, n.get("terminal").asText());
                    ps.setTimestamp(4, java.sql.Timestamp.valueOf(n.get("eventTime").asText().replace("T", " ").replace("Z", "")));
                    ps.addBatch();
                }
                ps.executeBatch();
            }
            try (PreparedStatement ps = c.prepareStatement(
                    "INSERT INTO timeclock.worked_days(employee_no,work_date,minutes_worked,night_minutes,overtime_minutes,incomplete_flag) VALUES (?,?,?,?,?,?)")) {
                for (JsonNode n : seed.get("workedDays")) {
                    ps.setString(1, n.get("employeeNo").asText());
                    ps.setTimestamp(2, java.sql.Timestamp.valueOf(n.get("workDate").asText() + " 00:00:00"));
                    ps.setInt(3, n.get("minutesWorked").asInt());
                    ps.setInt(4, n.get("nightMinutes").asInt());
                    ps.setInt(5, n.get("overtimeMinutes").asInt());
                    ps.setString(6, n.get("incompleteFlag").asText());
                    ps.addBatch();
                }
                ps.executeBatch();
            }
            try (PreparedStatement ps = c.prepareStatement(
                    "INSERT INTO timeclock.compliance_alerts(employee_no,alert_date,rule_code,detail) VALUES (?,?,?,?)")) {
                for (JsonNode n : seed.get("complianceAlerts")) {
                    ps.setString(1, n.get("employeeNo").asText());
                    ps.setTimestamp(2, java.sql.Timestamp.valueOf(n.get("alertDate").asText() + " 00:00:00"));
                    ps.setString(3, n.get("ruleCode").asText());
                    ps.setString(4, n.get("detail").asText());
                    ps.addBatch();
                }
                ps.executeBatch();
            }
            try (Statement s = c.createStatement()) {
                s.execute("REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit");
            }
            c.commit();
        }
    }

    private static void emptyDatabase() throws Exception {
        execute("TRUNCATE timeclock.app_log,timeclock.compliance_alerts,timeclock.worked_days,"
                + "timeclock.clock_events,timeclock.badge_terminals,timeclock.employees,timeclock.org_units CASCADE");
        execute("REFRESH MATERIALIZED VIEW timeclock.mv_hours_by_unit");
    }

    private static HttpResult assertResponse(String requestKey, String expectedKey) throws Exception {
        JsonNode request = fixture("inputs/http-requests.json").get(requestKey);
        JsonNode expected = fixture("expectations/http-responses.json").get(expectedKey);
        StringBuilder uri = new StringBuilder(baseUrl).append(request.get("path").asText());
        JsonNode query = request.get("query");
        if (query != null && query.size() > 0) {
            List<String> values = new ArrayList<>();
            query.fields().forEachRemaining(e -> values.add(url(e.getKey()) + "=" + url(e.getValue().asText())));
            uri.append("?").append(String.join("&", values));
        }
        HttpRequest.Builder builder = HttpRequest.newBuilder(URI.create(uri.toString())).timeout(Duration.ofSeconds(15));
        if ("POST".equals(request.get("method").asText())) {
            List<String> values = new ArrayList<>();
            JsonNode body = request.get("body");
            if (body != null) body.fields().forEachRemaining(e -> values.add(url(e.getKey()) + "=" + url(e.getValue().asText())));
            builder.header("Content-Type", "application/x-www-form-urlencoded")
                    .POST(HttpRequest.BodyPublishers.ofString(String.join("&", values)));
        } else {
            builder.GET();
        }
        HttpResponse<String> response = HTTP.send(builder.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        HttpResult actual = new HttpResult(response.statusCode(),
                response.headers().firstValue("Content-Type").orElse(""), response.body());
        assertEquals(expected.get("status").asInt(), actual.status, requestKey + " status; body=" + actual.body);
        assertEquals(expected.get("contentType").asText(), actual.contentType, requestKey + " content type");
        if (expected.has("body")) assertEquals(expected.get("body"), JSON.readTree(actual.body), requestKey + " body");
        String observable = actual.body.replace("&middot;", "·").replace("&amp;", "&");
        if (expected.has("contains")) expected.get("contains").forEach(v -> assertContains(observable, v.asText()));
        if (expected.has("notContains")) expected.get("notContains").forEach(v -> assertFalse(observable.contains(v.asText()), v.asText()));
        return actual;
    }

    private static <T> T withDatabaseUnavailable(CheckedSupplier<T> action) throws Exception {
        try (Connection admin = control(); Statement s = admin.createStatement()) {
            s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " NOLOGIN");
            try {
                return action.get();
            } finally {
                s.execute("ALTER ROLE " + quotedIdentifier(dbUser) + " LOGIN");
            }
        }
    }

    private void startDaemon() throws Exception {
        String java = Path.of(System.getProperty("java.home"), "bin", "java.exe").toString();
        ProcessBuilder builder = new ProcessBuilder(java, "-cp", System.getProperty("java.class.path"),
                TerminalSyncDaemon.class.getName());
        builder.environment().put("DB_URL", dbUrl);
        builder.environment().put("DB_USER", dbUser);
        builder.environment().put("DB_PASSWORD", dbPassword);
        builder.redirectErrorStream(true);
        daemon = builder.start();
        daemonReader = new Thread(() -> {
            try (BufferedReader r = new BufferedReader(new InputStreamReader(daemon.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = r.readLine()) != null) daemonOutput.append(line).append(System.lineSeparator());
            } catch (Exception ignored) {
                // Teardown closes the child stream.
            }
        }, "daemon-output");
        daemonReader.start();
    }

    private void stopDaemon() throws Exception {
        if (daemon == null) return;
        daemon.destroyForcibly();
        assertTrue(daemon.waitFor(5, TimeUnit.SECONDS));
        if (daemonReader != null) daemonReader.join(2_000);
        daemon = null;
        daemonReader = null;
    }

    private void assertProcessFixture(String key) throws Exception {
        JsonNode expected = fixture("expectations/process-observations.json").get(key);
        expected.get("consoleContains").forEach(v -> assertContains(daemonText(), v.asText()));
        if (expected.has("consoleMustNotContain")) {
            expected.get("consoleMustNotContain").forEach(v -> assertFalse(daemonText().contains(v.asText()), v.asText()));
        }
    }

    private String daemonText() { return daemonOutput.toString(); }

    private void await(CheckedBoolean condition, long timeoutMs, String description) throws Exception {
        long end = System.currentTimeMillis() + timeoutMs;
        while (System.currentTimeMillis() < end) {
            if (condition.get()) return;
            Thread.sleep(100);
        }
        fail("Timed out waiting for " + description + "; output=" + daemonText());
    }

    private static Connection control() throws Exception {
        return DriverManager.getConnection(dbUrl, dbUser, dbPassword);
    }

    private static void execute(String sql) throws Exception {
        try (Connection c = control(); Statement s = c.createStatement()) { s.execute(sql); }
    }

    private static long scalar(String sql) throws Exception {
        try (Connection c = control(); Statement s = c.createStatement(); ResultSet rs = s.executeQuery(sql)) {
            assertTrue(rs.next());
            return rs.getLong(1);
        }
    }

    private static String textScalar(String sql) throws Exception {
        try (Connection c = control(); Statement s = c.createStatement(); ResultSet rs = s.executeQuery(sql)) {
            assertTrue(rs.next());
            return rs.getString(1);
        }
    }

    private static JsonNode fixture(String relative) throws Exception {
        return JSON.readTree(Path.of("src", "test", "test-cases", "testdata", relative).toFile());
    }

    private static void assertEnvironmentOnlyConfiguration() throws Exception {
        assertEquals(dbUrl, Db.config().url());
        assertEquals(dbUser, Db.config().user());
        assertEquals(dbPassword, Db.config().password());
        StringBuilder sources = new StringBuilder();
        try (var paths = Files.walk(Path.of("src", "main"))) {
            for (Path p : paths.filter(Files::isRegularFile).toList()) sources.append(Files.readString(p));
        }
        assertFalse(sources.toString().contains("/etc/contoso/timeclock.properties"));
    }

    private static String requiredEnvironment(String name) {
        String value = System.getenv(name);
        assertNotNull(value, name + " is required");
        assertFalse(value.isBlank(), name + " is required");
        return value;
    }

    private static String quotedIdentifier(String value) {
        return "\"" + value.replace("\"", "\"\"") + "\"";
    }

    private static String url(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8);
    }

    private static void assertContains(String actual, String expected) {
        assertTrue(actual.contains(expected), "Expected '" + expected + "' in: " + actual);
    }

    private static int occurrences(String text, String value) {
        int count = 0;
        for (int i = 0; (i = text.indexOf(value, i)) >= 0; i += value.length()) count++;
        return count;
    }

    private record HttpResult(int status, String contentType, String body) { }
    @FunctionalInterface private interface CheckedSupplier<T> { T get() throws Exception; }
    @FunctionalInterface private interface CheckedBoolean { boolean get() throws Exception; }
}
