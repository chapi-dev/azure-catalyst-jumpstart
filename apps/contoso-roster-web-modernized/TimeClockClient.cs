using System.Net.Http.Json;

namespace ContosoRostering.Web;

public record AttendanceDay(string? Date, int Minutes, int NightMinutes, int OvertimeMinutes, bool Incomplete);
public record AttendanceAlert(string? Date, string? Rule, string? Detail);
public record Attendance(string? Status, decimal HoursThisWeek, decimal ContractHoursWeek,
    List<AttendanceDay>? Last14Days, List<AttendanceAlert>? Alerts);
public record ComplianceResponse(string? Result);

public interface ITimeClockClient
{
    Task<Attendance?> GetAttendance(string employee);
    Task<string> CheckCompliance(string employee, DateTime date, string shift);
}

public sealed class TimeClockClient(HttpClient client, IConfiguration config, ILogger<TimeClockClient> logger) : ITimeClockClient
{
    private string Url(string path) => (config["TimeClockApiBase"] ?? throw new InvalidOperationException("TimeClockApiBase must be configured.")).TrimEnd('/') + path;
    public async Task<Attendance?> GetAttendance(string employee)
    {
        try { return await client.GetFromJsonAsync<Attendance>(Url("/api/attendance?employee=" + Uri.EscapeDataString(employee))); }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException or InvalidOperationException or UriFormatException)
        {
            logger.LogWarning("TimeClock attendance request unavailable");
            return null;
        }
    }

    public async Task<string> CheckCompliance(string employee, DateTime date, string shift)
    {
        try
        {
            var result = await client.GetFromJsonAsync<ComplianceResponse>(Url($"/api/compliance?employee={Uri.EscapeDataString(employee)}&date={date:yyyy-MM-dd}&shift={Uri.EscapeDataString(shift)}"));
            return string.IsNullOrWhiteSpace(result?.Result) ? "UNKNOWN: TimeClock not reachable" : result.Result;
        }
        catch (Exception ex) when (ex is HttpRequestException or TaskCanceledException or System.Text.Json.JsonException or InvalidOperationException or UriFormatException)
        {
            logger.LogWarning("TimeClock compliance check unavailable");
            return "UNKNOWN: TimeClock not reachable";
        }
    }
}
