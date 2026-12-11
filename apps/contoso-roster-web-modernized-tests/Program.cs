using System.Data;
using System.Net;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Reflection;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Hosting.Server;
using Microsoft.AspNetCore.Hosting.Server.Features;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Logging;
using ContosoRostering.Web;
using Xunit;

[assembly: CollectionBehavior(DisableTestParallelization = true)]

public class RosterTests
{
    private static void Check(bool value, string message) { if (!value) throw new Exception(message); }
    private static readonly (string SqlMessage, string SafeMessage)[] SqlConflicts = [
        ("Unknown employee or department (EMP-1 / ED)", AssignmentSqlErrors.UnknownEmployeeOrDepartment),
        ("EMP-1 has approved leave on that date", AssignmentSqlErrors.ApprovedLeave),
        ("EMP-1 already has a shift on that date", AssignmentSqlErrors.ExistingShift)
    ];
    private static AssignmentSqlError SqlError(string message) => new(50000, 16, 1, "usp_AssignShift", message);
    private const string AttendanceBody = """{"status":"ON","hoursThisWeek":10,"contractHoursWeek":40,"last14Days":[{"date":"2026-12-01","minutes":90,"nightMinutes":30,"overtimeMinutes":10,"incomplete":true}],"alerts":[{"date":"2026-12-01","rule":"REST_11H","detail":"warning"}]}""";

