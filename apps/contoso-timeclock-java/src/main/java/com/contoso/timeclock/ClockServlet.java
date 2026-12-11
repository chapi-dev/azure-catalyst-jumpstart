package com.contoso.timeclock;

import java.io.IOException;
import java.sql.CallableStatement;
import java.sql.Connection;
import java.sql.SQLException;
import java.sql.Types;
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
             CallableStatement cs = c.prepareCall("{call pkg_timeclock.clock(?, ?, ?)}")) {
            cs.setString(1, emp);
            cs.setString(2, terminal);
            cs.setString(3, type);
            cs.execute();
            body.put("status", "RECORDED");
            body.put("employee", emp);
            body.put("type", type);
            LOG.info("Clock " + type + " " + emp + " at " + terminal);
        } catch (SQLException e) {
            // ORA-20002 = invalid IN/OUT sequence (raised by the PL/SQL package).
            resp.setStatus(e.getErrorCode() == 20002 ? 409 : 500);
            body.put("status", "REJECTED");
            body.put("error", e.getMessage());
        }
        Json.write(resp, body);
    }

    private void simulate(HttpServletResponse resp) throws IOException {
        try (Connection c = Db.open();
             CallableStatement cs = c.prepareCall("{? = call pkg_timeclock.simulate_terminals}")) {
            cs.registerOutParameter(1, Types.NUMERIC);
            cs.execute();
            Map<String, Object> body = new LinkedHashMap<String, Object>();
            body.put("events", cs.getInt(1));
            LOG.info("Terminal simulator recorded " + cs.getInt(1) + " events");
            Json.write(resp, body);
        } catch (SQLException e) {
            Json.error(resp, 500, e.getMessage());
        }
    }
}
