package com.contoso.timeclock;

import java.io.IOException;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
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
             PreparedStatement ps = c.prepareStatement(
                     "SELECT timeclock.\"pkg_timeclock$can_work_shift\"(?, ?, ?)");
             ) {
            ps.setString(1, emp);
            ps.setDate(2, new java.sql.Date(new SimpleDateFormat("yyyy-MM-dd").parse(date).getTime()));
            ps.setString(3, shift);
            String result;
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    throw new java.sql.SQLException("Compliance function returned no result");
                }
                result = rs.getString(1);
            }
            Map<String, Object> body = new LinkedHashMap<String, Object>();
            body.put("employee", emp);
            body.put("date", date);
            body.put("shift", shift);
            body.put("allowed", "OK".equals(result));
            body.put("result", result);
            Json.write(resp, body);
        } catch (Exception e) {
            Json.error(resp, 500, Db.errorMessage(e));
        }
    }
}
