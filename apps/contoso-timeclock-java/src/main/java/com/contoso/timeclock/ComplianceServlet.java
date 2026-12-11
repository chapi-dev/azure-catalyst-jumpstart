package com.contoso.timeclock;

import java.io.IOException;
import java.sql.CallableStatement;
import java.sql.Connection;
import java.sql.Types;
import java.text.SimpleDateFormat;
import java.util.LinkedHashMap;
import java.util.Map;

import javax.servlet.http.HttpServlet;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;

/**
 * GET /api/compliance?employee=EMP-1001&date=2026-12-03&shift=M
 * Checks EU working-time rules (11h rest, 48h/week) before a shift is assigned.
 * Called synchronously by the Contoso Rostering web app before it writes to SQL Server.
 */
public class ComplianceServlet extends HttpServlet {
    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        String emp = req.getParameter("employee");
        String date = req.getParameter("date");
        String shift = req.getParameter("shift");
        if (emp == null || date == null || shift == null) {
            Json.error(resp, 400, "employee, date and shift are required");
            return;
        }
        try (Connection c = Db.open();
             CallableStatement cs = c.prepareCall("{? = call pkg_timeclock.can_work_shift(?, ?, ?)}")) {
            cs.registerOutParameter(1, Types.VARCHAR);
            cs.setString(2, emp);
            cs.setDate(3, new java.sql.Date(new SimpleDateFormat("yyyy-MM-dd").parse(date).getTime()));
            cs.setString(4, shift);
            cs.execute();
            String result = cs.getString(1);
            Map<String, Object> body = new LinkedHashMap<String, Object>();
            body.put("employee", emp);
            body.put("date", date);
            body.put("shift", shift);
            body.put("allowed", "OK".equals(result));
            body.put("result", result);
            Json.write(resp, body);
        } catch (Exception e) {
            Json.error(resp, 500, e.getMessage());
        }
    }
}
