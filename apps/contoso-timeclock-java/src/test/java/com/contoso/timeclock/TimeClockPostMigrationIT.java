package com.contoso.timeclock;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.apache.catalina.LifecycleException;
import org.apache.catalina.startup.Tomcat;
import org.junit.jupiter.api.AfterAll;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.InputStreamReader;
import java.io.PrintStream;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;

/** 1:1 executable materialization of the frozen 36-case migration contract. */
class TimeClockPostMigrationIT {
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final HttpClient HTTP = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(5)).build();
    private static Tomcat tomcat;
    private static String baseUrl;
    private static PrintStream originalOut;
    private static PrintStream originalErr;
    private static final ByteArrayOutputStream CONSOLE = new ByteArrayOutputStream();
    private Process daemon;
    private Thread daemonReader;
    private final StringBuffer DAEMON_CONSOLE = new StringBuffer();

    @BeforeAll
    static void startApplication() throws Exception {
        assertEquals(21, Runtime.version().feature(), "application must execute on Java 21");
        assertNotNull(System.getenv("DB_URL"));
        assertNotNull(System.getenv("DB_USER"));
        assertNotNull(System.getenv("DB_PASSWORD"));
        Class.forName(MockOracleDriver.class.getName());

        originalOut = System.out;
        originalErr = System.err;
        PrintStream capture = new PrintStream(CONSOLE, true, StandardCharsets.UTF_8);
        System.setOut(capture);
        System.setErr(capture);

        Path base = Path.of("target", "tomcat-it").toAbsolutePath();
        Files.createDirectories(base);
        tomcat = new Tomcat();
        tomcat.setBaseDir(base.toString());
        tomcat.setPort(0);
        tomcat.getConnector().setProperty("address", "127.0.0.1");
        Path webapp = Path.of("src", "main", "webapp").toAbsolutePath();
        tomcat.addWebapp("", webapp.toString());
        tomcat.start();
        baseUrl = "http://127.0.0.1:" + tomcat.getConnector().getLocalPort();
    }

    @AfterAll
    static void stopApplication() throws Exception {
        try {
            if (tomcat != null) tomcat.stop();
            if (tomcat != null) tomcat.destroy();
        } finally {
            System.setOut(originalOut);
            System.setErr(originalErr);
        }
    }

    @BeforeEach
    void resetBeforeCase() throws Exception {
        assertNull(daemon, "each TC must use an isolated daemon state");
        CONSOLE.reset();
        DAEMON_CONSOLE.setLength(0);
        MockOracleDriver.reset("normal");
    }

    @AfterEach
    void cleanupAfterCase() throws Exception {
        stopDaemon();
    }

    @Test
    void tcWeb001_renderStaffDashboardHappyPath() throws Exception {
        HttpResult result = requestAndAssert("index.normal", "index.normal", "normal");
        containsAll(result.body(), "Intensive Care", "Emergency Department", "Administration");
        assertEquals(3, selectCalls(), "three dashboard reads are required");
        assertTrue(MockOracleDriver.mutations().isEmpty());
        assertEquals(0, MockOracleDriver.countCallsContaining("call:"));
    }

    @Test
    void tcWeb002_renderEmptyDashboardTablesBoundary() throws Exception {
        HttpResult result = requestAndAssert("index.normal", "index.empty", "empty");
        notContains(result.body(), "Intensive Care", "Emergency Department", "Administration");
        assertEquals(3, selectCalls());
        assertTrue(MockOracleDriver.mutations().isEmpty());
        assertEquals(0, MockOracleDriver.countCallsContaining("call:"));
    }

    @Test
    void tcWeb003_renderUnicodeDashboardSpecialInput() throws Exception {
        HttpResult result = requestAndAssert("index.normal", "index.special", "specialText");
        containsAll(result.body(), "Núria García", "Unit Ω & Critical", "Zoë O'Neil");
        assertEquals(3, selectCalls());
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb004_renderDashboardDatabaseErrorFailure() throws Exception {
        HttpResult result = requestAndAssert("index.normal", "index.failure", "databaseUnavailable");
        notContains(result.body(), "Intensive Care", "EMP-1001");
        assertEquals(1, MockOracleDriver.failedConnections());
        assertEquals(0, selectCalls());
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb005_reportHealthyServiceHappyPath() throws Exception {
        requestAndAssert("health.normal", "health.up", "normal");
        assertEquals(MockOracleDriver.MOCK_URL, Db.config().url());
        assertEquals(System.getenv("DB_USER"), Db.config().user());
        assertEquals(System.getenv("DB_PASSWORD"), Db.config().password());
        String productionSources = productionSources();
        assertFalse(productionSources.contains("/etc/contoso/timeclock.properties"));
        assertFalse(productionSources.contains("/var/log/contoso"));
        assertTrue(Files.notExists(Path.of("timeclock.properties.template")));
        assertEquals(1, MockOracleDriver.countCallsContaining("sys_context"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb006_reportSeedingStateBoundary() throws Exception {
        JsonNode body = requestAndAssert("health.normal", "health.seeding", "empty").json();
        assertEquals(0, body.get("employees").asInt());
        assertEquals("SEEDING", body.get("status").asText());
        assertFalse(body.has("UP"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb007_preserveSpecialHealthMetadata() throws Exception {
        requestAndAssert("health.normal", "health.special", "specialText");
        assertEquals(1, MockOracleDriver.countCallsContaining("sys_context"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb008_reportOracleDownFailure() throws Exception {
        JsonNode body = requestAndAssert("health.normal", "health.down", "databaseUnavailable").json();
        assertEquals("DOWN", body.get("status").asText());
        assertFalse(body.has("employees"));
        assertFalse(body.has("clockEvents"));
        assertFalse(body.has("container"));
        assertEquals(1, MockOracleDriver.failedConnections());
        assertEquals(0, selectCalls());
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb009_returnAttendanceSummaryHappyPath() throws Exception {
        JsonNode body = requestAndAssert("attendance.normal", "attendance.normal", "normal").json();
        assertEquals(4, body.get("last14Days").size());
        assertEquals(1, body.get("alerts").size());
        assertEquals(3, selectCalls());
        assertTrue(MockOracleDriver.calls().stream().anyMatch(v -> v.contains("1=EMP-1001") && v.contains("worked_days")));
    }

    @Test
    void tcWeb010_rejectEmptyEmployeeBoundary() throws Exception {
        JsonNode body = requestAndAssert("attendance.empty", "attendance.empty", "normal").json();
        assertEquals(0, MockOracleDriver.connectionAttempts());
        assertEquals(List.of("error"), fieldNames(body));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb011_rejectUnknownUnicodeEmployee() throws Exception {
        JsonNode body = requestAndAssert("attendance.special", "attendance.unknown", "normal").json();
        assertEquals(1, selectCalls());
        assertTrue(MockOracleDriver.calls().stream().anyMatch(v -> v.contains("1=EMP-Ü&1")));
        assertFalse(body.has("last14Days"));
        assertFalse(body.has("alerts"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb012_mapAttendanceFailure() throws Exception {
        JsonNode body = requestAndAssert("attendance.failure", "attendance.failure", "databaseUnavailable").json();
        assertEquals(1, MockOracleDriver.failedConnections());
        assertEquals(0, selectCalls());
        assertEquals(List.of("error"), fieldNames(body));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb013_allowCompliantShiftHappyPath() throws Exception {
        requestAndAssert("compliance.normal", "compliance.allowed", "normal");
        assertEquals(1, MockOracleDriver.countCallsContaining("pkg_timeclock.can_work_shift"));
        assertTrue(MockOracleDriver.calls().stream().anyMatch(v -> v.contains("2=EMP-1001") && v.contains("3=2026-12-03") && v.contains("4=M")));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb014_rejectMissingComplianceParameters() throws Exception {
        JsonNode body = requestAndAssert("compliance.missing", "compliance.missing", "normal").json();
        assertEquals(0, MockOracleDriver.connectionAttempts());
        assertEquals(List.of("error"), fieldNames(body));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb015_returnDeniedSpecialEmployeeShift() throws Exception {
        JsonNode body = requestAndAssert("compliance.special", "compliance.denied", "normal").json();
        assertEquals("REST_11H", body.get("result").asText());
        assertFalse(body.get("allowed").asBoolean());
        assertTrue(MockOracleDriver.calls().stream().anyMatch(v -> v.contains("2=EMP-1019") && v.contains("4=N")));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb016_mapComplianceFailure() throws Exception {
        JsonNode body = requestAndAssert("compliance.normal", "compliance.failure", "databaseUnavailable").json();
        assertEquals(1, MockOracleDriver.failedConnections());
        assertEquals(List.of("error"), fieldNames(body));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb017_recordValidClockEventHappyPath() throws Exception {
        requestAndAssert("clock.normal", "clock.recorded", "normal");
        assertEquals(5, MockOracleDriver.clockEventCount());
        assertEquals(1, MockOracleDriver.mutations().stream().filter(v -> v.equals("clock:EMP-1001:T-ED:IN")).count());
        assertContains(console(), "Clock IN EMP-1001 at T-ED");
    }

    @Test
    void tcWeb018_rejectInvalidClockSequence() throws Exception {
        JsonNode body = requestAndAssert("clock.normal", "clock.rejectedSequence", "invalidClockSequence").json();
        assertEquals(4, MockOracleDriver.clockEventCount());
        assertTrue(MockOracleDriver.mutations().isEmpty());
        assertEquals("REJECTED", body.get("status").asText());
        assertFalse(console().contains("Clock IN EMP-1001 at T-ED"));
    }

    @Test
    void tcWeb019_recordReservedUnicodeClockText() throws Exception {
        requestAndAssert("clock.special", "clock.special", "specialText");
        assertEquals(5, MockOracleDriver.clockEventCount());
        assertTrue(MockOracleDriver.mutations().contains("clock:EMP-2042:T-Ω & 1:OUT"), "observed mutations=" + MockOracleDriver.mutations());
        assertContains(console(), "Clock OUT EMP-2042 at T-Ω & 1");
    }

    @Test
    void tcWeb020_mapClockDependencyFailure() throws Exception {
        JsonNode body = requestAndAssert("clock.normal", "clock.failure", "databaseUnavailable").json();
        assertEquals(4, MockOracleDriver.clockEventCount());
        assertTrue(MockOracleDriver.mutations().isEmpty());
        assertEquals("REJECTED", body.get("status").asText());
        assertFalse(console().contains("Clock IN EMP-1001 at T-ED"));
    }

    @Test
    void tcWeb021_simulateTerminalEventsHappyPath() throws Exception {
        requestAndAssert("simulate.normal", "simulate.normal", "normal");
        assertEquals(7, MockOracleDriver.clockEventCount());
        assertEquals(1, MockOracleDriver.countCallsContaining("pkg_timeclock.simulate_terminals"));
        assertTrue(MockOracleDriver.mutations().contains("simulate:3"));
        assertContains(console(), "Terminal simulator recorded 3 events");
    }

    @Test
    void tcWeb022_returnZeroSimulatedEvents() throws Exception {
        requestAndAssert("simulate.normal", "simulate.zero", "empty");
        assertEquals(4, MockOracleDriver.clockEventCount());
        assertEquals(1, MockOracleDriver.countCallsContaining("pkg_timeclock.simulate_terminals"));
        assertTrue(MockOracleDriver.mutations().contains("simulate:0"));
    }

    @Test
    void tcWeb023_preserveMultiEventSimulationResult() throws Exception {
        requestAndAssert("simulate.normal", "simulate.special", "specialText");
        assertEquals(9, MockOracleDriver.clockEventCount());
        assertTrue(MockOracleDriver.mutations().contains("simulate:5"));
    }

    @Test
    void tcWeb024_mapSimulatorFailure() throws Exception {
        JsonNode body = requestAndAssert("simulate.normal", "simulate.failure", "databaseUnavailable").json();
        assertEquals(4, MockOracleDriver.clockEventCount());
        assertFalse(body.has("events"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
        assertFalse(console().contains("Terminal simulator recorded"));
    }

    @Test
    void tcWeb025_returnOrganizationHierarchyHappyPath() throws Exception {
        JsonNode body = requestAndAssert("units.normal", "units.normal", "normal").json();
        assertEquals(4, body.size());
        assertEquals(1, MockOracleDriver.countCallsContaining("start with parent_id is null"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb026_returnEmptyUnitHierarchy() throws Exception {
        JsonNode body = requestAndAssert("units.normal", "units.empty", "empty").json();
        assertTrue(body.isArray());
        assertEquals(0, body.size());
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb027_preserveSpecialUnitText() throws Exception {
        JsonNode body = requestAndAssert("units.normal", "units.special", "specialText").json();
        assertEquals("Ω-ICU", body.get(0).get("code").asText());
        assertEquals("  Unit Ω & Critical", body.get(0).get("label").asText());
        assertEquals("/GH/Ω-ICU", body.get(0).get("path").asText());
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb028_mapUnitsFailure() throws Exception {
        JsonNode body = requestAndAssert("units.normal", "units.failure", "databaseUnavailable").json();
        assertEquals(List.of("error"), fieldNames(body));
        assertEquals(1, MockOracleDriver.failedConnections());
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb029_returnRecentComplianceAlerts() throws Exception {
        JsonNode body = requestAndAssert("alerts.normal", "alerts.normal", "normal").json();
        assertEquals(3, body.size());
        assertEquals(1, MockOracleDriver.countCallsContaining("1=7"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb030_returnTodayAlertsForZeroWindow() throws Exception {
        JsonNode body = requestAndAssert("alerts.zero", "alerts.zero", "normal").json();
        assertEquals(1, body.size());
        assertEquals("2026-12-02", body.get(0).get("date").asText());
        assertEquals(1, MockOracleDriver.countCallsContaining("1=0"));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb031_rejectNonnumericAlertWindow() throws Exception {
        JsonNode body = requestAndAssert("alerts.special", "alerts.invalidDays", "normal").json();
        assertTrue(MockOracleDriver.connectionAttempts() <= 1);
        assertEquals(0, selectCalls());
        assertEquals(List.of("error"), fieldNames(body));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb032_mapAlertsFailure() throws Exception {
        JsonNode body = requestAndAssert("alerts.normal", "alerts.failure", "databaseUnavailable").json();
        assertEquals(1, MockOracleDriver.failedConnections());
        assertEquals(List.of("error"), fieldNames(body));
        assertTrue(MockOracleDriver.mutations().isEmpty());
    }

    @Test
    void tcWeb033_startDaemonAndSimulate() throws Exception {
        startDaemon("normal");
        await(() -> daemonConsole().contains("Terminal sync: 3 clock events"), 5_000, "initial daemon tick");
        JsonNode expected = fixture("expectations/process-observations.json").get("daemon.happy");
        assertProcessContract(expected);
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] connection=1 outcome=success"));
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] heartbeat"));
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] simulate=3"));
        assertFalse(daemonConsole().contains("reconnecting in 60s"));
        stopDaemon();
    }

    @Test
    void tcWeb034_continueAfterZeroEventSimulation() throws Exception {
        startDaemon("empty");
        await(() -> daemonConsole().contains("Terminal sync: 0 clock events"), 5_000, "zero-event daemon tick");
        JsonNode expected = fixture("expectations/process-observations.json").get("daemon.zero");
        assertProcessContract(expected);
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] heartbeat"));
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] simulate=0"));
        assertFalse(daemonConsole().contains("reconnecting in 60s"));
        stopDaemon();
    }

    @Test
    void tcWeb035_reconnectAfterTransientDaemonFailure() throws Exception {
        startDaemon("transientDaemonFailure");
        await(() -> daemonConsole().contains("[MOCK_ORACLE] connection=2 outcome=success")
                && daemonConsole().contains("Connected to TIMECLOCK")
                && daemonConsole().contains("[MOCK_ORACLE] heartbeat"), 70_000, "transient reconnect");
        JsonNode expected = fixture("expectations/process-observations.json").get("daemon.reconnect");
        assertProcessContract(expected);
        assertEquals(60_000, expected.get("scheduledReconnectDelayMs").asInt());
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] connection=1 outcome=failed"));
        assertTrue(daemonConsole().contains("[MOCK_ORACLE] heartbeat"));
        stopDaemon();
    }

    @Test
    void tcWeb036_retryPersistentDaemonFailure() throws Exception {
        startDaemon("databaseUnavailable");
        await(() -> daemonConsole().contains("[MOCK_ORACLE] connection=2 outcome=failed"), 130_000, "two persistent retries");
        JsonNode expected = fixture("expectations/process-observations.json").get("daemon.persistentFailure");
        assertProcessContract(expected);
        assertEquals(60_000, expected.get("scheduledReconnectDelayMs").asInt());
        assertFalse(daemonConsole().contains("[MOCK_ORACLE] heartbeat"));
        assertFalse(daemonConsole().contains("[MOCK_ORACLE] simulate="));
        stopDaemon();
    }

    private HttpResult requestAndAssert(String requestKey, String expectedKey, String scenario) throws Exception {
        JsonNode requests = fixture("inputs/http-requests.json");
        JsonNode responses = fixture("expectations/http-responses.json");
        JsonNode requestSpec = requests.get(requestKey);
        JsonNode expected = responses.get(expectedKey);
        JsonNode mockScenarios = fixture("mock-scenarios/oracle-mock.json");
        JsonNode seed = fixture("seed-data/oracle-baseline.json");
        assertNotNull(requestSpec, requestKey);
        assertNotNull(expected, expectedKey);
        assertNotNull(mockScenarios.get(scenario), scenario);
        assertNotNull(seed.get("orgUnits"));
        MockOracleDriver.reset(scenario);
        CONSOLE.reset();

        String method = requestSpec.get("method").asText();
        String path = requestSpec.get("path").asText();
        StringBuilder uri = new StringBuilder(baseUrl).append(path);
        JsonNode query = requestSpec.get("query");
        if (query != null && query.isObject() && query.size() > 0) {
            uri.append('?');
            List<String> fields = new ArrayList<>();
            query.fields().forEachRemaining(field -> fields.add(url(field.getKey()) + '=' + url(field.getValue().asText())));
            uri.append(String.join("&", fields));
        }
        HttpRequest.Builder builder = HttpRequest.newBuilder(URI.create(uri.toString())).timeout(Duration.ofSeconds(15));
        if ("POST".equals(method)) {
            StringBuilder form = new StringBuilder();
            JsonNode body = requestSpec.get("body");
            if (body != null && body.isObject()) {
                List<String> fields = new ArrayList<>();
                body.fields().forEachRemaining(field -> fields.add(url(field.getKey()) + '=' + url(field.getValue().asText())));
                form.append(String.join("&", fields));
            }
            builder.header("Content-Type", requestSpec.get("headers").get("Content-Type").asText()).POST(HttpRequest.BodyPublishers.ofString(form.toString()));
        } else {
            builder.GET();
        }
        HttpResponse<String> response = HTTP.send(builder.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
        HttpResult result = new HttpResult(response.statusCode(), response.headers().firstValue("Content-Type").orElse(""), response.body());
        assertEquals(expected.get("status").asInt(), result.status(), requestKey + " status; body=" + result.body());
        assertEquals(expected.get("contentType").asText(), result.contentType(), requestKey + " content type");
        if (expected.has("body")) assertEquals(expected.get("body"), result.json(), requestKey + " body");
        String observableBody = expected.get("contentType").asText().startsWith("text/html")
                ? result.body().replace("&middot;", "·").replace("&amp;", "&")
                : result.body();
        if (expected.has("contains")) expected.get("contains").forEach(value -> assertContains(observableBody, value.asText()));
        if (expected.has("notContains")) expected.get("notContains").forEach(value -> assertFalse(observableBody.contains(value.asText()), value.asText()));
        return result;
    }

    private void startDaemon(String scenario) throws Exception {
        String java = Path.of(System.getProperty("java.home"), "bin", "java.exe").toString();
        ProcessBuilder builder = new ProcessBuilder(java, "-cp", System.getProperty("java.class.path"), TerminalSyncDaemonMockLauncher.class.getName());
        builder.environment().put("DB_URL", MockOracleDriver.MOCK_URL);
        builder.environment().put("DB_USER", "integration-test");
        builder.environment().put("DB_PASSWORD", "integration-test");
        builder.environment().put("TIMECLOCK_MOCK_SCENARIO", scenario);
        builder.redirectErrorStream(true);
        daemon = builder.start();
        daemonReader = new Thread(() -> {
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(daemon.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = reader.readLine()) != null) DAEMON_CONSOLE.append(line).append(System.lineSeparator());
            } catch (Exception ignored) {
                // Process teardown closes the stream.
            }
        }, "terminal-sync-process-reader");
        daemonReader.start();
    }

    private void stopDaemon() throws InterruptedException {
        if (daemon == null) return;
        assertTrue(daemon.destroyForcibly().waitFor(2, TimeUnit.SECONDS), "daemon process did not stop after test teardown");
        if (daemonReader != null) daemonReader.join(2_000);
        daemon = null;
        daemonReader = null;
    }

    private void assertProcessContract(JsonNode expected) {
        String output = daemonConsole();
        expected.get("consoleContains").forEach(value -> assertContains(output, value.asText()));
        if (expected.has("consoleMustNotContain")) expected.get("consoleMustNotContain").forEach(value -> assertFalse(output.contains(value.asText()), value.asText()));
        assertTrue(daemon.isAlive(), "no CLI exit is allowed during the observation window");
    }

    private String daemonConsole() {
        return DAEMON_CONSOLE.toString();
    }

    private static JsonNode fixture(String relative) throws Exception {
        return MockOracleDriver.fixture(relative);
    }

    private static long selectCalls() {
        return MockOracleDriver.countCallsContaining("select:");
    }

    private static String productionSources() throws Exception {
        StringBuilder result = new StringBuilder();
        try (var paths = Files.walk(Path.of("src/main"))) {
            for (Path path : paths.filter(Files::isRegularFile).toList()) result.append(Files.readString(path));
        }
        return result.toString();
    }

    private static String url(String value) {
        return URLEncoder.encode(value, StandardCharsets.UTF_8);
    }

    private static String console() {
        return CONSOLE.toString(StandardCharsets.UTF_8);
    }

    private void await(BooleanCheck check, long timeoutMs, String description) throws Exception {
        long end = System.currentTimeMillis() + timeoutMs;
        while (System.currentTimeMillis() < end) {
            if (check.get()) return;
            Thread.sleep(25);
        }
        fail("Timed out waiting for " + description + "; daemon console=" + daemonConsole() + "; application console=" + console());
    }

    private static List<String> fieldNames(JsonNode object) {
        List<String> fields = new ArrayList<>();
        Iterator<Map.Entry<String, JsonNode>> iterator = object.fields();
        iterator.forEachRemaining(field -> fields.add(field.getKey()));
        return fields;
    }

    private static void containsAll(String actual, String... values) {
        for (String value : values) assertContains(actual, value);
    }

    private static void notContains(String actual, String... values) {
        for (String value : values) assertFalse(actual.contains(value), "unexpected " + value);
    }

    private static void assertContains(String actual, String expected) {
        assertTrue(actual.contains(expected), "Expected to contain '" + expected + "' in: " + actual);
    }

    @FunctionalInterface
    private interface BooleanCheck {
        boolean get() throws Exception;
    }

    private record HttpResult(int status, String contentType, String body) {
        private JsonNode json() throws Exception {
            return JSON.readTree(body);
        }
    }
}
