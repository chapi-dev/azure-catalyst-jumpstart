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
 * GET /api/units           organisation tree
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
            Json.error(resp, 500, Db.errorMessage(e));
        }
    }

    private List<Map<String, Object>> units(Connection c) throws Exception {
        List<Map<String, Object>> rows = new ArrayList<Map<String, Object>>();
        String sql = "WITH RECURSIVE unit_tree AS ("
                   + " SELECT unit_id, parent_id, code, name, 1 AS unit_level,"
                   + "        '/' || code AS unit_path, ARRAY[name]::text[] AS sort_path,"
                   + "        ARRAY[unit_id] AS ancestor_ids"
                   + " FROM timeclock.org_units WHERE parent_id IS NULL"
                   + " UNION ALL"
                   + " SELECT child.unit_id, child.parent_id, child.code, child.name, parent.unit_level + 1,"
                   + "        parent.unit_path || '/' || child.code, parent.sort_path || child.name,"
                   + "        parent.ancestor_ids || child.unit_id"
                   + " FROM timeclock.org_units child JOIN unit_tree parent ON parent.unit_id = child.parent_id"
                   + ") SELECT code, repeat(' ', 2 * (unit_level - 1)) || name, unit_level, unit_path,"
                   + " (SELECT COUNT(*) FROM timeclock.employees e"
                   + "  JOIN unit_tree employee_unit ON employee_unit.unit_id = e.unit_id"
                   + "  WHERE unit_tree.unit_id = ANY(employee_unit.ancestor_ids))"
                   + " FROM unit_tree ORDER BY sort_path";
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
                "SELECT TO_CHAR(a.alert_date, 'YYYY-MM-DD'), a.employee_no, e.first_name || ' ' || e.last_name, "
              + "u.code, a.rule_code, a.detail FROM timeclock.compliance_alerts a "
              + "JOIN timeclock.employees e ON e.employee_no = a.employee_no "
              + "JOIN timeclock.org_units u ON u.unit_id = e.unit_id "
              + "WHERE a.alert_date >= date_trunc('day', timeclock.app_now()) - (? * INTERVAL '1 day') "
              + "ORDER BY a.alert_date DESC, a.employee_no LIMIT 200")) {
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
