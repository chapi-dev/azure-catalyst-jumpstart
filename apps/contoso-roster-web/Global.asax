<%@ Application Language="C#" %>
<script runat="server">
    void Application_Start(object sender, EventArgs e)
    {
        FileLogger.Write("INFO", "Contoso Rostering started on " + Environment.MachineName);
    }

    void Application_Error(object sender, EventArgs e)
    {
        Exception ex = Server.GetLastError();
        FileLogger.Write("ERROR", ex == null ? "unknown" : ex.ToString());
    }
</script>