    [Fact]
    public async Task PagesRenderAccessibleRefreshedPresentation()
    {
        var root = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "contoso-roster-web-modernized"));
        var clock = new FakeClock {
            Attendance = JsonSerializer.Deserialize<Attendance>(AttendanceBody, new JsonSerializerOptions { PropertyNameCaseInsensitive = true })
        };
        await using var app = AppHost.Build(["--contentRoot", root, "--urls", "http://127.0.0.1:0", "--environment", "Development"], services => {
            services.RemoveAll<IRosterRepository>();
            services.AddSingleton<IRosterRepository>(new FakeRepository());
            services.RemoveAll<ITimeClockClient>();
            services.AddSingleton<ITimeClockClient>(clock);
        });
        await app.StartAsync();
        try
        {
            var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
            using var client = new HttpClient { BaseAddress = new Uri(address) };
            async Task<string> Page(string path, string? activeLabel)
            {
                var html = await client.GetStringAsync(path);
                Assert.Contains("<header", html);
                Assert.Contains("<nav", html);
                Assert.Contains("aria-label=\"Main navigation\"", html);
                Assert.Contains("href=\"#main-content\"", html);
                Assert.Contains("<main id=\"main-content\"", html);
                Assert.Single(Regex.Matches(html, @"<h1(?:\s[^>]*)?>"));
                Assert.Contains("<footer", html);
                Assert.Contains("Server:", html);
                Assert.Contains(".NET", html);
                Assert.Contains("visit", html);
                var activeLinks = Regex.Matches(html, "<a\\b[^>]*aria-current=\"page\"[^>]*>([^<]+)</a>");
                if (activeLabel is null) Assert.Empty(activeLinks);
                else Assert.Equal(activeLabel, Assert.Single(activeLinks).Groups[1].Value);
                return html;
            }

            var roster = await Page("/?dept=ED&week=2026-12-06", "Weekly roster");
            Assert.Contains("<h1>Weekly roster</h1>", roster);
            Assert.Contains("active staff", roster);
            Assert.Contains("shifts today", roster);
            Assert.Contains("leave requests", roster);
            Assert.Contains("archived shifts", roster);
            Assert.Contains("<span class=\"shift shift-M\">M</span>", roster);
            Assert.Contains("<span class=\"shift shift-E\">E</span>", roster);
            Assert.Contains("<span class=\"shift shift-N\">N</span>", roster);
            Assert.Contains("role=\"region\" aria-label=\"Weekly roster\" tabindex=\"0\"", roster);
            Assert.Contains("name=\"dept\"", roster);
            Assert.Contains("name=\"week\"", roster);
            Assert.Contains("week=2026-12-07", roster);

            var coverage = await Page("/Coverage?date=2026-12-03", "Coverage");
            Assert.Contains("<span class=\"badge badge-under\">UNDERSTAFFED</span>", coverage);
            Assert.Contains("<span class=\"badge badge-ok\">OK</span>", coverage);
            Assert.DoesNotContain("<tr class=\"under\"", coverage);
            Assert.DoesNotContain("<tr class=\"ok\"", coverage);
            Assert.Contains("date=2026-12-04", coverage);

            var staff = await Page("/Staff?emp=EMP-1", "Staff profile");
            Assert.Contains("<section class=\"card profile-panel\" aria-labelledby=\"rota-heading\">", staff);
            Assert.Contains("<section class=\"card profile-panel\" aria-labelledby=\"attendance-heading\">", staff);
            Assert.Contains("Time &amp; attendance (TimeClock)</h2>", staff);
            Assert.DoesNotContain("Oracle", staff);
            Assert.Contains("<p class=\"source-caption\">Azure SQL Managed Instance</p>", staff);
            Assert.Contains("<p class=\"source-caption\">TimeClock API</p>", staff);
            Assert.Contains("REST_11H", staff);
            clock.Attendance = null;
            var unavailable = await Page("/Staff?emp=EMP-1", "Staff profile");
            Assert.Contains("TimeClock service is not available.", unavailable);
            Assert.Contains("TimeClock API", unavailable);
            Assert.Contains("Unknown employee MISSING", await Page("/Staff?emp=missing", "Staff profile"));

            var form = await Page("/AssignShift", "Assign shift");
            foreach (var field in new[] { "Employee", "Department", "Date", "Shift", "Override", "__RequestVerificationToken" })
                Assert.Contains($"name=\"{field}\"", form);
            Assert.Contains("method=\"post\"", form);
            Assert.Contains("for=\"Employee\"", form);
            Assert.Contains("<section class=\"card error-panel\"", await Page("/Error", null));
            Assert.Contains(".nav a[aria-current=\"page\"]", await client.GetStringAsync("/css/site.css"));
        }
        finally { await app.StopAsync(); }
    }

    [Theory]
    [InlineData(2026, 12, 6, 2026, 11, 30)]
    [InlineData(2026, 11, 30, 2026, 11, 30)]
    public void WeekStartsOnMonday(int year, int month, int day, int expectedYear, int expectedMonth, int expectedDay) =>
        Assert.Equal(new DateTime(expectedYear, expectedMonth, expectedDay),
            RosterRepository.MondayOf(new DateTime(year, month, day)));

    [Theory]
    [InlineData("EMP-1 has approved leave on that date", AssignmentSqlErrors.ApprovedLeave)]
    [InlineData("EMP-1 already has a shift on that date", AssignmentSqlErrors.ExistingShift)]
    [InlineData("private SQL detail", AssignmentSqlErrors.GenericMessage)]
    public void SqlErrorsAreClassified(string message, string expected) =>
        Assert.Equal(expected, AssignmentSqlErrors.SafeMessage(
            [new AssignmentSqlError(50000, 16, 1, "usp_AssignShift", message)], "EMP-1", "ED"));

    [Fact]
    public void ProviderDoesNotRenderExceptionsOrDiagnosticState()
    {
        var original = Console.Out;
        using var output = new StringWriter();
        try
        {
            Console.SetOut(output);
            using var provider = new SafeConsoleLoggerProvider();
            var diagnostics = provider.CreateLogger("Microsoft.AspNetCore.Diagnostics");
            var secret = "private-" + Guid.NewGuid().ToString("N");
            using (diagnostics.BeginScope("Sensitive scope {Value}", secret))
                diagnostics.LogWarning("Sensitive diagnostic {Value}", secret);
            var application = provider.CreateLogger("AppHost");
            application.LogError("Exception as state {Failure}", new InvalidOperationException(secret));
            Assert.DoesNotContain(secret, output.ToString());
            var entries = output.ToString().Split('\n', StringSplitOptions.RemoveEmptyEntries);
            Assert.Equal(2, entries.Length);
            using var diagnostic = JsonDocument.Parse(entries[0]);
            Assert.Equal("ASP.NET Core diagnostic event", diagnostic.RootElement.GetProperty("Message").GetString());
            using var app = JsonDocument.Parse(entries[1]);
            Assert.Equal("Application log event", app.RootElement.GetProperty("Message").GetString());
            Assert.False(app.RootElement.TryGetProperty("State", out _));
        }
        finally { Console.SetOut(original); }
    }

    [Fact]
    public void SqlDiagnosticsAreBoundedAndNeverExposeSqlText()
    {
        var secret = "private-" + Guid.NewGuid().ToString("N");
        var collection = (SqlErrorCollection)Activator.CreateInstance(typeof(SqlErrorCollection), nonPublic: true)!;
        var errorConstructor = typeof(SqlError).GetConstructor(BindingFlags.Instance | BindingFlags.NonPublic, null,
            [typeof(int), typeof(byte), typeof(byte), typeof(string), typeof(string), typeof(string), typeof(int), typeof(Exception)], null)!;
        var add = typeof(SqlErrorCollection).GetMethod("Add", BindingFlags.Instance | BindingFlags.NonPublic)!;
        var numbers = new[] { -2, 1205, 18456, 4060, 2627, 547, 50000, 2601, 123, 456 };
        foreach (var number in numbers)
        {
            var error = errorConstructor.Invoke([number, (byte)1, (byte)16, "server-" + secret,
                "message-" + secret, "procedure-" + secret, 7, null]);
            add.Invoke(collection, [error]);
        }
        var constructor = typeof(SqlException).GetConstructor(BindingFlags.Instance | BindingFlags.NonPublic, null,
            [typeof(string), typeof(SqlErrorCollection), typeof(Exception), typeof(Guid)], null)!;
        var sql = (SqlException)constructor.Invoke(["exception-" + secret, collection, null, Guid.NewGuid()]);
        var original = Console.Out;
        using var output = new StringWriter();
        try
        {
            Console.SetOut(output);
            using var provider = new SafeConsoleLoggerProvider(new HttpContextAccessor {
                HttpContext = new DefaultHttpContext { TraceIdentifier = "request-123" }
            });
            provider.CreateLogger("Microsoft.AspNetCore.Diagnostics.ExceptionHandlerMiddleware")
                .LogError(new InvalidOperationException("outer-" + secret, sql), "formatted-" + secret);
            provider.CreateLogger("ContosoRostering.Web.RosterRepository").LogError(sql, "SQL assignment failed");
            var lines = output.ToString().Split('\n', StringSplitOptions.RemoveEmptyEntries);
            Assert.Equal(2, lines.Length);
            using var entry = JsonDocument.Parse(lines[0]);
            var details = entry.RootElement.GetProperty("ExceptionDetails");
            Assert.Equal("System.InvalidOperationException", details[0].GetProperty("Type").GetString());
            Assert.Equal("Microsoft.Data.SqlClient.SqlException", details[1].GetProperty("Type").GetString());
            Assert.Equal("[message withheld]", details[1].GetProperty("Message").GetString());
            var errors = details[1].GetProperty("SqlErrors");
            Assert.Equal(8, errors.GetArrayLength());
            Assert.True(details[1].GetProperty("SqlErrorsTruncated").GetBoolean());
            Assert.Equal(new[] { "timeout", "deadlock", "login-failed", "database-unavailable", "duplicate-key",
                "constraint-violation", "other", "duplicate-key" },
                errors.EnumerateArray().Select(e => e.GetProperty("Classification").GetString()).ToArray());
            Assert.Equal(numbers.Take(8), errors.EnumerateArray().Select(e => e.GetProperty("Number").GetInt32()));
            Assert.All(errors.EnumerateArray(), error => Assert.Equal(16, error.GetProperty("Severity").GetInt32()));
            Assert.Equal("request-123", entry.RootElement.GetProperty("RequestId").GetString());
            using var handled = JsonDocument.Parse(lines[1]);
            Assert.Equal("Exception logged", handled.RootElement.GetProperty("Message").GetString());
            Assert.Equal("request-123", handled.RootElement.GetProperty("RequestId").GetString());
            Assert.Equal(8, handled.RootElement.GetProperty("ExceptionDetails")[0].GetProperty("SqlErrors").GetArrayLength());
            Assert.DoesNotContain(secret, output.ToString());
            Assert.DoesNotContain("procedure-", output.ToString());
            Assert.DoesNotContain("server-", output.ToString());
        }
        finally { Console.SetOut(original); }
    }

    [Fact]
    public void UntrustedFormattedStateIsNeverRenderedOrSerialized()
    {
        var original = Console.Out;
        using var output = new StringWriter();
        try
        {
            Console.SetOut(output);
            using var provider = new SafeConsoleLoggerProvider();
            var logger = provider.CreateLogger("ContosoRostering.Web.AssignmentService");
            var secret = "private-" + Guid.NewGuid().ToString("N");
            logger.LogInformation("Unexpected value {Value}", secret);
            logger.LogInformation("Unexpected object {Value}", new DangerousLogValue());
            logger.Log(LogLevel.Information, default, secret, null, (_, _) => throw new InvalidOperationException(secret));
            logger.LogInformation("Shift assignment {AssignmentId} completed with compliance {Compliance} and override {Override}",
                1, secret, true);
            var entries = output.ToString().Split('\n', StringSplitOptions.RemoveEmptyEntries);
            Assert.Equal(4, entries.Length);
            foreach (var line in entries)
            {
                using var entry = JsonDocument.Parse(line);
                Assert.Equal("Application log event", entry.RootElement.GetProperty("Message").GetString());
                Assert.False(entry.RootElement.TryGetProperty("State", out _));
            }
            Assert.DoesNotContain(secret, output.ToString());
        }
        finally { Console.SetOut(original); }
    }

    [Theory]
    [InlineData(null, "ConnectionStrings:ContosoRoster must be configured.")]
    [InlineData("bad-key=private", "ConnectionStrings:ContosoRoster is invalid.")]
    public void SqlConfigurationErrorsHaveUsefulSafeConsoleMessages(string? connectionString, string expected)
    {
        var config = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> {
            ["ConnectionStrings:ContosoRoster"] = connectionString
        }).Build();
        var error = Assert.Throws<InvalidOperationException>(() => RosterSqlConnection.Create(config));
        var original = Console.Out;
        using var output = new StringWriter();
        try
        {
            Console.SetOut(output);
            using var provider = new SafeConsoleLoggerProvider();
            provider.CreateLogger("Microsoft.AspNetCore.Diagnostics.ExceptionHandlerMiddleware").LogError(error, "failure");
            using var entry = JsonDocument.Parse(output.ToString());
            Assert.Equal(expected, entry.RootElement.GetProperty("ExceptionDetails")[0].GetProperty("Message").GetString());
            Assert.DoesNotContain("private", output.ToString());
            Assert.False(entry.RootElement.TryGetProperty("Exception", out _));
        }
        finally { Console.SetOut(original); }
    }

    [Fact]
    public async Task RealSqlConfigurationFailureProducesCorrelatedSafeDiagnostics()
    {
        var root = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "contoso-roster-web-modernized"));
        var secret = "private-" + Guid.NewGuid().ToString("N");
        var original = Console.Out;
        using var output = new StringWriter();
        try
        {
            Console.SetOut(output);
            await using var app = AppHost.Build(["--contentRoot", root, "--urls", "http://127.0.0.1:0",
                "--environment", "Development", "--ConnectionStrings:ContosoRoster", "bad-key=" + secret]);
            await app.StartAsync();
            try
            {
                var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
                using var client = new HttpClient { BaseAddress = new Uri(address) };
                using var response = await client.GetAsync("/");
                var body = await response.Content.ReadAsStringAsync();
                Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
                var requestId = WebUtility.HtmlDecode(Regex.Match(body, @"Request ID:\s*<code>([^<]+)</code>").Groups[1].Value);
                Assert.False(string.IsNullOrEmpty(requestId));
                Assert.DoesNotContain(secret, body);
                var entries = output.ToString().Split('\n', StringSplitOptions.RemoveEmptyEntries);
                using var diagnostic = JsonDocument.Parse(entries.Single(line => line.Contains("Microsoft.AspNetCore.Diagnostics.")));
                Assert.Equal(requestId, diagnostic.RootElement.GetProperty("RequestId").GetString());
                Assert.Equal("ConnectionStrings:ContosoRoster is invalid.",
                    diagnostic.RootElement.GetProperty("ExceptionDetails")[0].GetProperty("Message").GetString());
                Assert.DoesNotContain(secret, output.ToString());
            }
            finally { await app.StopAsync(); }
        }
        finally { Console.SetOut(original); }
    }

    [Fact]
    public void EnvironmentSqlConfiguration()
    {

Check(RosterRepository.MondayOf(new DateTime(2026, 12, 6)) == new DateTime(2026, 11, 30), "Sunday week boundary");
Check(RosterRepository.MondayOf(new DateTime(2026, 11, 30, 18, 0, 0)) == new DateTime(2026, 11, 30), "Monday week boundary");

var connectionKeys = new[] { "ConnectionStrings__ContosoRoster", "SQLCONNSTR_ContosoRoster", "SQLAZURECONNSTR_ContosoRoster" };
var previousConnectionValues = connectionKeys.Select(Environment.GetEnvironmentVariable).ToArray();
try
{
    foreach (var key in connectionKeys) Environment.SetEnvironmentVariable(key, null);
    IConfiguration EnvironmentConfig() => new ConfigurationBuilder().AddEnvironmentVariables().Build();
    var mi = "Server=example.invalid;Database=ContosoRoster;Authentication=Active Directory Managed Identity;Encrypt=True;TrustServerCertificate=False";
    Environment.SetEnvironmentVariable(connectionKeys[0], mi);
    using (var connection = RosterSqlConnection.Create(EnvironmentConfig()))
    {
        var parsed = new SqlConnectionStringBuilder(connection.ConnectionString);
        Check(parsed.Authentication == SqlAuthenticationMethod.ActiveDirectoryManagedIdentity, "environment managed identity mode");
        Check(parsed.Encrypt == SqlConnectionEncryptOption.Mandatory && !parsed.TrustServerCertificate, "managed identity TLS settings");
    }
    Check(SqlAuthenticationProvider.GetProvider(SqlAuthenticationMethod.ActiveDirectoryManagedIdentity) is not null,
        "SqlClient managed identity provider is available");
    var userMi = mi + ";User ID=00000000-0000-0000-0000-000000000001";
    Environment.SetEnvironmentVariable(connectionKeys[0], userMi);
    using (var connection = RosterSqlConnection.Create(EnvironmentConfig()))
        Check(new SqlConnectionStringBuilder(connection.ConnectionString).UserID == "00000000-0000-0000-0000-000000000001", "user-assigned identity client ID");

    Environment.SetEnvironmentVariable(connectionKeys[0], null);
    var secret = "test-value-" + Guid.NewGuid().ToString("N");
    var passwordSetting = "Password" + "=" + secret;
    var sqlAuth = "Server=example.invalid;Database=ContosoRoster;User ID=test-user;" + passwordSetting + ";Encrypt=True;TrustServerCertificate=False";
    Environment.SetEnvironmentVariable(connectionKeys[1], sqlAuth);
    using (var connection = RosterSqlConnection.Create(EnvironmentConfig()))
    {
        var parsed = new SqlConnectionStringBuilder(connection.ConnectionString);
        Check(parsed.UserID == "test-user" && parsed.Password == secret &&
            parsed.Authentication == SqlAuthenticationMethod.NotSpecified && !parsed.IntegratedSecurity, "SQLCONNSTR SQL authentication fallback");
    }
    Environment.SetEnvironmentVariable(connectionKeys[1], mi);
    using (var connection = RosterSqlConnection.Create(EnvironmentConfig()))
        Check(new SqlConnectionStringBuilder(connection.ConnectionString).Authentication == SqlAuthenticationMethod.ActiveDirectoryManagedIdentity, "SQLCONNSTR managed identity mode");

    foreach (var invalid in new string?[] { null, "", passwordSetting + ";bad-key=" + secret })
    {
        Environment.SetEnvironmentVariable(connectionKeys[1], invalid);
        try
        {
            new RosterRepository(EnvironmentConfig()).GetDepartments();
            throw new Exception("Invalid SQL configuration was accepted");
        }
        catch (InvalidOperationException ex)
        {
            Check(ex.Message.Contains("ConnectionStrings:ContosoRoster") &&
                !ex.ToString().Contains(secret) && ex.InnerException is null, "safe SQL configuration error");
        }
    }
    Console.WriteLine("PASS: environment and SQLCONNSTR settings, SQL authentication, managed identity provider, and safe configuration errors");
}
finally
{
    for (var i = 0; i < connectionKeys.Length; i++) Environment.SetEnvironmentVariable(connectionKeys[i], previousConnectionValues[i]);
}
    }

    [Fact]
    public void SqlConflictClassification()
    {
foreach (var (sqlMessage, safeMessage) in SqlConflicts)
{
    Check(AssignmentSqlErrors.SafeMessage([SqlError(sqlMessage)], "EMP-1", "ED") == safeMessage, "known SQL conflict");
    Check(AssignmentSqlErrors.SafeMessage([SqlError(sqlMessage) with { Procedure = "dbo.usp_AssignShift" }], "EMP-1", "ED") == safeMessage, "qualified SQL procedure");
}
Check(AssignmentSqlErrors.SafeMessage([SqlError("EMPLOYEE-1 has approved leave on that date")], "EMPLOYEE-123", "ED") == AssignmentSqlErrors.ApprovedLeave, "SQL parameter truncation");
var expectedError = SqlError(SqlConflicts[0].SqlMessage);
foreach (var error in new[] {
    expectedError with { Number = 2627 }, expectedError with { Severity = 17 }, expectedError with { State = 2 },
    expectedError with { Procedure = "other_procedure" }, expectedError with { Procedure = null },
    expectedError with { Message = "unexpected private SQL detail" },
    expectedError with { Message = "Unknown employee or department (EMP-1 / ED) private SQL detail" }
})
    Check(AssignmentSqlErrors.SafeMessage([error], "EMP-1", "ED") == AssignmentSqlErrors.GenericMessage, "unexpected SQL must be generic");
Check(AssignmentSqlErrors.SafeMessage([], "EMP-1", "ED") == AssignmentSqlErrors.GenericMessage, "missing SQL errors");
Check(AssignmentSqlErrors.SafeMessage([expectedError, expectedError], "EMP-1", "ED") == AssignmentSqlErrors.GenericMessage, "multiple SQL errors");
    }

    [Fact]
    public async Task TimeClockResponses()
    {
var config = new ConfigurationBuilder().AddInMemoryCollection(new Dictionary<string, string?> {
    ["TimeClockApiBase"] = "http://timeclock.test"
}).Build();
var handler = new ClockHandler();
var clock = new TimeClockClient(new HttpClient(handler), config, NullLogger<TimeClockClient>.Instance);
handler.Body = """{"result":"REST_11H"}""";
Check(await clock.CheckCompliance("EMP &1", new DateTime(2026, 12, 3), "M") == "REST_11H", "compliance response");
Check(handler.LastUri!.Query.Contains("EMP%20%261") && handler.LastUri.Query.Contains("date=2026-12-03"), "compliance query encoding");
handler.Body = "not json";
Check((await clock.CheckCompliance("EMP", DateTime.Today, "M")).StartsWith("UNKNOWN"), "invalid compliance fails closed");
handler.Status = HttpStatusCode.ServiceUnavailable;
Check(await clock.GetAttendance("EMP") == null, "unavailable attendance");
Check((await clock.CheckCompliance("EMP", DateTime.Today, "M")).StartsWith("UNKNOWN"), "unavailable compliance");
handler.Status = HttpStatusCode.OK;
handler.Body = AttendanceBody;
Check((await clock.GetAttendance("EMP"))?.Last14Days?[0].Minutes == 90, "attendance parsing");
var attendanceBody = handler.Body;
var injectedType = typeof(TypeActivationCanary).AssemblyQualifiedName;
handler.Body = JsonSerializer.Serialize(new Dictionary<string, object?> {
    ["$type"] = injectedType, ["status"] = "ON",
    ["alerts"] = new[] { new Dictionary<string, object?> { ["$type"] = injectedType, ["rule"] = "REST_11H" } }
});
var injectedAttendance = await clock.GetAttendance("EMP");
Check(injectedAttendance?.Status == "ON" && injectedAttendance.Alerts?[0].Rule == "REST_11H" &&
    TypeActivationCanary.Instances == 0, "attendance type-name metadata must not activate types");
handler.Body = JsonSerializer.Serialize(new Dictionary<string, object?> { ["$type"] = injectedType, ["result"] = "OK" });
Check(await clock.CheckCompliance("EMP", DateTime.Today, "M") == "OK" && TypeActivationCanary.Instances == 0,
    "compliance type-name metadata must not activate types");
handler.Body = attendanceBody;
Console.WriteLine("PASS: TimeClock JSON ignores attacker-supplied type names without activation");
    }

    [Fact]
    public async Task AssignmentCompliance()
    {
var repo = new FakeRepository();
var fakeClock = new FakeClock();
var service = new AssignmentService(repo, fakeClock, NullLogger<AssignmentService>.Instance);
foreach (var value in new[] { "REST_11H", "MAX_48H", "UNKNOWN: TimeClock not reachable" })
{
    fakeClock.Result = value;
    Check((await service.Assign(" emp-1 ", "ED", DateTime.Today, "M", false)).Id == null && repo.Assigned == 0, "warning must block");
    Check((await service.Assign(" emp-1 ", "ED", DateTime.Today, "M", true)).Id == 42 && repo.LastEmployee == "EMP-1", "override must assign normalized employee");
    repo.Assigned = 0;
}
fakeClock.Result = "OK";
Check((await service.Assign("emp-1", "ED", DateTime.Today, "M", false)).Id == 42, "OK must assign");
    }

    [Fact]
    public async Task HttpWorkflowsAndLogging()
    {
var repo = new FakeRepository();
var fakeClock = new FakeClock();
var handler = new ClockHandler { Body = AttendanceBody };
var root = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "contoso-roster-web-modernized"));
var keyTestRoot = Path.Combine(root, "test-keys-" + Guid.NewGuid().ToString("N"));
var sharedKeyPath = Path.Combine(keyTestRoot, "shared");
var isolatedKeyPath = Path.Combine(keyTestRoot, "isolated");
Directory.CreateDirectory(sharedKeyPath);
Directory.CreateDirectory(isolatedKeyPath);
try
{
var previousHome = Environment.GetEnvironmentVariable("HOME");
try
{
    Environment.SetEnvironmentVariable("HOME", keyTestRoot);
    foreach (var invalidPath in new[] { "", "relative-key-ring", Path.Combine(keyTestRoot, "missing") })
    {
        try
        {
            await using var unexpected = AppHost.Build(["--contentRoot", root, "--environment", "Production",
                "--DataProtection:KeyRingPath", invalidPath]);
            throw new Exception("Invalid production key ring was accepted");
        }
        catch (InvalidOperationException ex)
        {
            Check(ex.Message.Contains("DataProtection:KeyRingPath"), "production rejects missing or invalid key-ring path even with HOME");
        }
    }
}
finally { Environment.SetEnvironmentVariable("HOME", previousHome); }

WebApplication NewKeyHost(string path) => AppHost.Build(
    ["--contentRoot", root, "--urls", "http://127.0.0.1:0", "--environment", "Production",
     "--DataProtection:KeyRingPath", path], services =>
    {
        services.RemoveAll<IRosterRepository>();
        services.AddSingleton<IRosterRepository>(repo);
        services.RemoveAll<ITimeClockClient>();
        services.AddSingleton<ITimeClockClient>(fakeClock);
    });
var keyHostA = NewKeyHost(sharedKeyPath);
await keyHostA.StartAsync();
try
{
    using var client = new HttpClient(new HttpClientHandler { UseCookies = false });
    string Address(WebApplication host) => host.Services.GetRequiredService<IServer>()
        .Features.Get<IServerAddressesFeature>()!.Addresses.Single();
    using var formResponse = await client.GetAsync(Address(keyHostA) + "/AssignShift");
    formResponse.EnsureSuccessStatusCode();
    var form = await formResponse.Content.ReadAsStringAsync();
    var token = WebUtility.HtmlDecode(Regex.Match(form, "name=\"__RequestVerificationToken\" type=\"hidden\" value=\"([^\"]+)\"").Groups[1].Value);
    var cookie = formResponse.Headers.GetValues("Set-Cookie").Single(h => h.StartsWith(".AspNetCore.Antiforgery.")).Split(';')[0];
    Check(!string.IsNullOrEmpty(token) && Directory.GetFiles(sharedKeyPath, "key-*.xml").Length > 0,
        "host A issued antiforgery credentials and persisted a key");
    var keyHostB = NewKeyHost(sharedKeyPath);
    var isolatedHost = NewKeyHost(isolatedKeyPath);
    try
    {
        await keyHostB.StartAsync();
        await isolatedHost.StartAsync();
        fakeClock.Result = "OK";
        repo.Assigned = 0;
        async Task<HttpStatusCode> Submit(WebApplication host, bool includeCookie)
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, Address(host) + "/AssignShift");
            if (includeCookie) request.Headers.Add("Cookie", cookie);
            request.Content = new FormUrlEncodedContent(new Dictionary<string, string> {
                ["__RequestVerificationToken"] = token, ["Employee"] = "EMP-1", ["Department"] = "ED",
                ["Date"] = "2026-12-03", ["Shift"] = "M", ["Override"] = "false"
            });
            using var response = await client.SendAsync(request);
            return response.StatusCode;
        }
        Check(await Submit(keyHostB, false) == HttpStatusCode.BadRequest && repo.Assigned == 0,
            "shared host rejects missing antiforgery cookie");
        Check(await Submit(isolatedHost, true) == HttpStatusCode.BadRequest && repo.Assigned == 0,
            "independent key ring rejects host A credentials");
        Check(await Submit(keyHostB, true) == HttpStatusCode.OK && repo.Assigned == 1,
            "host B accepts host A antiforgery credentials using persisted shared keys");
    }
    finally
    {
        await keyHostB.StopAsync(); await keyHostB.DisposeAsync();
        await isolatedHost.StopAsync(); await isolatedHost.DisposeAsync();
    }
}
finally { await keyHostA.StopAsync(); await keyHostA.DisposeAsync(); }
Console.WriteLine("PASS: production key-ring configuration and cross-host antiforgery with persisted shared keys");

