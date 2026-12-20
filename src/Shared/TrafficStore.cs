using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace CareyClash.Shared
{
    public class TrafficSourceStat
    {
        public string Source { get; set; }
        public string Channel { get; set; } // "ai", "download", "direct"
        public long Bytes { get; set; }

        public TrafficSourceStat()
        {
            Source = "";
            Channel = "download";
            Bytes = 0;
        }
    }

    public class TrafficStatsDatabase
    {
        public string BootId { get; set; }
        public long TotalProxyBytes { get; set; }
        public long AiProxyBytes { get; set; }
        public long DownloadProxyBytes { get; set; }
        public long DirectBytes { get; set; }
        public Dictionary<string, TrafficSourceStat> Sources { get; set; }
        public string LastUpdatedUtc { get; set; }

        public TrafficStatsDatabase()
        {
            BootId = "";
            Sources = new Dictionary<string, TrafficSourceStat>(StringComparer.OrdinalIgnoreCase);
            LastUpdatedUtc = "";
        }
    }

    public static class TrafficStore
    {
        private static readonly object _sync = new object();

        public static string StatsPath { get { return Path.Combine(AppPaths.DataDir, "traffic_stats.json"); } }

        public static string GetCurrentBootId()
        {
            try
            {
                long uptimeMs = Environment.TickCount & Int32.MaxValue;
                DateTime bootUtc = DateTime.UtcNow.AddMilliseconds(-uptimeMs);
                long bucket = bootUtc.Ticks / TimeSpan.FromMinutes(10).Ticks;
                return bucket.ToString();
            }
            catch { return DateTime.UtcNow.ToString("yyyyMMdd"); }
        }

        public static TrafficStatsDatabase Load()
        {
            lock (_sync)
            {
                string curBoot = GetCurrentBootId();
                try
                {
                    if (File.Exists(StatsPath))
                    {
                        string json = File.ReadAllText(StatsPath, Encoding.UTF8);
                        var db = new JavaScriptSerializer { MaxJsonLength = 16777216 }.Deserialize<TrafficStatsDatabase>(json);
                        if (db != null && db.BootId == curBoot)
                        {
                            if (db.Sources == null) db.Sources = new Dictionary<string, TrafficSourceStat>(StringComparer.OrdinalIgnoreCase);
                            return db;
                        }
                    }
                }
                catch { }
                return new TrafficStatsDatabase { BootId = curBoot };
            }
        }

        public static void AddDeltaBatch(List<TrafficSourceStat> deltas)
        {
            if (deltas == null || deltas.Count == 0) return;
            lock (_sync)
            {
                var db = Load();
                foreach (var d in deltas)
                {
                    if (d == null || d.Bytes <= 0 || string.IsNullOrEmpty(d.Source)) continue;
                    string ch = (d.Channel ?? "download").ToLowerInvariant();
                    if (ch == "ai")
                    {
                        db.AiProxyBytes += d.Bytes;
                        db.TotalProxyBytes += d.Bytes;
                    }
                    else if (ch == "direct")
                    {
                        db.DirectBytes += d.Bytes;
                    }
                    else
                    {
                        db.DownloadProxyBytes += d.Bytes;
                        db.TotalProxyBytes += d.Bytes;
                    }

                    string key = ch + "|" + d.Source.ToLowerInvariant();
                    TrafficSourceStat existing;
                    if (!db.Sources.TryGetValue(key, out existing))
                    {
                        existing = new TrafficSourceStat { Source = d.Source, Channel = ch, Bytes = 0 };
                        db.Sources[key] = existing;
                    }
                    existing.Bytes += d.Bytes;
                }
                db.LastUpdatedUtc = DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm:ss");
                try
                {
                    string json = new JavaScriptSerializer { MaxJsonLength = 16777216 }.Serialize(db);
                    File.WriteAllText(StatsPath, json, Encoding.UTF8);
                }
                catch { }
            }
        }

        public static string FormatBytes(long bytes)
        {
            if (bytes < 0) bytes = 0;
            const double KB = 1024.0;
            const double MB = KB * 1024.0;
            const double GB = MB * 1024.0;
            const double TB = GB * 1024.0;

            if (bytes >= TB) return string.Format("{0:F2} TB", bytes / TB);
            if (bytes >= GB) return string.Format("{0:F2} GB", bytes / GB);
            return string.Format("{0:F2} MB", bytes / MB);
        }
    }
}
