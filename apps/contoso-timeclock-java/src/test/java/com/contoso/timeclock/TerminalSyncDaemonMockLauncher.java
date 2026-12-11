package com.contoso.timeclock;

/** Test-process launcher that installs only the frozen JDBC-boundary double before the real CLI entry point. */
public final class TerminalSyncDaemonMockLauncher {
    private TerminalSyncDaemonMockLauncher() { }

    public static void main(String[] args) throws Exception {
        String scenario = System.getenv("TIMECLOCK_MOCK_SCENARIO");
        if (scenario == null || scenario.isBlank()) scenario = "normal";
        MockOracleDriver.reset(scenario);
        TerminalSyncDaemon.main(new String[0]);
    }
}