var oldSqlSetting = Environment.GetEnvironmentVariable("ConnectionStrings__ContosoRoster");
var invalidSecret = "test-value-" + Guid.NewGuid().ToString("N");
Environment.SetEnvironmentVariable("ConnectionStrings__ContosoRoster", "Password" + "=" + invalidSecret + ";unsupported=" + invalidSecret);
try
{
    var errorApp = AppHost.Build(["--contentRoot", root, "--urls", "http://127.0.0.1:0", "--environment", "Production", "--DataProtection:KeyRingPath", sharedKeyPath]);
    await errorApp.StartAsync();
    try
    {
        var address = errorApp.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
        using var browser = new HttpClient { BaseAddress = new Uri(address) };
        var response = await browser.GetAsync("/");
        var body = await response.Content.ReadAsStringAsync();
        Check(response.StatusCode == HttpStatusCode.InternalServerError && !body.Contains(invalidSecret), "production HTTP SQL error must hide secrets");
        Console.WriteLine("PASS: real repository production HTTP configuration error hides secrets");
    }
    finally { await errorApp.StopAsync(); await errorApp.DisposeAsync(); }
}
finally { Environment.SetEnvironmentVariable("ConnectionStrings__ContosoRoster", oldSqlSetting); }

var app = AppHost.Build(["--contentRoot", root, "--urls", "http://127.0.0.1:0", "--environment", "Development"], services => {
    services.RemoveAll<IRosterRepository>();
    services.AddSingleton<IRosterRepository>(repo);
    services.RemoveAll<ITimeClockClient>();
    services.AddSingleton<ITimeClockClient>(fakeClock);
});
await app.StartAsync();
try
{
    var address = app.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
    using var browser = new HttpClient(new HttpClientHandler { CookieContainer = new CookieContainer() }) { BaseAddress = new Uri(address) };
    var index = await browser.GetStringAsync("/?dept=ED&week=2026-12-06");
    Check(index.Contains("30 Nov 2026") && index.Contains("EMP-1") && index.Contains("first visit") &&
        index.Contains("week=2026-11-23") && index.Contains("week=2026-12-07"), "weekly roster HTTP");
    var coverage = await browser.GetStringAsync("/Coverage?date=2026-12-03");
    Check(coverage.Contains("1</b> understaffed") && coverage.Contains("last visit"), "coverage and last visit HTTP");
    fakeClock.Attendance = null;
    var staff = await browser.GetStringAsync("/Staff?emp=EMP-1");
    Check(staff.Contains("TimeClock service is not available") && staff.Contains("Alice"), "staff unavailable HTTP");
    fakeClock.Attendance = JsonSerializer.Deserialize<Attendance>(handler.Body, new JsonSerializerOptions { PropertyNameCaseInsensitive = true });
    staff = await browser.GetStringAsync("/Staff?emp=EMP-1");
    Check(staff.Contains("REST_11H") && staff.Contains("1.5") && staff.Contains("YES"), "staff attendance HTTP");
    Check((await browser.GetStringAsync("/Staff?emp=missing")).Contains("Unknown employee MISSING"), "unknown employee HTTP");
    var form = await browser.GetStringAsync("/AssignShift");
    var token = WebUtility.HtmlDecode(Regex.Match(form, "name=\"__RequestVerificationToken\" type=\"hidden\" value=\"([^\"]+)\"").Groups[1].Value);
    Check(!string.IsNullOrEmpty(token), "antiforgery token");
    async Task<string> Post(bool over) {
        var values = new Dictionary<string, string> { ["__RequestVerificationToken"] = token, ["Employee"] = "emp-1", ["Department"] = "ED", ["Date"] = "2026-12-03", ["Shift"] = "M", ["Override"] = over ? "true" : "false" };
        var response = await browser.PostAsync("/AssignShift", new FormUrlEncodedContent(values));
        response.EnsureSuccessStatusCode(); return await response.Content.ReadAsStringAsync();
    }
    repo.Assigned = 0;
    fakeClock.Result = "REST_11H";
    Check((await Post(false)).Contains("REST_11H") && repo.Assigned == 0, "HTTP violation blocks");
    fakeClock.Result = "UNKNOWN: TimeClock not reachable";
    Check((await Post(false)).Contains("Blocked by TimeClock") && repo.Assigned == 0, "HTTP unavailable blocks");
    Check((await Post(true)).Contains("Shift #42 assigned") && repo.Assigned == 1, "HTTP override assigns");
    fakeClock.Result = "OK";
    foreach (var (sqlMessage, safeMessage) in SqlConflicts)
    {
        repo.Failure = AssignmentSqlErrors.SafeMessage([SqlError(sqlMessage)], "EMP-1", "ED");
        var response = await Post(false);
        Check(response.Contains(safeMessage) && !response.Contains(sqlMessage), "HTTP displays safe actionable conflict");
    }
    repo.Failure = AssignmentSqlErrors.SafeMessage([SqlError("private SQL detail")], "EMP-1", "ED");
    var genericResponse = await Post(false);
    Check(genericResponse.Contains(AssignmentSqlErrors.GenericMessage) && !genericResponse.Contains("private SQL detail"), "HTTP hides unexpected SQL details");
    repo.Failure = null;
    Console.WriteLine("PASS: date, TimeClock, assignment, and HTTP workflow checks");
}
finally { await app.StopAsync(); await app.DisposeAsync(); }

