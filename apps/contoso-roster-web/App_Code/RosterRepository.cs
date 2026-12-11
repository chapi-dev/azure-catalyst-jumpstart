using System;
using System.Configuration;
using System.Data;
using System.Data.SqlClient;

/// <summary>
/// Data access straight to SQL Server stored procedures (ADO.NET DataSets, no ORM).
/// </summary>
public static class RosterRepository
{
    private static string ConnectionString
    {
        get { return ConfigurationManager.ConnectionStrings["ContosoRoster"].ConnectionString; }
    }

    private static DataSet Exec(string sql, CommandType type, params SqlParameter[] parameters)
    {
        using (SqlConnection conn = new SqlConnection(ConnectionString))
        using (SqlCommand cmd = new SqlCommand(sql, conn))
        {
            cmd.CommandType = type;
            cmd.Parameters.AddRange(parameters);
            DataSet ds = new DataSet();
            new SqlDataAdapter(cmd).Fill(ds);
            return ds;
        }
    }

    public static DataTable GetDepartments()
    {
        return Exec("SELECT Code, Name FROM dbo.Departments ORDER BY SortOrder", CommandType.Text).Tables[0];
    }

    public static DataTable GetWeeklyRoster(string departmentCode, DateTime weekStart)
    {
        return Exec("dbo.usp_GetWeeklyRoster", CommandType.StoredProcedure,
            new SqlParameter("@DepartmentCode", departmentCode),
            new SqlParameter("@WeekStart", weekStart.Date)).Tables[0];
    }

    public static DataTable GetCoverage(DateTime date)
    {
        return Exec("dbo.usp_GetCoverage", CommandType.StoredProcedure, new SqlParameter("@Date", date.Date)).Tables[0];
    }

    public static DataSet GetStaffProfile(string employeeNo)
    {
        return Exec("dbo.usp_GetStaffProfile", CommandType.StoredProcedure, new SqlParameter("@EmployeeNo", employeeNo));
    }

    public static DataTable GetStats()
    {
        return Exec(
            "SELECT (SELECT COUNT(*) FROM dbo.Staff WHERE IsActive = 1) AS Staff, " +
            "(SELECT COUNT(*) FROM dbo.ShiftAssignments WHERE ShiftDate = CAST(GETDATE() AS DATE)) AS ShiftsToday, " +
            "(SELECT COUNT(*) FROM dbo.LeaveRequests WHERE CAST(GETDATE() AS DATE) BETWEEN DATEADD(DAY,-30,FromDate) AND ToDate) AS LeaveRequests, " +
            "(SELECT COUNT(*) FROM ContosoRosterArchive.dbo.ArchivedAssignments) AS Archived, @@VERSION AS SqlVersion",
            CommandType.Text).Tables[0];
    }

    public static int AssignShift(string employeeNo, string departmentCode, DateTime date, string shiftCode)
    {
        using (SqlConnection conn = new SqlConnection(ConnectionString))
        using (SqlCommand cmd = new SqlCommand("dbo.usp_AssignShift", conn))
        {
            cmd.CommandType = CommandType.StoredProcedure;
            cmd.Parameters.AddWithValue("@EmployeeNo", employeeNo);
            cmd.Parameters.AddWithValue("@DepartmentCode", departmentCode);
            cmd.Parameters.AddWithValue("@ShiftDate", date.Date);
            cmd.Parameters.AddWithValue("@ShiftCode", shiftCode);
            SqlParameter id = cmd.Parameters.Add("@AssignmentId", SqlDbType.Int);
            id.Direction = ParameterDirection.Output;
            conn.Open();
            cmd.ExecuteNonQuery();
            return id.Value == DBNull.Value ? 0 : (int)id.Value;
        }
    }

    public static DateTime MondayOf(DateTime d)
    {
        int diff = ((int)d.DayOfWeek + 6) % 7;
        return d.Date.AddDays(-diff);
    }
}
