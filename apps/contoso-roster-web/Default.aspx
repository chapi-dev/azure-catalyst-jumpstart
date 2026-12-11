<%@ Page Language="C#" MasterPageFile="~/Site.master" Title="Weekly roster" %>
<%@ Import Namespace="System.Data" %>
<script runat="server">
    protected DateTime WeekStart;
    protected string Dept;

    protected void Page_Load(object sender, EventArgs e)
    {
        DateTime w;
        WeekStart = RosterRepository.MondayOf(DateTime.TryParse(Request.QueryString["week"], out w) ? w : DateTime.Today);
        Dept = string.IsNullOrEmpty(Request.QueryString["dept"]) ? "ED" : Request.QueryString["dept"];

        DataTable stats = RosterRepository.GetStats();
        DataRow s = stats.Rows[0];
        litStaff.Text = s["Staff"].ToString();
        litToday.Text = s["ShiftsToday"].ToString();
        litLeave.Text = s["LeaveRequests"].ToString();
        litArchived.Text = string.Format("{0:N0}", s["Archived"]);
        litSql.Text = Server.HtmlEncode(Convert.ToString(s["SqlVersion"]).Split('\n')[0]);

        if (!IsPostBack)
        {
            ddlDept.DataSource = RosterRepository.GetDepartments();
            ddlDept.DataTextField = "Name";
            ddlDept.DataValueField = "Code";
            ddlDept.DataBind();
            ddlDept.SelectedValue = Dept;
        }
        lnkPrev.NavigateUrl = string.Format("Default.aspx?dept={0}&week={1:yyyy-MM-dd}", Dept, WeekStart.AddDays(-7));
        lnkNext.NavigateUrl = string.Format("Default.aspx?dept={0}&week={1:yyyy-MM-dd}", Dept, WeekStart.AddDays(7));
        litWeek.Text = string.Format("{0:dd MMM yyyy} - {1:dd MMM yyyy}", WeekStart, WeekStart.AddDays(6));

        rptRoster.DataSource = RosterRepository.GetWeeklyRoster(Dept, WeekStart);
        rptRoster.DataBind();
    }

    protected void ddlDept_Changed(object sender, EventArgs e)
    {
        Response.Redirect(string.Format("Default.aspx?dept={0}&week={1:yyyy-MM-dd}", ddlDept.SelectedValue, WeekStart));
    }

    protected string Cell(object code)
    {
        string c = code == DBNull.Value ? "" : code.ToString();
        return string.Format("<td class=\"shift shift-{0}\">{1}</td>", c == "" ? "off" : c, c == "" ? "&middot;" : c);
    }

    protected string DayHeader(int i)
    {
        DateTime d = WeekStart.AddDays(i);
        return string.Format("<th class=\"{2}\">{0:ddd}<br/>{0:dd/MM}</th>", d, i, d == DateTime.Today ? "today" : "");
    }
</script>
<asp:Content ContentPlaceHolderID="Main" runat="server">
    <div class="stats">
        <div><b><asp:Literal ID="litStaff" runat="server" /></b> active staff</div>
        <div><b><asp:Literal ID="litToday" runat="server" /></b> shifts today</div>
        <div><b><asp:Literal ID="litLeave" runat="server" /></b> leave requests</div>
        <div><b><asp:Literal ID="litArchived" runat="server" /></b> archived shifts</div>
    </div>
    <div class="toolbar">
        Department: <asp:DropDownList ID="ddlDept" runat="server" AutoPostBack="true" OnSelectedIndexChanged="ddlDept_Changed" />
        <asp:HyperLink ID="lnkPrev" runat="server" Text="&laquo; previous week" />
        <b><asp:Literal ID="litWeek" runat="server" /></b>
        <asp:HyperLink ID="lnkNext" runat="server" Text="next week &raquo;" />
    </div>
    <table class="roster">
        <tr><th>Employee</th><th>Name</th><th>Role</th>
            <%= DayHeader(0) %><%= DayHeader(1) %><%= DayHeader(2) %><%= DayHeader(3) %><%= DayHeader(4) %><%= DayHeader(5) %><%= DayHeader(6) %>
            <th>Hours</th></tr>
        <asp:Repeater ID="rptRoster" runat="server">
            <ItemTemplate>
                <tr>
                    <td><a href="Staff.aspx?emp=<%# Eval("EmployeeNo") %>"><%# Eval("EmployeeNo") %></a></td>
                    <td><%# Eval("FullName") %></td>
                    <td><%# Eval("Role") %></td>
                    <%# Cell(Eval("D1")) %><%# Cell(Eval("D2")) %><%# Cell(Eval("D3")) %><%# Cell(Eval("D4")) %><%# Cell(Eval("D5")) %><%# Cell(Eval("D6")) %><%# Cell(Eval("D7")) %>
                    <td class="num"><%# Eval("WeekHours", "{0:0.#}") %></td>
                </tr>
            </ItemTemplate>
        </asp:Repeater>
    </table>
    <p class="legend"><span class="shift shift-M">M</span> Morning 07-15 <span class="shift shift-E">E</span> Evening 15-23
       <span class="shift shift-N">N</span> Night 23-07</p>
    <p class="muted">Database: <asp:Literal ID="litSql" runat="server" /></p>
</asp:Content>