var testClock = new TestTimeProvider { Now = new DateTimeOffset(2026, 12, 3, 10, 0, 0, TimeSpan.Zero) };
var hosts = new[] { "Development", "Development", "Production" }.Select(environment =>
    AppHost.Build(["--contentRoot", root, "--urls", "http://127.0.0.1:0", "--environment", environment, "--DataProtection:KeyRingPath", sharedKeyPath], services => {
        services.RemoveAll<IRosterRepository>();
        services.AddSingleton<IRosterRepository>(repo);
        services.RemoveAll<ITimeClockClient>();
        services.AddSingleton<ITimeClockClient>(fakeClock);
        services.RemoveAll<TimeProvider>();
        services.AddSingleton<TimeProvider>(testClock);
    })).ToArray();
try
{
    foreach (var host in hosts) await host.StartAsync();
    var addresses = hosts.Select(host => host.Services.GetRequiredService<IServer>()
        .Features.Get<IServerAddressesFeature>()!.Addresses.Single()).ToArray();
    Check(addresses.Distinct().Count() == 3, "independent hosts have separate listening addresses");
    using var client = new HttpClient(new HttpClientHandler { UseCookies = false });
    async Task<(string Body, string Cookie, string SetCookie)> Visit(int host, string? cookie = null)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, addresses[host] + "/");
        if (cookie != null) request.Headers.Add("Cookie", LastVisitCookie.Name + "=" + cookie);
        using var response = await client.SendAsync(request);
        response.EnsureSuccessStatusCode();
        var setCookie = response.Headers.GetValues("Set-Cookie").Single(header => header.StartsWith(LastVisitCookie.Name + "="));
        var next = setCookie.Split(';')[0].Split('=')[1];
        return (await response.Content.ReadAsStringAsync(), next, setCookie);
    }

    var first = await Visit(0);
    Check(first.Body.Contains("first visit"), "first visit on first host");
    Check(first.SetCookie.Contains("httponly", StringComparison.OrdinalIgnoreCase) &&
        first.SetCookie.Contains("samesite=lax", StringComparison.OrdinalIgnoreCase) &&
        first.SetCookie.Contains("max-age=1800", StringComparison.OrdinalIgnoreCase) &&
        first.SetCookie.Contains("path=/", StringComparison.OrdinalIgnoreCase) &&
        !first.SetCookie.Contains("secure", StringComparison.OrdinalIgnoreCase), "development cookie attributes");
    testClock.Now = testClock.Now.AddMinutes(29);
    var second = await Visit(1, first.Cookie);
    Check(second.Body.Contains("last visit 10:00"), "second host sees first host's visit");
    testClock.Now = testClock.Now.AddMinutes(29);
    var third = await Visit(0, second.Cookie);
    Check(third.Body.Contains("last visit 10:29"), "sliding expiry survives return to first host");
    testClock.Now = testClock.Now.AddMinutes(30);
    Check((await Visit(1, third.Cookie)).Body.Contains("first visit"), "exactly 30 minutes is expired");

    var now = testClock.Now.ToUnixTimeMilliseconds();
    foreach (var bad in new[] { "garbage", "-000000000001", "9999999999999", (now + 60001).ToString(),
        (now - 1800001).ToString(), "0000000000000", now.ToString() + "0" })
        Check((await Visit(0, bad)).Body.Contains("first visit"), "invalid, future or expired cookie: " + bad);
    Check((await Visit(1, (now + 60000).ToString())).Body.Contains("last visit 11:29"), "one minute of future clock skew is tolerated");
    Check((await Visit(1, (now - 1799999).ToString())).Body.Contains("last visit 10:58"), "just before expiry remains valid");
    var production = await Visit(2);
    Check(production.SetCookie.Contains("secure", StringComparison.OrdinalIgnoreCase) &&
        production.SetCookie.Contains("httponly", StringComparison.OrdinalIgnoreCase) &&
        production.SetCookie.Contains("samesite=lax", StringComparison.OrdinalIgnoreCase), "production cookie security attributes");
    Console.WriteLine("PASS: deterministic sliding last-visit cookie, validation, security attributes and alternating independent HTTP hosts");
}
finally
{
    foreach (var host in hosts) { await host.StopAsync(); await host.DisposeAsync(); }
}

