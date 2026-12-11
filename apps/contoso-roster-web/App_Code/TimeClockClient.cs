using System;
using System.Collections.Generic;
using System.Configuration;
using System.Net;
using System.Text;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

/// <summary>
/// Calls the Java "Contoso TimeClock" REST API (Tomcat on JAVA01). This cross-app HTTP
/// dependency is what Azure Catalyst dependency mapping should draw between WEB01 and JAVA01.
/// </summary>
public static class TimeClockClient
{
    private static string BaseUrl
    {
        get { return ConfigurationManager.AppSettings["TimeClockApiBase"].TrimEnd('/'); }
    }

    private static JObject Get(string relativeUrl)
    {
        using (WebClient wc = new WebClient())
        {
            wc.Encoding = Encoding.UTF8;
            string json = wc.DownloadString(BaseUrl + relativeUrl);
            // Newtonsoft.Json 9.0.1 with TypeNameHandling.All - legacy, vulnerable configuration.
            JsonSerializerSettings settings = new JsonSerializerSettings { TypeNameHandling = TypeNameHandling.All };
            return JsonConvert.DeserializeObject<JObject>(json, settings);
        }
    }

    /// <summary>Hours worked, last 14 days and compliance alerts for one employee.</summary>
    public static JObject GetAttendance(string employeeNo)
    {
        try
        {
            return Get("/api/attendance?employee=" + Uri.EscapeDataString(employeeNo));
        }
        catch (Exception ex)
        {
            FileLogger.Write("WARN", "TimeClock API unavailable: " + ex.Message);
            return null;
        }
    }

    /// <summary>Returns "OK" or the rule that would be broken (REST_11H / MAX_48H).</summary>
    public static string CheckCompliance(string employeeNo, DateTime date, string shiftCode)
    {
        try
        {
            JObject r = Get(string.Format("/api/compliance?employee={0}&date={1:yyyy-MM-dd}&shift={2}",
                Uri.EscapeDataString(employeeNo), date, shiftCode));
            return (string)r["result"];
        }
        catch (Exception ex)
        {
            FileLogger.Write("WARN", "Compliance check failed, assigning without validation: " + ex.Message);
            return "UNKNOWN: TimeClock not reachable";
        }
    }
}
