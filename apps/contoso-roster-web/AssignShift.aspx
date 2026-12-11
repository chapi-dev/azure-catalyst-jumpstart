<%@ Page Language="C#" MasterPageFile="~/Site.master" Title="Assign shift" %>
<script runat="server">
    protected void Page_Load(object sender, EventArgs e)
    {
        if (!IsPostBack)
        {
            ddlDept.DataSource = RosterRepository.GetDepartments();
            ddlDept.DataTextField = "Name";
            ddlDept.DataValueField = "Code";
            ddlDept.DataBind();
            txtDate.Text = DateTime.Today.AddDays(1).ToString("yyyy-MM-dd");
        }
    }

    protected void btnAssign_Click(object sender, EventArgs e)
    {
        string emp = txtEmployee.Text.Trim().ToUpperInvariant();
        DateTime date = DateTime.Parse(txtDate.Text);
        string shift = ddlShift.SelectedValue;

        // 1. Ask the TimeClock system (Java + Oracle) whether EU working-time rules allow it.
        string compliance = TimeClockClient.CheckCompliance(emp, date, shift);
        if (compliance != "OK" && !chkOverride.Checked)
        {
            litResult.Text = "<p class='warn'>Blocked by TimeClock: " + Server.HtmlEncode(compliance) +
                             "<br/>Tick 'override' to assign anyway (will be audited).</p>";
            return;
        }
        // 2. Write the assignment to SQL Server.
        try
        {
            int id = RosterRepository.AssignShift(emp, ddlDept.SelectedValue, date, shift);
            FileLogger.Write("INFO", string.Format("Shift {0} assigned: {1} {2} {3:yyyy-MM-dd} {4} (compliance: {5})",
                id, emp, ddlDept.SelectedValue, date, shift, compliance));
            litResult.Text = string.Format("<p class='ok'>Shift #{0} assigned to <a href='Staff.aspx?emp={1}'>{1}</a>. Compliance: {2}</p>",
                id, Server.HtmlEncode(emp), Server.HtmlEncode(compliance));
        }
        catch (System.Data.SqlClient.SqlException ex)
        {
            litResult.Text = "<p class='warn'>" + Server.HtmlEncode(ex.Message) + "</p>";
        }
    }
</script>
<asp:Content ContentPlaceHolderID="Main" runat="server">
    <h2>Assign an extra shift</h2>
    <p class="muted">The rostering app validates the 11h rest / 48h week rules against the TimeClock system before saving.</p>
    <table class="form">
        <tr><td>Employee no.</td><td><asp:TextBox ID="txtEmployee" runat="server" Text="EMP-1019" Width="100" /></td></tr>
        <tr><td>Department</td><td><asp:DropDownList ID="ddlDept" runat="server" /></td></tr>
        <tr><td>Date</td><td><asp:TextBox ID="txtDate" runat="server" Width="100" /> (yyyy-MM-dd)</td></tr>
        <tr><td>Shift</td><td><asp:DropDownList ID="ddlShift" runat="server">
            <asp:ListItem Value="M" Text="Morning 07-15" />
            <asp:ListItem Value="E" Text="Evening 15-23" />
            <asp:ListItem Value="N" Text="Night 23-07" />
        </asp:DropDownList></td></tr>
        <tr><td></td><td><asp:CheckBox ID="chkOverride" runat="server" Text="Override working-time warning" /></td></tr>
        <tr><td></td><td><asp:Button ID="btnAssign" runat="server" Text="Assign shift" OnClick="btnAssign_Click" /></td></tr>
    </table>
    <asp:Literal ID="litResult" runat="server" />
</asp:Content>