var captured = new StringWriter();
var originalOutput = Console.Out;
var forbiddenFolder = Path.Combine(root, "unused-log-" + Guid.NewGuid().ToString("N"));
var sensitive = "sensitive-" + Guid.NewGuid().ToString("N");
var externalResult = "REST_11H\n" + sensitive;
var complianceCases = new (string Value, string Classification)[] {
    ("OK", "OK"), ("REST_11H", "REST_11H"), ("MAX_48H", "MAX_48H"),
    ("REST_11H: only 8.5h rest since previous shift ended at 2026-12-02 23:00 " + sensitive, "REST_11H"),
    ("MAX_48H: 50h already worked in that week " + sensitive, "MAX_48H"),
    ("REST_11H:\n" + sensitive, "REST_11H"), ("MAX_48H:\r\n" + sensitive, "MAX_48H"),
    ("REST_11H_EXTRA: " + sensitive, "other"), ("MAX_48H2: " + sensitive, "other"),
    ("rest_11h: " + sensitive, "other"), (externalResult, "other"),
    ("UNKNOWN: TimeClock not reachable", "unknown")
};
var displayedRequestIds = new List<string>();
try
{
    Console.SetOut(captured);
    foreach (var environment in new[] { "Production", "Development" })
    {
        var sensitiveRepo = new FakeRepository
        {
            UnexpectedFailure = "Server=sql-" + sensitive + ";" + "Password" + "=" + sensitive +
                "; http://private.invalid/?employee=" + sensitive
        };
        var sensitiveClock = new FakeClock();
        var sensitiveHandler = new ClockHandler { Status = HttpStatusCode.ServiceUnavailable };
        var loggingApp = AppHost.Build(["--contentRoot", root, "--urls", "http://127.0.0.1:0",
            "--environment", environment, "--DataProtection:KeyRingPath", sharedKeyPath, "--LogFolder", forbiddenFolder,
            "--TimeClockApiBase", "http://clock-" + sensitive + ".invalid"], services =>
        {
            services.RemoveAll<IRosterRepository>();
            services.AddSingleton<IRosterRepository>(sensitiveRepo);
            services.AddHttpClient<ITimeClockClient, TimeClockClient>()
                .ConfigurePrimaryHttpMessageHandler(() => sensitiveHandler);
        });
        await loggingApp.StartAsync();
        try
        {
            var assignment = new AssignmentService(sensitiveRepo, sensitiveClock,
                loggingApp.Services.GetRequiredService<Microsoft.Extensions.Logging.ILogger<AssignmentService>>());
            foreach (var (result, _) in complianceCases)
            {
                sensitiveClock.Result = result;
                Check((await assignment.Assign(sensitive, sensitive, DateTime.Today, sensitive, true)).Id == 42,
                    "assignment logging must preserve behavior");
            }
            sensitiveClock.Result = "OK";
            Check((await assignment.Assign(sensitive, sensitive, DateTime.Today, sensitive, false)).Id == 42,
                "non-override assignment remains allowed");
            sensitiveClock.Result = externalResult;
            Check((await assignment.Assign(sensitive, sensitive, DateTime.Today, sensitive, false)).Id is null,
                "external compliance still blocks without override");
            var liveClock = loggingApp.Services.GetRequiredService<ITimeClockClient>();
            Check(await liveClock.GetAttendance(sensitive) is null, "unavailable TimeClock attendance");
            Check((await liveClock.CheckCompliance(sensitive, DateTime.Today, sensitive)).StartsWith("UNKNOWN"),
                "unavailable TimeClock compliance");
            Check(sensitiveHandler.LastUri!.Query.Contains(sensitive), "TimeClock request contains test employee");
            var address = loggingApp.Services.GetRequiredService<IServer>().Features.Get<IServerAddressesFeature>()!.Addresses.Single();
            using var browser = new HttpClient { BaseAddress = new Uri(address) };
            foreach (var failure in new Exception[] {
                new InvalidOperationException("ConnectionStrings:ContosoRoster is invalid."),
                new InvalidOperationException("Server=sql;User ID=user;" + "Password" + "=" + sensitive),
                new InvalidOperationException("https://example.invalid/?token=" + sensitive),
                new InvalidOperationException("Authorization: Bearer " + sensitive),
                new InvalidOperationException("ConnectionStrings:ContosoRoster is invalid.",
                    new ArgumentException("nested secret " + sensitive))
            })
            {
                sensitiveRepo.Exception = failure;
                using var request = new HttpRequestMessage(HttpMethod.Get, "/?employee=" + sensitive);
                request.Headers.TryAddWithoutValidation("Request-Id", "|" + sensitive + ".");
                using var response = await browser.SendAsync(request);
                var responseBody = await response.Content.ReadAsStringAsync();
                Check(response.StatusCode == HttpStatusCode.InternalServerError && !responseBody.Contains(sensitive),
                    "unhandled exception HTTP response is safe");
                var requestId = Regex.Match(responseBody, @"Request ID:\s*<code>([^<]+)</code>").Groups[1].Value;
                Check(!string.IsNullOrEmpty(requestId), "error page displays request ID");
                displayedRequestIds.Add(WebUtility.HtmlDecode(requestId));
            }
        }
        finally { await loggingApp.StopAsync(); await loggingApp.DisposeAsync(); }
    }
}
finally { Console.SetOut(originalOutput); }
var logOutput = captured.ToString();
Check(!logOutput.Contains(sensitive) && !logOutput.Contains("http://") && !logOutput.Contains("employee=") &&
    !logOutput.Contains(externalResult), "console logs must not contain secrets, URLs, query strings or raw compliance");
