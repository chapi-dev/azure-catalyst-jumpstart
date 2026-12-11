<%@ Page Language="C#" MasterPageFile="~/Site.master" Title="Coverage" %>
<%@ Import Namespace="System.Data" %>
<script runat="server">
    protected void Page_Load(object sender, EventArgs e)
    {
        DateTime d;
        DateTime date = DateTime.TryParse(Request.QueryString["date"], out d) ? d.Date : DateTime.Today;
        litDate.Text = date.ToString("dddd dd MMMM yyyy");
        lnkPrev.NavigateUrl = "Coverage.aspx?date=" + date.AddDays(-1).ToString("yyyy-MM-dd");
        lnkNext.NavigateUrl = "Coverage.aspx?date=" + date.AddDays(1).ToString("yyyy-MM-dd");
        DataTable cov = RosterRepository.GetCoverage(date);
        int under = 0;
        foreach (DataRow r in cov.Rows) if ((string)r["CoverageStatus"] != "OK") under++;
        litUnder.Text = under.ToString();
        gridCoverage.DataSource = cov;
        gridCoverage.DataBind();
    }

    protected void gridCoverage_RowDataBound(object sender, GridViewRowEventArgs e)
    {
        if (e.Row.RowType == DataControlRowType.DataRow)
        {
            string status = DataBinder.Eval(e.Row.DataItem, "CoverageStatus").ToString();
            e.Row.CssClass = status == "OK" ? "ok" : "under";
        }
    }
</script>
<asp:Content ContentPlaceHolderID="Main" runat="server">
    <h2>Staffing coverage &middot; <asp:Literal ID="litDate" runat="server" /></h2>
    <div class="toolbar">
        <asp:HyperLink ID="lnkPrev" runat="server" Text="&laquo; previous day" />
        <asp:HyperLink ID="lnkNext" runat="server" Text="next day &raquo;" />
        &nbsp; <b><asp:Literal ID="litUnder" runat="server" /></b> understaffed shifts
    </div>
    <asp:GridView ID="gridCoverage" runat="server" AutoGenerateColumns="false" CssClass="grid" OnRowDataBound="gridCoverage_RowDataBound">
        <Columns>
            <asp:BoundField DataField="DepartmentName" HeaderText="Department" />
            <asp:BoundField DataField="ShiftName" HeaderText="Shift" />
            <asp:BoundField DataField="Doctors" HeaderText="Doctors" />
            <asp:BoundField DataField="MinDoctors" HeaderText="min" />
            <asp:BoundField DataField="Nurses" HeaderText="Nurses" />
            <asp:BoundField DataField="MinNurses" HeaderText="min" />
            <asp:BoundField DataField="Assistants" HeaderText="Assistants" />
            <asp:BoundField DataField="MinAssistants" HeaderText="min" />
            <asp:BoundField DataField="CoverageStatus" HeaderText="Status" />
        </Columns>
    </asp:GridView>
</asp:Content>
