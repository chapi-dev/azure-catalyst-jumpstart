package com.contoso.timeclock;

import java.io.IOException;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.servlet.http.HttpServlet;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;

import org.apache.logging.log4j.LogManager;
import org.apache.logging.log4j.Logger;

/**
 * GET /api/attendance?employee=EMP-1001
 * Hours worked this week, last 14 days and open compliance alerts for one employee.
 * Called by the Contoso Rostering web app (WEB01) on the staff profile page.
 */
public class AttendanceServlet extends HttpServlet {
    private static final Logger LOG = LogManager.getLogger(AttendanceServlet.class);

    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        String emp = req.getParameter("employee");
        if (emp == null || emp.isEmpty()) {
            Json.error(resp, 400, "employee is required");
            return;
        }
        Map<String, Object> body = new LinkedHashMap<String, Object>();
        try (Connection c = Db.open()) {
            try (PreparedStatement ps = c.prepareStatement(
                    "SELECT e.first_name || ' ' || e.last_name, "
                  + "CASE e.role WHEN 'NURSE' THEN 'Nurse' WHEN 'DOCTOR' THEN 'Doctor' ELSE e.role END, "
                  + "u.name, e.contract_hours_week, "
                  + "ROUND(timeclock.\"pkg_timeclock$week_minutes\"(e.employee_no, timeclock.app_now()::timestamp) / 60, 1), "
                  + "CASE (SELECT event_type FROM timeclock.ce WHERE employee_no = e.employee_no "
                  + "      ORDER BY event_time DESC LIMIT 1) WHEN 'IN' THEN 'ON_SHIFT' ELSE 'OFF_SHIFT' END "
                  + "FROM timeclock.employees e JOIN timeclock.org_units u ON u.unit_id = e.unit_id "
                  + "WHERE e.employee_no = ?")) {
                ps.setString(1, emp);
                try (ResultSet rs = ps.executeQuery()) {
                    if (!rs.next()) {
                        Json.error(resp, 404, "unknown employee " + emp);
                        return;
                    }
                    body.put("employee", emp);
                    body.put("name", rs.getString(1));
                    body.put("role", rs.getString(2));
                    body.put("unit", rs.getString(3));
                    body.put("contractHoursWeek", rs.getDouble(4));
                    body.put("hoursThisWeek", rs.getDouble(5));
                    body.put("status", rs.getString(6) == null ? "OFF_SHIFT" : rs.getString(6));
                }
            }
            List<Map<String, Object>> days = new ArrayList<Map<String, Object>>();
            try (PreparedStatement ps = c.prepareStatement(
                    "SELECT TO_CHAR(work_date, 'YYYY-MM-DD'), minutes_worked, night_minutes, overtime_minutes, incomplete_flag "
                  + "FROM timeclock.worked_days WHERE employee_no = ? "
                  + "AND work_date >= date_trunc('day', timeclock.app_now()) - INTERVAL '14 days' "
                  + "ORDER BY work_date DESC")) {
                ps.setString(1, emp);
                try (ResultSet rs = ps.executeQuery()) {
                    while (rs.next()) {
                        Map<String, Object> d = new LinkedHashMap<String, Object>();
                        d.put("date", rs.getString(1));
                        d.put("minutes", rs.getInt(2));
                        d.put("nightMinutes", rs.getInt(3));
                        d.put("overtimeMinutes", rs.getInt(4));
                        d.put("incomplete", "Y".equals(rs.getString(5)));
                        days.add(d);
                    }
                }
            }
            body.put("last14Days", days);
            List<Map<String, Object>> alerts = new ArrayList<Map<String, Object>>();
            try (PreparedStatement ps = c.prepareStatement(
                    "SELECT TO_CHAR(alert_date, 'YYYY-MM-DD'), rule_code, detail FROM timeclock.compliance_alerts "
                  + "WHERE employee_no = ? "
                  + "AND alert_date >= date_trunc('day', timeclock.app_now()) - INTERVAL '30 days' "
                  + "ORDER BY alert_date DESC")) {
                ps.setString(1, emp);
                try (ResultSet rs = ps.executeQuery()) {
                    while (rs.next()) {
                        Map<String, Object> a = new LinkedHashMap<String, Object>();
                        a.put("date", rs.getString(1));
                        a.put("rule", rs.getString(2));
                        a.put("detail", rs.getString(3));
                        alerts.add(a);
                    }
                }
            }
            body.put("alerts", alerts);
            Json.write(resp, body);
        } catch (Exception e) {
            if (Db.isDependencyUnavailable(e)) {
                LOG.error("attendance lookup failed for " + emp + ": " + Db.errorMessage(e));
            } else {
                LOG.error("attendance lookup failed for " + emp, e);
            }
            Json.error(resp, 500, Db.errorMessage(e));
        }
    }
}
