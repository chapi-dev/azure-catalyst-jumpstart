using System.Text.Json;
using Microsoft.Data.SqlClient;

namespace ContosoRostering.Web;

// Exception messages can contain arbitrary secrets, so only known-safe messages are emitted.
public sealed class SafeConsoleLoggerProvider(IHttpContextAccessor? httpContextAccessor = null) : ILoggerProvider
{
    private static readonly HashSet<string> SafeMessages = new(StringComparer.Ordinal)
    {
        "ConnectionStrings:ContosoRoster must be configured.",
        "ConnectionStrings:ContosoRoster is invalid.",
        "TimeClockApiBase must be configured.",
        "DataProtection:KeyRingPath must identify an existing shared key-ring directory outside Development.",
        "DataProtection:KeyRingPath must identify an existing absolute directory.",
        "DataProtection:KeyRingPath must be readable and writable.",
        AssignmentSqlErrors.GenericMessage,
        AssignmentSqlErrors.UnknownEmployeeOrDepartment,
        AssignmentSqlErrors.ApprovedLeave,
        AssignmentSqlErrors.ExistingShift,
        "The operation was canceled.",
        "Object reference not set to an instance of an object.",
        "Index was outside the bounds of the array.",
        "Data Protection could not initialize the configured key ring."
    };
    private static readonly object OutputLock = new();
    private static bool SafeRequestId(string? value) => value is { Length: > 0 and <= 128 } &&
        value.All(c => char.IsAsciiLetterOrDigit(c) || c is ':' or '-' or '_');

    private static string SqlClassification(int number) => number switch
    {
        -2 => "timeout",
        1205 => "deadlock",
        18456 => "login-failed",
        4060 => "database-unavailable",
        2601 or 2627 => "duplicate-key",
        547 => "constraint-violation",
        _ => "other"
    };

    private static Dictionary<string, object?> ExceptionDetail(Exception exception)
    {
        var message = "[message withheld]";
        if (exception is not SqlException)
        {
            try
            {
                var candidate = exception.Message;
                if (SafeMessages.Contains(candidate)) message = candidate;
            }
            catch (Exception) { }
        }
        var detail = new Dictionary<string, object?> { ["Type"] = exception.GetType().FullName, ["Message"] = message };
        if (exception is SqlException sql)
        {
            var errors = new List<object>();
            for (var i = 0; i < Math.Min(sql.Errors.Count, 8); i++)
            {
                var error = sql.Errors[i];
                errors.Add(new { Number = error.Number, Severity = error.Class, Classification = SqlClassification(error.Number) });
            }
            detail["SqlErrors"] = errors;
            detail["SqlErrorsTruncated"] = sql.Errors.Count > errors.Count;
        }
        return detail;
    }

    // Only reviewed templates and bounded primitive fields may cross the provider boundary.
    private static (string Message, Dictionary<string, object?>? State) ApplicationEvent<TState>(
        string category, TState state, IHttpContextAccessor? accessor)
    {
        if (state is not IReadOnlyList<KeyValuePair<string, object?>> fields || fields.Count > 8)
            return ("Application log event", null);
        object? Get(string name) => fields.FirstOrDefault(pair => pair.Key == name).Value;
        var template = Get("{OriginalFormat}") as string;
        if (category == "AppHost" && template == "Contoso Rostering started")
            return ("Contoso Rostering started", null);
        if (category == "ContosoRostering.Web.TimeClockClient" &&
            template is "TimeClock attendance request unavailable" or "TimeClock compliance check unavailable")
            return (template, null);
        if (category == "ContosoRostering.Web.AssignmentService" &&
            template == "Shift assignment {AssignmentId} completed with compliance {Compliance} and override {Override}" &&
            Get("AssignmentId") is int id && Get("Override") is bool over &&
            Get("Compliance") is string compliance && compliance is "OK" or "REST_11H" or "MAX_48H" or "unknown" or "other")
            return ($"Shift assignment {id} completed with compliance {compliance} and override {over}",
                new() { ["AssignmentId"] = id, ["Compliance"] = compliance, ["Override"] = over });
        if (category == "ContosoRostering.Web.Pages.ErrorModel" &&
            template == "Unhandled request failure; request ID {RequestId}" &&
            Get("RequestId") is string requestId && SafeRequestId(requestId) &&
            accessor?.HttpContext?.TraceIdentifier == requestId)
            return ($"Unhandled request failure; request ID {requestId}", new() { ["RequestId"] = requestId });
        return ("Application log event", null);
    }

    public ILogger CreateLogger(string categoryName) => new SafeLogger(categoryName, httpContextAccessor);
    public void Dispose() { }

    private sealed class SafeLogger(string category, IHttpContextAccessor? httpContextAccessor) : ILogger
    {
        public IDisposable? BeginScope<TState>(TState state) where TState : notnull => null;
        public bool IsEnabled(LogLevel logLevel) => logLevel != LogLevel.None;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state,
            Exception? exception, Func<TState, Exception?, string> formatter)
        {
            if (!IsEnabled(logLevel)) return;
            var diagnostics = category == "Microsoft.AspNetCore.Diagnostics" ||
                category.StartsWith("Microsoft.AspNetCore.Diagnostics.", StringComparison.Ordinal);
            var safeCategory = category is "AppHost" or "ContosoRostering.Web.AssignmentService" or
                "ContosoRostering.Web.TimeClockClient" or "ContosoRostering.Web.RosterRepository" or
                "ContosoRostering.Web.Pages.ErrorModel" or "Microsoft.AspNetCore.Diagnostics.ExceptionHandlerMiddleware"
                ? category : diagnostics ? "Microsoft.AspNetCore.Diagnostics" : "Application";
            var record = new Dictionary<string, object?>
            {
                ["LogLevel"] = logLevel.ToString(),
                ["Category"] = safeCategory,
                ["EventId"] = eventId.Id
            };
            if (exception is not null)
            {
                var details = new List<object>();
                for (var current = exception; current is not null && details.Count < 8; current = current.InnerException)
                    details.Add(ExceptionDetail(current));
                record["Message"] = diagnostics ? "Unhandled exception" : "Exception logged";
                record["ExceptionDetails"] = details;
                if (httpContextAccessor?.HttpContext is { } context && SafeRequestId(context.TraceIdentifier))
                    record["RequestId"] = context.TraceIdentifier;
            }
            else if (diagnostics)
                record["Message"] = "ASP.NET Core diagnostic event";
            else
            {
                try
                {
                    var (message, safeState) = ApplicationEvent(category, state, httpContextAccessor);
                    record["Message"] = message;
                    if (safeState is not null) record["State"] = safeState;
                }
                catch (Exception) { record["Message"] = "Application log event"; }
            }
            lock (OutputLock) Console.WriteLine(JsonSerializer.Serialize(record));
        }
    }
}
