using System;
using System.Configuration;
using System.IO;

/// <summary>
/// Writes logs to a local folder on the web server (does not survive scale-out or containers).
/// </summary>
public static class FileLogger
{
    private static readonly object Sync = new object();

    public static void Write(string level, string message)
    {
        try
        {
            string folder = ConfigurationManager.AppSettings["LogFolder"];
            string file = Path.Combine(folder, "roster-" + DateTime.Now.ToString("yyyyMMdd") + ".log");
            lock (Sync)
            {
                File.AppendAllText(file, string.Format("{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}{3}",
                    DateTime.Now, level, message, Environment.NewLine));
            }
        }
        catch
        {
            // Logging must never break the page.
        }
    }
}