Check(!Directory.Exists(forbiddenFolder) && !File.Exists(forbiddenFolder), "logging must not depend on a local folder");
var logEntries = logOutput.Split('\n', StringSplitOptions.RemoveEmptyEntries)
    .Select(line => JsonDocument.Parse(line)).ToArray();
try
{
    bool HasLog(string level, string text) => logEntries.Any(entry =>
        entry.RootElement.GetProperty("LogLevel").GetString() == level &&
        entry.RootElement.GetProperty("Message").GetString()!.Contains(text));
    Check(HasLog("Information", "Contoso Rostering started") &&
        HasLog("Information", "compliance OK and override True") &&
        HasLog("Information", "compliance OK and override False") &&
        HasLog("Information", "compliance REST_11H and override True") &&
        HasLog("Information", "compliance MAX_48H and override True") &&
        HasLog("Information", "compliance unknown and override True") &&
        HasLog("Information", "compliance other and override True") &&
        HasLog("Warning", "TimeClock attendance request unavailable") &&
        HasLog("Warning", "TimeClock compliance check unavailable") &&
        HasLog("Error", "Unhandled request failure"), "structured console entries and severities");
    Check(logEntries.Any(entry => entry.RootElement.TryGetProperty("State", out var state) &&
        state.TryGetProperty("AssignmentId", out _) && state.TryGetProperty("Compliance", out _) &&
        state.TryGetProperty("Override", out _)), "assignment context is structured");
    foreach (var classification in complianceCases.GroupBy(item => item.Classification))
        Check(logEntries.Count(entry => entry.RootElement.TryGetProperty("State", out var state) &&
            state.TryGetProperty("Compliance", out var value) && value.GetString() == classification.Key &&
            state.TryGetProperty("Override", out var over) && over.GetBoolean()) == classification.Count() * 2,
            "each realistic and injected compliance value receives only its bounded classification");
    var errorEntries = logEntries.Where(entry => entry.RootElement.GetProperty("LogLevel").GetString() == "Error" &&
        entry.RootElement.GetProperty("Category").GetString() == "ContosoRostering.Web.Pages.ErrorModel").ToArray();
    Check(errorEntries.Length == displayedRequestIds.Count &&
        displayedRequestIds.All(id => errorEntries.Count(entry =>
            entry.RootElement.GetProperty("State").GetProperty("RequestId").GetString() == id) == 1) &&
        errorEntries.All(entry => !entry.RootElement.TryGetProperty("Exception", out _)),
        "each error page request ID matches its structured error log without exception details");
    var diagnostics = logEntries.Where(entry => entry.RootElement.GetProperty("Category").GetString()!
        .StartsWith("Microsoft.AspNetCore.Diagnostics.", StringComparison.Ordinal)).ToArray();
    Check(diagnostics.Length == displayedRequestIds.Count &&
        diagnostics.All(entry => entry.RootElement.GetProperty("ExceptionDetails")[0].GetProperty("Type").GetString() == "System.InvalidOperationException") &&
        diagnostics.Any(entry => entry.RootElement.GetProperty("ExceptionDetails")[0].GetProperty("Message").GetString() == "ConnectionStrings:ContosoRoster is invalid.") &&
        diagnostics.Any(entry => entry.RootElement.GetProperty("ExceptionDetails").GetArrayLength() == 2 &&
            entry.RootElement.GetProperty("ExceptionDetails")[1].GetProperty("Type").GetString() == "System.ArgumentException" &&
            entry.RootElement.GetProperty("ExceptionDetails")[1].GetProperty("Message").GetString() == "[message withheld]") &&
        diagnostics.All(entry => !entry.RootElement.TryGetProperty("Exception", out _)) &&
        displayedRequestIds.All(id => diagnostics.Count(entry =>
            entry.RootElement.GetProperty("RequestId").GetString() == id) == 1),
        "framework diagnostics preserve safe type and message, withhold unsafe nested messages and never log raw exceptions");
    Check(diagnostics.Count(entry => entry.RootElement.GetProperty("ExceptionDetails")[0]
        .GetProperty("Message").GetString() == "[message withheld]") == 6,
        "connection string, query credential and bearer token messages are withheld in both environments");
}
finally { foreach (var entry in logEntries) entry.Dispose(); }
Console.WriteLine("PASS: structured console logging, safe real HTTP errors and TimeClock requests, no local file dependency");
}
finally { Directory.Delete(keyTestRoot, recursive: true); }
    }
}

