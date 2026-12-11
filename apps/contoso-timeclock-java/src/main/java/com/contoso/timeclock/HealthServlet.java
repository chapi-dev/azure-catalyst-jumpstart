package com.contoso.timeclock;

import java.io.IOException;
import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.LinkedHashMap;
import java.util.Map;

import javax.servlet.http.HttpServlet;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;

/** GET /api/health - used by the lab build to check the app and its PostgreSQL connection. */
public class HealthServlet extends HttpServlet {
    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        Map<String, Object> body = new LinkedHashMap<String, Object>();
        try (Connection c = Db.open(); Statement st = c.createStatement();
             ResultSet rs = st.executeQuery(
                 "SELECT (SELECT COUNT(*) FROM timeclock.employees), "
               + "(SELECT COUNT(*) FROM timeclock.clock_events), current_database()")) {
            rs.next();
            body.put("status", "UP");
            body.put("employees", rs.getLong(1));
            body.put("clockEvents", rs.getLong(2));
            body.put("container", rs.getString(3));
            if (rs.getLong(1) == 0) {
                resp.setStatus(503);
                body.put("status", "SEEDING");
            }
        } catch (Exception e) {
            resp.setStatus(503);
            body.put("status", "DOWN");
            body.put("error", Db.errorMessage(e));
        }
        Json.write(resp, body);
    }
}
