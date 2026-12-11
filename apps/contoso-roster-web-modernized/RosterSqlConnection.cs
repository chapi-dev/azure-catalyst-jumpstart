using Microsoft.Data.SqlClient;

namespace ContosoRostering.Web;

public static class RosterSqlConnection
{
    public static SqlConnection Create(IConfiguration configuration)
    {
        var connectionString = configuration.GetConnectionString("ContosoRoster");
        if (string.IsNullOrWhiteSpace(connectionString))
            throw new InvalidOperationException("ConnectionStrings:ContosoRoster must be configured.");

        try
        {
            return new SqlConnection(connectionString);
        }
        catch (ArgumentException)
        {
            throw new InvalidOperationException("ConnectionStrings:ContosoRoster is invalid.");
        }
    }
}