sealed class TestTimeProvider : TimeProvider
{
    public DateTimeOffset Now { get; set; }
    public override DateTimeOffset GetUtcNow() => Now;
    public override TimeZoneInfo LocalTimeZone => TimeZoneInfo.Utc;
}

sealed class DangerousLogValue
{
    public string DangerousProperty => throw new InvalidOperationException("serialization must not occur");
    public override string ToString() => throw new InvalidOperationException("formatting must not occur");
}

sealed class TypeActivationCanary
{
    public static int Instances;
    public TypeActivationCanary() => Instances++;
}

sealed class ClockHandler : HttpMessageHandler
{
    public string Body = "";
    public HttpStatusCode Status = HttpStatusCode.OK;
    public Uri? LastUri;
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        LastUri = request.RequestUri;
        return Task.FromResult(new HttpResponseMessage(Status) { Content = new StringContent(Body, Encoding.UTF8, "application/json") });
    }
}
sealed class FakeClock : ITimeClockClient
{
    public string Result = "OK";
    public Attendance? Attendance;
    public Task<Attendance?> GetAttendance(string employee) => Task.FromResult(Attendance);
    public Task<string> CheckCompliance(string employee, DateTime date, string shift) => Task.FromResult(Result);
}
sealed class FakeRepository : IRosterRepository
{
    public int Assigned;
    public string? LastEmployee;
    public string? Failure;
    public string? UnexpectedFailure;
    public Exception? Exception;
    static DataTable Table(string[] columns, params object[][] rows) {
        var table = new DataTable(); foreach (var column in columns) table.Columns.Add(column, typeof(object));
        foreach (var row in rows) table.Rows.Add(row); return table;
    }
    public DataTable GetDepartments() => Exception is not null ? throw Exception : UnexpectedFailure is null
        ? Table(["Code", "Name"], ["ED", "Emergency"])
        : throw new InvalidOperationException(UnexpectedFailure);
    public DataTable GetWeeklyRoster(string department, DateTime week) =>
        Table(["EmployeeNo","FullName","Role","D1","D2","D3","D4","D5","D6","D7","WeekHours"], ["EMP-1","Alice","Nurse","M","","","","","","",8]);
    public DataTable GetCoverage(DateTime date) =>
        Table(["DepartmentName","ShiftName","Doctors","MinDoctors","Nurses","MinNurses","Assistants","MinAssistants","CoverageStatus"],
            ["Emergency","Morning",1,2,1,1,1,1,"UNDERSTAFFED"], ["Emergency","Evening",2,2,1,1,1,1,"OK"]);
    public DataSet GetStaffProfile(string employee) {
        var ds = new DataSet();
        ds.Tables.Add(employee == "MISSING" ? Table(["FirstName","LastName","EmployeeNo","Role","DepartmentName","HireDate"]) : Table(["FirstName","LastName","EmployeeNo","Role","DepartmentName","HireDate"], ["Alice","Example","EMP-1","Nurse","Emergency",new DateTime(2020,1,1)]));
        ds.Tables.Add(Table(["ShiftDate","ShiftName","StartTime","EndTime","Status"], [new DateTime(2026,12,3),"Morning","07:00","15:00","Assigned"]));
        ds.Tables.Add(Table(["FromDate","ToDate"], ["2026-12-10","2026-12-11"]));
        return ds;
    }
    public DataTable GetStats() => Table(["Staff","ShiftsToday","LeaveRequests","Archived","SqlVersion"], [1,2,3,4,"SQL Server"]);
    public int AssignShift(string employee, string department, DateTime date, string shift) {
        if (Failure != null) throw new AssignmentDatabaseException(Failure);
        Assigned++; LastEmployee = employee; return 42;
    }
}
