namespace ContosoRostering.Web;

public sealed class AssignmentDatabaseException(string message) : Exception(message);

public readonly record struct AssignmentSqlError(int Number, byte Severity, byte State, string? Procedure, string Message);

public static class AssignmentSqlErrors
{
    public const string GenericMessage = "The shift could not be assigned. Check the assignment details and try again.";
    public const string UnknownEmployeeOrDepartment = "Unknown employee or department. Check the employee number and department.";
    public const string ApprovedLeave = "The employee has approved leave on that date.";
    public const string ExistingShift = "The employee already has a shift on that date.";

    public static string SafeMessage(IReadOnlyList<AssignmentSqlError> errors, string employee, string department)
    {
        if (errors.Count != 1) return GenericMessage;
        var error = errors[0];
        if (error.Number != 50000 || error.Severity != 16 || error.State != 1 ||
            !(string.Equals(error.Procedure, "usp_AssignShift", StringComparison.OrdinalIgnoreCase) ||
              string.Equals(error.Procedure, "dbo.usp_AssignShift", StringComparison.OrdinalIgnoreCase)))
            return GenericMessage;

        // The stored procedure declares these parameters as varchar(10) and varchar(5).
        var sqlEmployee = employee[..Math.Min(employee.Length, 10)];
        var sqlDepartment = department[..Math.Min(department.Length, 5)];
        if (error.Message == $"Unknown employee or department ({sqlEmployee} / {sqlDepartment})") return UnknownEmployeeOrDepartment;
        if (error.Message == $"{sqlEmployee} has approved leave on that date") return ApprovedLeave;
        if (error.Message == $"{sqlEmployee} already has a shift on that date") return ExistingShift;
        return GenericMessage;
    }
}
