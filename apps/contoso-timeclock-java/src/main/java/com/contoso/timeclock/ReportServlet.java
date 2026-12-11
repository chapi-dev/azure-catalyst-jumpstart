package com.contoso.timeclock;

import java.io.IOException;
import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.servlet.http.HttpServlet;
import javax.servlet.http.HttpServletRequest;
import javax.servlet.http.HttpServletResponse;

/**
 * GET /api/units           organisation tree (Oracle CONNECT BY)
 * GET /api/alerts?days=7   recent working-time compliance alerts
 */
public class ReportServlet extends HttpServlet {
    @Override
    protected void doGet(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        try (Connection c = Db.open()) {
            if (req.getServletPath().endsWith("/units")) {
                Json.write(resp, units(c));
            } else {
                int days = req.getParameter("days") == null ? 7 : Integer.parseInt(req.getParameter("days"));
                Json.write(resp, alerts(c, days));
            }
        } catch (Exception e) {
            Json.error(resp, 500, e.getMessage());
        }
    }

    private List<Map<String, Object>> units(Connection c) throws Exception {
        List<Map<String, Object>> rows = new ArrayList<Map<String, Object>>();
        String sql = "SELECT code, LPAD(' ', 2 * (LEVEL - 1)) || name, LEVEL, SYS_CONNECT_BY_PATH(code, '/'), "
                   + "(SELECT COUNT(*) FROM employees e WHERE e.unit_id = o.unit_id) "
                   + "FROM org_units o START WITH parent_id IS NULL "
                   + "CONNECT BY PRIOR unit_id = parent_id ORDER SIBLINGS BY name";
        try (Statement st = c.createStatement(); ResultSet rs = st.executeQuery(sql)) {
            while (rs.next()) {
                Map<String, Object> r = new LinkedHashMap<String, Object>();
                r.put("code", rs.getString(1));
                r.put("label", rs.getString(2));
                r.put("level", rs.getInt(3));
                r.put("path", rs.getString(4));
                r.put("staff", rs.getInt(5));
                rows.add(r);
            }
        }
        return rows;
    }

    private List<Map<String, Object>> alerts(Connection c, int days) throws Exception {
        List<Map<String, Object>> rows = new ArrayList<Map<String, Object>>();
        try (PreparedStatement ps = c.prepareStatement(
                "SELECT * FROM (SELECT TO_CHAR(a.alert_date, 'YYYY-MM-DD'), a.employee_no, e.first_name || ' ' || e.last_name, "
              + "u.code, a.rule_code, a.detail FROM compliance_alerts a "
              + "JOIN employees e ON e.employee_no = a.employee_no JOIN org_units u ON u.unit_id = e.unit_id "
              + "WHERE a.alert_date >= TRUNC(SYSDATE) - ? ORDER BY a.alert_date DESC, a.employee_no) WHERE ROWNUM <= 200")) {
            ps.setInt(1, days);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    Map<String, Object> r = new LinkedHashMap<String, Object>();
                    r.put("date", rs.getString(1));
                    r.put("employee", rs.getString(2));
                    r.put("name", rs.getString(3));
                    r.put("unit", rs.getString(4));
                    r.put("rule", rs.getString(5));
                    r.put("detail", rs.getString(6));
                    rows.add(r);
                }
            }
        }
        return rows;
    }
}
