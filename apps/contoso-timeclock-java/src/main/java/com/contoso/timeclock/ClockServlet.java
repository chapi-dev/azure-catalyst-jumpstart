package com.contoso.timeclock;

import java.io.IOException;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.LinkedHashMap;
import java.util.Map;

import javax.servlet.http.HttpServlet;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;

import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * POST /api/clock      employee=EMP-1001&terminal=T-ED&type=IN|OUT   (badge terminals)
 * POST /api/simulate   badge terminal simulator, called by cron every 5 minutes
 */
public class ClockServlet extends HttpServlet {
    private static final Logger LOG = LogManager.getLogger(ClockServlet.class);

    @Override
    protected void doPost(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        if (req.getServletPath().endsWith("/simulate")) {
            simulate(resp);
            return;
        }
        req.setCharacterEncoding("UTF-8");
        String emp = req.getParameter("employee");
        String terminal = req.getParameter("terminal");
        String type = req.getParameter("type");
        Map<String, Object> body = new LinkedHashMap<String, Object>();
        try (Connection c = Db.open();
             PreparedStatement cs = c.prepareStatement(
                     "CALL timeclock.\"pkg_timeclock$clock\"(?, ?, ?)")) {
            cs.setString(1, emp);
            cs.setString(2, terminal);
            cs.setString(3, type);
            cs.execute();
            body.put("status", "RECORDED");
            body.put("employee", emp);
            body.put("type", type);
            LOG.info("Clock " + type + " " + emp + " at " + terminal);
        } catch (SQLException e) {
            // The converted invalid-sequence contract is PostgreSQL SQLSTATE U0002.
            resp.setStatus("U0002".equals(e.getSQLState()) ? 409 : 500);
            body.put("status", "REJECTED");
            body.put("error", Db.errorMessage(e));
        }
        Json.write(resp, body);
    }

    private void simulate(HttpServletResponse resp) throws IOException {
        try (Connection c = Db.open();
             PreparedStatement ps = c.prepareStatement(
                     "SELECT timeclock.\"pkg_timeclock$simulate_terminals\"()");
             ResultSet rs = ps.executeQuery()) {
            rs.next();
            int events = rs.getInt(1);
            Map<String, Object> body = new LinkedHashMap<String, Object>();
            body.put("events", events);
            LOG.info("Terminal simulator recorded " + events + " events");
            Json.write(resp, body);
        } catch (SQLException e) {
            Json.error(resp, 500, Db.errorMessage(e));
        }
    }
}
