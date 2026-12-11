using System.Globalization;

namespace ContosoRostering.Web;

public static class LastVisitCookie
{
    public const string Name = "Contoso.LastVisit";
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(30);
    private static readonly TimeSpan ClockSkew = TimeSpan.FromMinutes(1);

    public static string? Record(HttpContext context, TimeProvider clock, bool isDevelopment)
    {
        var now = clock.GetUtcNow();
        var nowMilliseconds = now.ToUnixTimeMilliseconds();
        string? display = null;
        var value = context.Request.Cookies[Name];
        if (value is { Length: 13 } && value.All(c => c >= '0' && c <= '9') &&
            long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out var milliseconds) &&
            milliseconds <= nowMilliseconds + (long)ClockSkew.TotalMilliseconds &&
            milliseconds > nowMilliseconds - (long)Lifetime.TotalMilliseconds)
        {
            var previous = DateTimeOffset.FromUnixTimeMilliseconds(milliseconds);
            display = TimeZoneInfo.ConvertTime(previous, clock.LocalTimeZone).ToString("HH:mm", CultureInfo.InvariantCulture);
        }

        context.Response.Cookies.Append(Name, nowMilliseconds.ToString(CultureInfo.InvariantCulture), new CookieOptions
        {
            HttpOnly = true,
            SameSite = SameSiteMode.Lax,
            Secure = !isDevelopment,
            IsEssential = true,
            Path = "/",
            MaxAge = Lifetime
        });
        return display;
    }
}
