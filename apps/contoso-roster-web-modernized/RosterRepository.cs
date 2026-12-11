using System.Data;
using Microsoft.Data.SqlClient;

namespace ContosoRostering.Web;

public interface IRosterRepository
{
    DataTable GetDepartments();
    DataTable GetWeeklyRoster(string department, DateTime week);
    DataTable GetCoverage(DateTime date);
    DataSet GetStaffProfile(string employee);
    DataTable GetStats();
    int AssignShift(string employee, string department, DateTime date, string shift);
}

public sealed class RosterRepository(IConfiguration configuration, ILogger<RosterRepository>? logger = null) : IRosterRepository
{
    private SqlConnection Connection() => RosterSqlConnection.Create(configuration);

    private DataSet Exec(string sql, CommandType type, params SqlParameter[] parameters)
    {
        using var conn = Connection();
        using var cmd = new SqlCommand(sql, conn) { CommandType = type };
        cmd.Parameters.AddRange(parameters);
        var result = new DataSet();
        using var adapter = new SqlDataAdapter(cmd);
        adapter.Fill(result);
        return result;
    }

    public DataTable GetDepartments() => Exec("SELECT Code, Name FROM dbo.Departments ORDER BY SortOrder", CommandType.Text).Tables[0];
    public DataTable GetWeeklyRoster(string department, DateTime week) =>
        Exec("dbo.usp_GetWeeklyRoster", CommandType.StoredProcedure, new SqlParameter("@DepartmentCode", department),
            new SqlParameter("@WeekStart", week.Date)).Tables[0];
    public DataTable GetCoverage(DateTime date) =>
        Exec("dbo.usp_GetCoverage", CommandType.StoredProcedure, new SqlParameter("@Date", date.Date)).Tables[0];
    public DataSet GetStaffProfile(string employee) =>
        Exec("dbo.usp_GetStaffProfile", CommandType.StoredProcedure, new SqlParameter("@EmployeeNo", employee));
    public DataTable GetStats() => Exec(
        "SELECT (SELECT COUNT(*) FROM dbo.Staff WHERE IsActive = 1) AS Staff, " +
        "(SELECT COUNT(*) FROM dbo.ShiftAssignments WHERE ShiftDate = CAST(GETDATE() AS DATE)) AS ShiftsToday, " +
        "(SELECT COUNT(*) FROM dbo.LeaveRequests WHERE CAST(GETDATE() AS DATE) BETWEEN DATEADD(DAY,-30,FromDate) AND ToDate) AS LeaveRequests, " +
        "(SELECT COUNT(*) FROM ContosoRosterArchive.dbo.ArchivedAssignments) AS Archived, @@VERSION AS SqlVersion",
        CommandType.Text).Tables[0];

    public int AssignShift(string employee, string department, DateTime date, string shift)
    {
        using var conn = Connection();
        using var cmd = new SqlCommand("dbo.usp_AssignShift", conn) { CommandType = CommandType.StoredProcedure };
        cmd.Parameters.AddWithValue("@EmployeeNo", employee);
        cmd.Parameters.AddWithValue("@DepartmentCode", department);
        cmd.Parameters.AddWithValue("@ShiftDate", date.Date);
        cmd.Parameters.AddWithValue("@ShiftCode", shift);
        var id = cmd.Parameters.Add("@AssignmentId", SqlDbType.Int);
        id.Direction = ParameterDirection.Output;
        try
        {
            conn.Open();
            cmd.ExecuteNonQuery();
        }
        catch (SqlException ex)
        {
            logger?.LogError(ex, "SQL assignment failed");
            var errors = ex.Errors.Cast<SqlError>()
                .Select(error => new AssignmentSqlError(error.Number, error.Class, error.State, error.Procedure, error.Message))
                .ToArray();
            throw new AssignmentDatabaseException(AssignmentSqlErrors.SafeMessage(errors, employee, department));
        }
        return id.Value == DBNull.Value ? 0 : (int)id.Value;
    }

    public static DateTime MondayOf(DateTime date) => date.Date.AddDays(-((int)date.DayOfWeek + 6) % 7);
}
