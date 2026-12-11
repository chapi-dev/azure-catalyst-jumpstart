using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.DataProtection.KeyManagement;

namespace ContosoRostering.Web;

public static class Program
{
    public static void Main(string[] args) => AppHost.Build(args).Run();
}

public static class AppHost
{
    public static WebApplication Build(string[] args, Action<IServiceCollection>? configure = null)
    {
        var builder = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            Args = args,
            ApplicationName = typeof(AppHost).Assembly.FullName
        });
        builder.Logging.ClearProviders();
        var httpContextAccessor = new HttpContextAccessor();
        builder.Services.AddSingleton<IHttpContextAccessor>(httpContextAccessor);
        builder.Logging.AddProvider(new SafeConsoleLoggerProvider(httpContextAccessor));
        // Only reviewed application categories and exception-handler diagnostics are enabled.
        builder.Services.Configure<LoggerFilterOptions>(options =>
        {
            options.Rules.Clear();
            options.Rules.Add(new LoggerFilterRule(null, null, LogLevel.Information,
                (_, category, _) => category is "AppHost" or "ContosoRostering.Web.AssignmentService" or
                    "ContosoRostering.Web.TimeClockClient" or "ContosoRostering.Web.RosterRepository" or
                    "ContosoRostering.Web.Pages.ErrorModel" ||
                    category == "Microsoft.AspNetCore.Diagnostics" ||
                    category?.StartsWith("Microsoft.AspNetCore.Diagnostics.", StringComparison.Ordinal) == true));
        });
        builder.Services.AddRazorPages();
        var keyRingPath = builder.Configuration["DataProtection:KeyRingPath"];
        if (string.IsNullOrWhiteSpace(keyRingPath))
        {
            if (!builder.Environment.IsDevelopment())
                throw new InvalidOperationException("DataProtection:KeyRingPath must identify an existing shared key-ring directory outside Development.");
        }
        else
        {
            if (!Path.IsPathFullyQualified(keyRingPath) || !Directory.Exists(keyRingPath))
                throw new InvalidOperationException("DataProtection:KeyRingPath must identify an existing absolute directory.");
            try
            {
                var probe = Path.Combine(keyRingPath, ".write-probe-" + Guid.NewGuid().ToString("N"));
                using (new FileStream(probe, FileMode.CreateNew, FileAccess.Write, FileShare.None,
                    1, FileOptions.DeleteOnClose)) { }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                throw new InvalidOperationException("DataProtection:KeyRingPath must be readable and writable.");
            }
            builder.Services.AddDataProtection()
                .SetApplicationName("ContosoRoster.Modern")
                .PersistKeysToFileSystem(new DirectoryInfo(keyRingPath));
        }
        builder.Services.AddSingleton(TimeProvider.System);
        builder.Services.AddSingleton<IRosterRepository, RosterRepository>();
        builder.Services.AddHttpClient<ITimeClockClient, TimeClockClient>(client => client.Timeout = TimeSpan.FromSeconds(10))
            .RemoveAllLoggers();
        builder.Services.AddScoped<AssignmentService>();
        configure?.Invoke(builder.Services);
        var app = builder.Build();
        if (!string.IsNullOrWhiteSpace(keyRingPath))
        {
            try
            {
                var keys = app.Services.GetRequiredService<IKeyManager>();
                _ = keys.GetAllKeys();
                var protector = app.Services.GetRequiredService<IDataProtectionProvider>().CreateProtector("ContosoRoster.Startup");
                protector.Unprotect(protector.Protect("key-ring-check"));
                if (!keys.GetAllKeys().Any(key => !key.IsRevoked &&
                    key.ActivationDate <= DateTimeOffset.UtcNow && key.ExpirationDate > DateTimeOffset.UtcNow))
                    throw new InvalidOperationException();
            }
            catch (Exception)
            {
                throw new InvalidOperationException("Data Protection could not initialize the configured key ring.");
            }
        }
        app.Services.GetRequiredService<ILoggerFactory>().CreateLogger("AppHost").LogInformation("Contoso Rostering started");
        app.UseExceptionHandler("/Error");
        app.UseStaticFiles();
        app.UseRouting();
        app.MapRazorPages();
        return app;
    }
}
