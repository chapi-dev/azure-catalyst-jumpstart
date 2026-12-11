<%@ page contentType="text/html;charset=UTF-8" pageEncoding="UTF-8" import="java.sql.*,com.contoso.timeclock.Db" %>
<%-- Classic JSP with scriptlets and SQL in the view: a modernization target on purpose. --%>
<!DOCTYPE html>
<html>
<head>
  <title>Contoso TimeClock</title>
  <style>
    body { font-family: Verdana, Arial, sans-serif; font-size: 12px; margin: 0; background: #f2f2f2; }
    .bar { background: #00594f; color: #fff; padding: 10px 20px; }
    .bar h1 { display: inline; font-size: 18px; } .bar span { margin-left: 15px; color: #cde; }
    .content { padding: 15px 20px; }
    table { border-collapse: collapse; background: #fff; margin-bottom: 20px; }
    th, td { border: 1px solid #aaa; padding: 3px 8px; } th { background: #dde; }
    .REST_11H { color: #b00; font-weight: bold; } .MAX_48H { color: #c60; font-weight: bold; } .MISSING_OUT { color: #666; }
    .foot { color: #777; font-size: 11px; }
  </style>
</head>
<body>
<div class="bar"><h1>Contoso General Hospital &middot; TimeClock</h1><span>Time &amp; attendance v2.3 (2013)</span></div>
<div class="content">
<p>API: <a href="api/health">health</a> | <a href="api/units">units</a> | <a href="api/alerts?days=7">alerts</a> |
   <a href="api/attendance?employee=EMP-1019">attendance EMP-1019</a> |
   <a href="api/compliance?employee=EMP-1019&amp;date=<%= new java.text.SimpleDateFormat("yyyy-MM-dd").format(new java.util.Date()) %>&amp;shift=M">compliance check</a></p>
<%
  Connection c = null;
  try {
      c = Db.open();
      Statement st = c.createStatement();
      ResultSet rs = st.executeQuery(
          "SELECT u.code, u.name, (SELECT COUNT(*) FROM timeclock.employees e WHERE e.unit_id = u.unit_id), "
        + "(SELECT COUNT(*) FROM timeclock.employees e WHERE e.unit_id = u.unit_id "
        + " AND (SELECT event_type FROM timeclock.ce x WHERE x.employee_no = e.employee_no "
        + "      ORDER BY event_time DESC LIMIT 1) = 'IN') "
        + "FROM timeclock.org_units u WHERE u.unit_type = 'DEPARTMENT' ORDER BY u.code");
%>
<h3>Staff on shift now</h3>
<table><tr><th>Department</th><th>Name</th><th>Staff</th><th>Clocked in</th></tr>
<%    while (rs.next()) { %>
  <tr><td><%= rs.getString(1) %></td><td><%= rs.getString(2) %></td><td><%= rs.getInt(3) %></td><td><b><%= rs.getInt(4) %></b></td></tr>
<%    }
      rs.close();
      rs = st.executeQuery("SELECT unit_code, TO_CHAR(week_start, 'YYYY-MM-DD'), staff, hours, overtime_hours, night_hours "
                         + "FROM timeclock.mv_hours_by_unit "
                         + "WHERE week_start >= date_trunc('week', timeclock.app_now()) - INTERVAL '21 days' "
                         + "ORDER BY week_start DESC, unit_code");
%>
</table>
<h3>Hours by department (last 4 weeks)</h3>
<table><tr><th>Dept</th><th>Week</th><th>Staff</th><th>Hours</th><th>Overtime</th><th>Night</th></tr>
<%    while (rs.next()) { %>
  <tr><td><%= rs.getString(1) %></td><td><%= rs.getString(2) %></td><td><%= rs.getInt(3) %></td>
      <td><%= rs.getInt(4) %></td><td><%= rs.getInt(5) %></td><td><%= rs.getInt(6) %></td></tr>
<%    }
      rs.close();
      rs = st.executeQuery("SELECT TO_CHAR(a.alert_date, 'YYYY-MM-DD'), a.employee_no, e.first_name || ' ' || e.last_name, "
                         + "a.rule_code, a.detail FROM timeclock.compliance_alerts a "
                         + "JOIN timeclock.employees e ON e.employee_no = a.employee_no "
                         + "ORDER BY a.alert_date DESC LIMIT 15");
%>
</table>
<h3>Latest working-time alerts</h3>
<table><tr><th>Date</th><th>Employee</th><th>Name</th><th>Rule</th><th>Detail</th></tr>
<%    while (rs.next()) { %>
  <tr><td><%= rs.getString(1) %></td><td><%= rs.getString(2) %></td><td><%= rs.getString(3) %></td>
      <td class="<%= rs.getString(4) %>"><%= rs.getString(4) %></td><td><%= rs.getString(5) %></td></tr>
<%    }
      rs.close(); st.close();
  } catch (Exception e) {
      out.println("<p style='color:red'>Database error: " + Db.errorMessage(e) + "</p>");
  } finally {
      if (c != null) { try { c.close(); } catch (SQLException ignored) { } }
  }
%>
</table>
<p class="foot">Server: <%= java.net.InetAddress.getLocalHost().getHostName() %> | Java <%= System.getProperty("java.version") %> |
   <%= application.getServerInfo() %></p>
</div>
</body>
</html>
