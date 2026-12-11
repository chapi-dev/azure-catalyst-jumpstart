<%@ Page Language="C#" MasterPageFile="~/Site.master" Title="Staff profile" %>
<%@ Import Namespace="System.Data" %>
<%@ Import Namespace="Newtonsoft.Json.Linq" %>
<script runat="server">
    protected void Page_Load(object sender, EventArgs e)
    {
        string emp = string.IsNullOrEmpty(Request.QueryString["emp"]) ? "EMP-1019" : Request.QueryString["emp"].ToUpperInvariant();
        DataSet ds = RosterRepository.GetStaffProfile(emp);
        if (ds.Tables[0].Rows.Count == 0) { litName.Text = "Unknown employee " + Server.HtmlEncode(emp); return; }
        DataRow s = ds.Tables[0].Rows[0];
        litName.Text = Server.HtmlEncode(string.Format("{0} {1}", s["FirstName"], s["LastName"]));
        litInfo.Text = Server.HtmlEncode(string.Format("{0} | {1} | {2} | hired {3:yyyy-MM-dd}", s["EmployeeNo"], s["Role"], s["DepartmentName"], s["HireDate"]));
        gridShifts.DataSource = ds.Tables[1];
        gridShifts.DataBind();
        gridLeave.DataSource = ds.Tables[2];
        gridLeave.DataBind();

        // Live data from the Java/Oracle TimeClock system.
        JObject att = TimeClockClient.GetAttendance(emp);
        if (att == null)
        {
            litClock.Text = "<p class='warn'>TimeClock service is not available.</p>";
            return;
        }
        litClock.Text = string.Format("<p>Status: <b>{0}</b> &middot; hours this week: <b>{1}</b> (contract {2}h)</p>",
            att["status"], att["hoursThisWeek"], att["contractHoursWeek"]);
        DataTable days = new DataTable();
        days.Columns.Add("Date"); days.Columns.Add("Hours"); days.Columns.Add("Night"); days.Columns.Add("Overtime"); days.Columns.Add("Incomplete");
        foreach (JToken d in (JArray)att["last14Days"])
            days.Rows.Add((string)d["date"], ((int)d["minutes"] / 60.0).ToString("0.0"), ((int)d["nightMinutes"] / 60.0).ToString("0.0"),
                ((int)d["overtimeMinutes"]).ToString() + " min", (bool)d["incomplete"] ? "YES" : "");
        gridDays.DataSource = days;
        gridDays.DataBind();
        DataTable alerts = new DataTable();
        alerts.Columns.Add("Date"); alerts.Columns.Add("Rule"); alerts.Columns.Add("Detail");
        foreach (JToken a in (JArray)att["alerts"]) alerts.Rows.Add((string)a["date"], (string)a["rule"], (string)a["detail"]);
        gridAlerts.DataSource = alerts;
        gridAlerts.DataBind();
    }
</script>
<asp:Content ContentPlaceHolderID="Main" runat="server">
    <h2><asp:Literal ID="litName" runat="server" /></h2>
    <p class="muted"><asp:Literal ID="litInfo" runat="server" /></p>
    <div class="cols">
        <div>
            <h3>Rota (SQL Server)</h3>
            <asp:GridView ID="gridShifts" runat="server" AutoGenerateColumns="false" CssClass="grid" EmptyDataText="No shifts">
                <Columns>
                    <asp:BoundField DataField="ShiftDate" HeaderText="Date" DataFormatString="{0:ddd dd/MM}" />
                    <asp:BoundField DataField="ShiftName" HeaderText="Shift" />
                    <asp:BoundField DataField="StartTime" HeaderText="From" />
                    <asp:BoundField DataField="EndTime" HeaderText="To" />
                    <asp:BoundField DataField="Status" HeaderText="Status" />
                </Columns>
            </asp:GridView>
            <h3>Leave</h3>
            <asp:GridView ID="gridLeave" runat="server" CssClass="grid" EmptyDataText="No upcoming leave" />
        </div>
        <div>
            <h3>Time &amp; attendance (TimeClock / Oracle)</h3>
            <asp:Literal ID="litClock" runat="server" />
            <asp:GridView ID="gridDays" runat="server" CssClass="grid" EmptyDataText="No clock data" />
            <h3>Working-time alerts (last 30 days)</h3>
            <asp:GridView ID="gridAlerts" runat="server" CssClass="grid alerts" EmptyDataText="No alerts" />
        </div>
    </div>
</asp:Content>
