namespace ContosoRostering.Web;

public record AssignmentResult(int? Id, string Compliance);

public sealed class AssignmentService(IRosterRepository repository, ITimeClockClient clock, ILogger<AssignmentService> logger)
{
    public async Task<AssignmentResult> Assign(string employee, string department, DateTime date, string shift, bool allowOverride)
    {
        employee = employee.Trim().ToUpperInvariant();
        var compliance = await clock.CheckCompliance(employee, date, shift);
        if (compliance != "OK" && !allowOverride) return new(null, compliance);
        var id = repository.AssignShift(employee, department, date, shift);
        var classification = compliance switch
        {
            "OK" => "OK",
            var value when value == "REST_11H" || value.StartsWith("REST_11H:", StringComparison.Ordinal) => "REST_11H",
            var value when value == "MAX_48H" || value.StartsWith("MAX_48H:", StringComparison.Ordinal) => "MAX_48H",
            "UNKNOWN: TimeClock not reachable" => "unknown",
            _ => "other"
        };
        logger.LogInformation("Shift assignment {AssignmentId} completed with compliance {Compliance} and override {Override}",
            id, classification, allowOverride);
        return new(id, compliance);
    }
}
