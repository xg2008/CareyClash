using System;
using System.Collections.Generic;
using System.IO;
using System.Web.Script.Serialization;

[assembly: System.Reflection.AssemblyVersion("1.0.7.0")]
[assembly: System.Reflection.AssemblyFileVersion("1.0.7.0")]
[assembly: System.Reflection.AssemblyInformationalVersion("1.07")]

namespace CareyClash.Shared
{
    public partial class AppSettings
    {
        public const string AppVersion = "1.07";
        public const string EditionTag = "公开版";
        public const string DefaultBuiltInSubUrl = "";
        public const string DefaultGoogleSubUrl = "";

        public string SubscriptionUrl { get; set; }
        public string SubscriptionName { get; set; }
        public string GoogleLandingSubUrl { get; set; }
        public bool EnableAiChainRelay { get; set; }
        public string AiGroupName { get; set; }
        public static readonly bool IsPrivateEdition = false;
        public string DefaultAiNode { get; set; }
        public string DefaultDownloadNode { get; set; }
        public bool PrivateProfileEnabled { get; set; }

        public string EditionLabel()
        {
            return EditionTag;
        }

        public string AiSelectedNode { get; set; }
        public string UsQuotaExhaustedMonth { get; set; }
        public string RawConfigPath { get; set; }
        public string RuntimeConfigPath { get; set; }
        public string Mode { get; set; }
        public bool TunEnabled { get; set; }
        public bool StrictRoute { get; set; }
        public bool DisableSystemProxy { get; set; }
        public bool AutoHealEnabled { get; set; }
        public bool BlockQuic { get; set; }
        public bool AutoStartEnabled { get; set; }
        public bool AllowLan { get; set; }
        public bool LockTaiwanDefault { get; set; }
        public bool EnableHabitLearning { get; set; }

        // Shadowrocket-inspired features (#2, #3, #5)
        public bool OnDemandWifiDirect { get; set; }
        public string TrustedWifiSsids { get; set; }
        public string TestTargetMode { get; set; }
        public bool ModuleAiGoogle { get; set; }
        public bool ModuleVideoAirport { get; set; }
        public bool ModuleCnDirect { get; set; }
        public bool ModulePrivacyBlock { get; set; }

        // UI & Personalization Settings
        public string Language { get; set; }
        public string ThemeMode { get; set; } // Legacy glass follows Desk. Explicit choices: desk, light, dark, manual-glass.
        public bool GlassDefaultApplied { get; set; }
        public bool AutoUpdateEnabled { get; set; }
        public string GitHubRepo { get; set; }
        public string NodePriorityOrder { get; set; } // e.g. "HK,JP,SG,TW,US,GB,DE,KR"

        // Ultra-Strict Zero-Leak & Always-On Hardening Settings
        public bool EnableHighAvailRelay { get; set; }
        public bool KillSwitchEnabled { get; set; }
        public bool AiIpGuardEnabled { get; set; }
        public string LockedAiExitIp { get; set; }
        public bool ServerAlwaysOnMode { get; set; }
        public bool SovereigntyGuardEnabled { get; set; }

        internal Dictionary<string, object> SavedValues;
        public int DnsPort { get; set; }
        public int MixedPort { get; set; }
        public int ControllerPort { get; set; }
        public int ServicePort { get; set; }
        public int EmergencyPort { get; set; }
        public string ControllerSecret { get; set; }
        public string PrimaryGroupName { get; set; }
        public string DefaultTaiwanNode { get; set; }
        public string LastSelectedNode { get; set; }
        public string LastUpdatedUtc { get; set; }
        public string LastWeeklySuggestionUtc { get; set; }
        public List<string> CustomSingleNodes { get; set; }
        public List<string> CustomRules { get; set; }

        public AppSettings()
        {
            AgentDefaults();
            WarpMode="wireguard";WarpEndpoint=WarpConfig.DefaultEndpoint;
            SubscriptionUrl = DefaultBuiltInSubUrl;
            SubscriptionName = "AI + 下载双代理通道";
            GoogleLandingSubUrl = DefaultGoogleSubUrl;
            EnableAiChainRelay = true;
            AiGroupName = "CareyAI";
            AiSelectedNode = "";
            DefaultAiNode = "";
            DefaultDownloadNode = "";
            PrivateProfileEnabled = false;
            UsQuotaExhaustedMonth = "";
            RawConfigPath = "";
            RuntimeConfigPath = "";
            Mode = "rule";
            TunEnabled = true;
            StrictRoute = true;
            DisableSystemProxy = true;
            AutoHealEnabled = true;
            BlockQuic = true;
            AutoStartEnabled = true;
            AllowLan = false;
            LockTaiwanDefault = false;
            EnableHabitLearning = true;

            OnDemandWifiDirect = false;
            TrustedWifiSsids = "";
            TestTargetMode = "cloudflare";
            ModuleAiGoogle = true;
            ModuleVideoAirport = true;
            ModuleCnDirect = true;
            ModulePrivacyBlock = false;

            Language = "zh-CN";
            ThemeMode = "glass";
            GlassDefaultApplied = true;
            AutoUpdateEnabled = true;
            GitHubRepo = IsPrivateEdition ? "" : "xg2008/CareyClash";
            NodePriorityOrder = "HK,JP,SG,TW,US,GB,DE,KR";

            EnableHighAvailRelay = true;
            KillSwitchEnabled = false;
            AiIpGuardEnabled = false;
            LockedAiExitIp = "";
            ServerAlwaysOnMode = false;
            SovereigntyGuardEnabled = true;

            DnsPort = 1053;
            MixedPort = 27890;
            ControllerPort = 29090;
            ServicePort = 29091;
            EmergencyPort = 29092;
            ControllerSecret = Guid.NewGuid().ToString("N");
            PrimaryGroupName = "CareyProxy";
            DefaultTaiwanNode = "";
            LastSelectedNode = "";
            LastUpdatedUtc = "";
            LastWeeklySuggestionUtc = "";
            CustomSingleNodes = new List<string>();
            CustomRules = new List<string>();
        }
    }

    public class RecommendedNode
    {
        public string Name { get; set; }
        public int Delay { get; set; }
        public string Tag { get; set; }
        public string ReliabilityText { get; set; }
        public int HistoryTotal { get; set; }
        public int HistoryFails { get; set; }

        public RecommendedNode()
        {
            Name = "";
            Delay = 0;
            Tag = "";
            ReliabilityText = "";
        }
    }

    public class DaemonStatus
    {
        public PendingConfigConfirm pendingConfirm {get;set;}
        public int netwatchAnomalyCount {get;set;}
        public bool WarpEmergencyEnabled {get;set;}
        public bool ServiceReachable { get; set; }
        public bool CoreRunning { get; set; }
        public int CorePid { get; set; }
        public bool TunEnabled { get; set; }
        public bool AutoHealEnabled { get; set; }
        public string Mode { get; set; }
        public string PrimaryGroup { get; set; }
        public string AiGroup { get; set; }
        public string ActiveAiNode { get; set; }
        public string ActiveWifiSsid { get; set; }
        public bool WifiBypassActive { get; set; }
        public string LastHealTime { get; set; }
        public string LastHealReason { get; set; }
        public int HealCount { get; set; }
        public string HealthState { get; set; }
        public string LastError { get; set; }
        public string DownloadRecovery { get; set; }
        public string DefaultTaiwanNode { get; set; }
        public bool AiHealthy { get; set; }
        public string AiExitIp { get; set; }
        public bool AiIpDriftDetected { get; set; }
        public string AiIpDriftMessage { get; set; }
        public bool KillSwitchActive { get; set; }
        public string LastTakeoverReason { get; set; }
        public int TakeoverCount { get; set; }

        public DaemonStatus()
        {
            Mode = "rule";
            PrimaryGroup = "CareyProxy";
            AiGroup = "CareyAI";
            ActiveAiNode = "";
            ActiveWifiSsid = "";
            WifiBypassActive = false;
            LastHealTime = "--:--";
            LastHealReason = "待命";
            HealthState = "idle";
            LastError = "";
            DefaultTaiwanNode = "";
            AiHealthy = true;
            AiExitIp = "--";
            AiIpDriftDetected = false;
            AiIpDriftMessage = "";
            KillSwitchActive = false;
            LastTakeoverReason = "";
            TakeoverCount = 0;
        }
    }

    public class ProxyNodeInfo
    {
        public string Name { get; set; }
        public string Type { get; set; }
        public int Delay { get; set; }
        public bool IsGroup { get; set; }

        public ProxyNodeInfo()
        {
            Name = "";
            Type = "";
            Delay = -1;
            IsGroup = false;
        }
    }

    public class RecentDomainItem
    {
        public string Host { get; set; }
        public string Route { get; set; }
        public int Hits { get; set; }

        public RecentDomainItem()
        {
            Host = "";
            Route = "";
        }
    }

    public class NodeTestSample
    {
        public string TimestampUtc { get; set; }
        public int DelayMs { get; set; }
        public bool Success { get; set; }
        public string Source { get; set; }

        public NodeTestSample()
        {
            TimestampUtc = "";
            Source = "";
        }
    }

    public class NodeHistoryDatabase
    {
        public Dictionary<string, List<NodeTestSample>> Records { get; set; }
        public string LastSavedUtc { get; set; }

        public NodeHistoryDatabase()
        {
            Records = new Dictionary<string, List<NodeTestSample>>(StringComparer.Ordinal);
            LastSavedUtc = "";
        }
    }

    public class NodeReliabilityStats
    {
        public int TotalCount { get; set; }
        public int FailCount { get; set; }
        public int SuccessCount { get; set; }
        public double FailRate { get; set; }
        public int AvgSuccessDelay { get; set; }
        public string Label { get; set; }

        public NodeReliabilityStats()
        {
            Label = "";
        }
    }

    public class DomainHabitEntry
    {
        public string Host { get; set; }
        public int Hits { get; set; }
        public int ProxyHits { get; set; }
        public int DirectHits { get; set; }
        public string LastSeenUtc { get; set; }

        public DomainHabitEntry()
        {
            Host = "";
            LastSeenUtc = "";
        }
    }

    public class HabitDatabase
    {
        public Dictionary<string, DomainHabitEntry> Domains { get; set; }
        public string LastSavedUtc { get; set; }

        public HabitDatabase()
        {
            Domains = new Dictionary<string, DomainHabitEntry>(StringComparer.OrdinalIgnoreCase);
            LastSavedUtc = "";
        }
    }

    public class RuleSuggestion
    {
        public string RuleLine { get; set; }
        public string Reason { get; set; }

        public RuleSuggestion()
        {
            RuleLine = "";
            Reason = "";
        }
    }

    public class ClaudeCheckResult
    {
        public bool CoreRunning { get; set; }
        public bool ServiceRunning { get; set; }
        public bool ClaudeReachable { get; set; }
        public int ClaudeLatencyMs { get; set; }
        public string ExitIp { get; set; }
        public string ExitRegion { get; set; }
        public bool RegionAllowedForClaude { get; set; }
        public bool NodeLocked { get; set; }
        public string CurrentNodeName { get; set; }
        public bool TunOn { get; set; }
        public bool StrictRouteOn { get; set; }
        public bool SystemProxyOff { get; set; }
        public bool BlockQuicOn { get; set; }
        public bool BrowserDohSafe { get; set; }
        public int BrowserCount { get; set; }
        public string BrowserDohSummary { get; set; }
        public bool Ipv6DisabledSafe { get; set; }
        public string Ipv6Summary { get; set; }
        public bool KillSwitchActive { get; set; }
        public string KillSwitchSummary { get; set; }
        public bool AiIpGuardSafe { get; set; }
        public string AiIpGuardSummary { get; set; }
        public string CheckedAt { get; set; }

        public ClaudeCheckResult()
        {
            ExitIp = "--";
            ExitRegion = "--";
            CurrentNodeName = "";
            BrowserDohSafe = true;
            BrowserCount = 0;
            BrowserDohSummary = "未检测到浏览器";
            Ipv6DisabledSafe = false;
            Ipv6Summary = "未检测";
            KillSwitchActive = false;
            KillSwitchSummary = "未开启";
            AiIpGuardSafe = false;
            AiIpGuardSummary = "未锁定";
            CheckedAt = "--:--";
        }
    }

    public static class AppPaths
    {
        public static string BaseDir { get { return AppDomain.CurrentDomain.BaseDirectory; } }

        public static string DataDir
        {
            get
            {
                string dir = Path.Combine(BaseDir, "data");
                if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
                return dir;
            }
        }

        public static string AssetsDir { get { return Path.Combine(BaseDir, "assets"); } }
        public static string IconPath { get { return Path.Combine(AssetsDir, "careyclash.ico"); } }
        public static string CoreExePath { get { return Path.Combine(Path.Combine(BaseDir, "core"), "mihomo.exe"); } }
        public static string SettingsPath { get { return Path.Combine(DataDir, "settings.json"); } }
        public static string RawSubscriptionPath { get { return Path.Combine(DataDir, "subscription_raw.yaml"); } }
        public static string GoogleSubPath { get { return Path.Combine(DataDir, "google_sub_raw.yaml"); } }
        public static string RuntimeConfigPath { get { return Path.Combine(DataDir, "runtime_config.yaml"); } }
        public static string HabitDbPath { get { return Path.Combine(DataDir, "habit_stats.json"); } }
        public static string NodeHistoryPath { get { return Path.Combine(DataDir, "node_history.json"); } }
        public static string ServiceLogPath { get { return Path.Combine(DataDir, "service.log"); } }
        public static string CoreLogPath { get { return Path.Combine(DataDir, "mihomo.log"); } }
        public static string KillSwitchMarkerPath { get { return Path.Combine(DataDir, "killswitch.active"); } }
        public static string EmergencyTokenPath { get { return Path.Combine(BaseDir, "emergency_token.txt"); } }
        public static string ScriptsDir { get { return Path.Combine(BaseDir, "scripts"); } }
    }

    public static class SettingsStore
    {
        private static readonly object FileLock = new object();

        public static AppSettings Load()
        {
            lock (FileLock)
            {
                try
                {
                    if (File.Exists(AppPaths.SettingsPath))
                    {
                        string json = File.ReadAllText(AppPaths.SettingsPath, System.Text.Encoding.UTF8);
                        var ser = new JavaScriptSerializer();
                        var obj = ser.Deserialize<AppSettings>(json);
                        if (obj != null)
                        {
                            if (obj.CustomAgentRules == null) obj.CustomAgentRules = new List<CustomAgentRule>();
                            if (obj.CustomSingleNodes == null) obj.CustomSingleNodes = new List<string>();
                            if (obj.CustomRules == null) obj.CustomRules = new List<string>();
                            if (string.IsNullOrEmpty(obj.SubscriptionUrl)) obj.SubscriptionUrl = AppSettings.DefaultBuiltInSubUrl;
                            if (obj.GoogleLandingSubUrl == null) obj.GoogleLandingSubUrl = AppSettings.DefaultGoogleSubUrl;
                            if (string.IsNullOrEmpty(obj.AiGroupName)) obj.AiGroupName = "CareyAI";
                            if (string.IsNullOrEmpty(obj.SubscriptionName) || obj.SubscriptionName == "未导入订阅") obj.SubscriptionName = "AI + 下载双代理通道";
                            if (obj.MixedPort <= 0) obj.MixedPort = 27890;
                            if (obj.ControllerPort <= 0) obj.ControllerPort = 29090;
                            if (obj.ServicePort <= 0) obj.ServicePort = 29091;
                            if (obj.EmergencyPort <= 0) obj.EmergencyPort = 29092;
                            if (string.IsNullOrWhiteSpace(obj.ControllerSecret) || !new HashSet<string>(ser.Deserialize<Dictionary<string, object>>(json).Keys,StringComparer.OrdinalIgnoreCase).Contains("ControllerSecret"))
                            {
                                obj.ControllerSecret = Guid.NewGuid().ToString("N");
                                Save(obj);
                            }
                            if (string.IsNullOrEmpty(obj.Mode)) obj.Mode = "rule";
                            if (string.IsNullOrEmpty(obj.PrimaryGroupName)) obj.PrimaryGroupName = "CareyProxy";

                            if (string.IsNullOrWhiteSpace(obj.DefaultAiNode)) obj.DefaultAiNode = "";
                            if (string.IsNullOrWhiteSpace(obj.DefaultDownloadNode))
                                obj.DefaultDownloadNode = obj.DefaultTaiwanNode ?? "";
                            if (String.IsNullOrEmpty(obj.DefaultTaiwanNode)) obj.DefaultTaiwanNode = obj.DefaultDownloadNode;
                            if (obj.TrustedWifiSsids == null) obj.TrustedWifiSsids = "";
                            if (string.IsNullOrEmpty(obj.TestTargetMode)) obj.TestTargetMode = "cloudflare";
                            if (obj.UsQuotaExhaustedMonth == null) obj.UsQuotaExhaustedMonth = "";
                            if (obj.LockedAiExitIp == null) obj.LockedAiExitIp = "";
                            if (!obj.GlassDefaultApplied)
                            {
                                obj.ThemeMode = "glass";
                                obj.GlassDefaultApplied = true;
                            }
                            if (string.IsNullOrWhiteSpace(obj.ThemeMode)) obj.ThemeMode = "glass";
                            obj.SavedValues=ser.Deserialize<Dictionary<string,object>>(ser.Serialize(obj));
                            return obj;
                        }
                    }
                }
                catch { }
                var def = new AppSettings();
                def.RawConfigPath = AppPaths.RawSubscriptionPath;
                def.RuntimeConfigPath = AppPaths.RuntimeConfigPath;
                // Publish a complete, per-install controller credential before the UI and service start.
                if (!File.Exists(AppPaths.SettingsPath))
                {
                    string tmp = AppPaths.SettingsPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
                    try
                    {
                        File.WriteAllText(tmp, new JavaScriptSerializer().Serialize(def), System.Text.Encoding.UTF8);
                        try { File.Move(tmp, AppPaths.SettingsPath); }
                        catch (IOException) { if (File.Exists(AppPaths.SettingsPath)) return Load(); throw; }
                    }
                    finally { if (File.Exists(tmp)) File.Delete(tmp); }
                }
                return def;
            }
        }

        public static void SaveDefaultNode(AppSettings settings, bool ai, string target)
        {
            lock (FileLock)
            {
                string previous = ai ? settings.DefaultAiNode : settings.DefaultDownloadNode;
                string selected = ai ? settings.AiSelectedNode : settings.LastSelectedNode;
                try
                {
                    if (ai) settings.DefaultAiNode = settings.AiSelectedNode = target;
                    else settings.DefaultDownloadNode = settings.DefaultTaiwanNode = settings.LastSelectedNode = target;
                    Save(settings);
                }
                catch
                {
                    if (ai) { settings.DefaultAiNode = previous; settings.AiSelectedNode = selected; }
                    else { settings.DefaultDownloadNode = settings.DefaultTaiwanNode = previous; settings.LastSelectedNode = selected; }
                    throw;
                }
            }
        }

        static FileStream WriteLock()
        {
            for(int i=0;;i++){
                try{return File.Open(AppPaths.SettingsPath+".lock",FileMode.OpenOrCreate,FileAccess.ReadWrite,FileShare.None);}
                catch(IOException){if(i>=100)throw;System.Threading.Thread.Sleep(20);}
            }
        }

        public static void Save(AppSettings settings)
        {
            lock (FileLock)
            using (WriteLock())
            {
                var ser = new JavaScriptSerializer();
                var values = ser.Deserialize<Dictionary<string, object>>(ser.Serialize(settings));
                if (File.Exists(AppPaths.SettingsPath))
                {
                    var previous = ser.Deserialize<Dictionary<string, object>>(File.ReadAllText(AppPaths.SettingsPath));
                    var known = new HashSet<string>(values.Keys, StringComparer.OrdinalIgnoreCase);
                    // A stale tray window must never re-grant revoked leases or erase newer agent rules.
                    var baseline=settings.SavedValues;
                    foreach (var item in previous) {
                        if (!known.Contains(item.Key)) values[item.Key] = item.Value;
                        else if(baseline!=null && baseline.ContainsKey(item.Key) &&
                            ser.Serialize(baseline[item.Key])==ser.Serialize(values[item.Key]))values[item.Key]=item.Value;
                    }
                }
                string json = ser.Serialize(values);
                // Readers in the service and the UI must see either the old or the new complete JSON.
                string path = AppPaths.SettingsPath;
                string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                try
                {
                    File.WriteAllText(temp, json, System.Text.Encoding.UTF8);
                    if (File.Exists(path)) File.Replace(temp, path, null);
                    else File.Move(temp, path);
                    var merged=ser.Deserialize<AppSettings>(json);
                    foreach(var prop in typeof(AppSettings).GetProperties())
                        if(prop.CanWrite)prop.SetValue(settings,prop.GetValue(merged,null),null);
                    settings.SavedValues=values;
                }
                finally { if (File.Exists(temp)) File.Delete(temp); }
            }
        }
    }

    public static class HabitStore
    {
        private static readonly object DbLock = new object();

        public static HabitDatabase Load()
        {
            lock (DbLock)
            {
                try
                {
                    if (File.Exists(AppPaths.HabitDbPath))
                    {
                        string json = File.ReadAllText(AppPaths.HabitDbPath, System.Text.Encoding.UTF8);
                        var ser = new JavaScriptSerializer();
                        ser.MaxJsonLength = 8 * 1024 * 1024;
                        var db = ser.Deserialize<HabitDatabase>(json);
                        if (db != null)
                        {
                            if (db.Domains == null) db.Domains = new Dictionary<string, DomainHabitEntry>(StringComparer.OrdinalIgnoreCase);
                            return db;
                        }
                    }
                }
                catch { }
                return new HabitDatabase();
            }
        }

        public static void Save(HabitDatabase db)
        {
            lock (DbLock)
            {
                try
                {
                    db.LastSavedUtc = DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm:ss");
                    var ser = new JavaScriptSerializer();
                    ser.MaxJsonLength = 8 * 1024 * 1024;
                    File.WriteAllText(AppPaths.HabitDbPath, ser.Serialize(db), System.Text.Encoding.UTF8);
                }
                catch { }
            }
        }
    }

    public static class NodeHistoryStore
    {
        private static readonly object HistLock = new object();
        private const int RetentionDays = 14;
        private const int MaxSamplesPerNode = 80;

        public static NodeHistoryDatabase Load()
        {
            lock (HistLock)
            {
                try
                {
                    if (File.Exists(AppPaths.NodeHistoryPath))
                    {
                        string json = File.ReadAllText(AppPaths.NodeHistoryPath, System.Text.Encoding.UTF8);
                        var ser = new JavaScriptSerializer();
                        ser.MaxJsonLength = 8 * 1024 * 1024;
                        var db = ser.Deserialize<NodeHistoryDatabase>(json);
                        if (db != null)
                        {
                            if (db.Records == null) db.Records = new Dictionary<string, List<NodeTestSample>>(StringComparer.Ordinal);
                            return db;
                        }
                    }
                }
                catch { }
                return new NodeHistoryDatabase();
            }
        }

        public static void Save(NodeHistoryDatabase db)
        {
            lock (HistLock)
            {
                try
                {
                    db.LastSavedUtc = DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm:ss");
                    var ser = new JavaScriptSerializer();
                    ser.MaxJsonLength = 8 * 1024 * 1024;
                    File.WriteAllText(AppPaths.NodeHistoryPath, ser.Serialize(db), System.Text.Encoding.UTF8);
                }
                catch { }
            }
        }

        public static void RecordSingle(string nodeName, int delayMs, bool success, string source)
        {
            if (string.IsNullOrEmpty(nodeName)) return;
            var batch = new Dictionary<string, int>(StringComparer.Ordinal);
            batch[nodeName] = success ? delayMs : 0;
            RecordBatch(batch, source);
        }

        public static void RecordBatch(Dictionary<string, int> nodeDelays, string source)
        {
            if (nodeDelays == null || nodeDelays.Count == 0) return;
            lock (HistLock)
            {
                var db = Load();
                DateTime nowUtc = DateTime.UtcNow;
                string nowStr = nowUtc.ToString("yyyy-MM-dd HH:mm:ss");
                DateTime cutoff = nowUtc.AddDays(-RetentionDays);

                foreach (var kv in nodeDelays)
                {
                    if (string.IsNullOrEmpty(kv.Key)) continue;
                    List<NodeTestSample> list;
                    if (!db.Records.TryGetValue(kv.Key, out list) || list == null)
                    {
                        list = new List<NodeTestSample>();
                        db.Records[kv.Key] = list;
                    }

                    bool ok = kv.Value > 0 && kv.Value < 1800;
                    list.Add(new NodeTestSample
                    {
                        TimestampUtc = nowStr,
                        DelayMs = kv.Value > 0 ? kv.Value : 0,
                        Success = ok,
                        Source = source ?? ""
                    });

                    var kept = new List<NodeTestSample>();
                    for (int i = 0; i < list.Count; i++)
                    {
                        DateTime dt;
                        if (DateTime.TryParse(list[i].TimestampUtc, out dt))
                        {
                            if (dt >= cutoff) kept.Add(list[i]);
                        }
                        else kept.Add(list[i]);
                    }
                    if (kept.Count > MaxSamplesPerNode)
                    {
                        kept = kept.GetRange(kept.Count - MaxSamplesPerNode, MaxSamplesPerNode);
                    }
                    db.Records[kv.Key] = kept;
                }

                Save(db);
            }
        }

        public static NodeReliabilityStats GetTenDayStats(NodeHistoryDatabase db, string nodeName)
        {
            var stats = new NodeReliabilityStats();
            if (db == null || db.Records == null || string.IsNullOrEmpty(nodeName)) return stats;

            List<NodeTestSample> list;
            if (!db.Records.TryGetValue(nodeName, out list) || list == null || list.Count == 0)
            {
                stats.Label = "";
                return stats;
            }

            DateTime cutoff = DateTime.UtcNow.AddDays(-10);
            int total = 0;
            int fails = 0;
            long sumSuccessDelay = 0;

            foreach (var s in list)
            {
                DateTime dt;
                if (DateTime.TryParse(s.TimestampUtc, out dt) && dt < cutoff) continue;
                total++;
                bool ok = s.Success && s.DelayMs > 0 && s.DelayMs < 1800;
                if (ok) sumSuccessDelay += s.DelayMs;
                else fails++;
            }

            stats.TotalCount = total;
            stats.FailCount = fails;
            stats.SuccessCount = total - fails;
            stats.FailRate = total > 0 ? ((double)fails / total) : 0.0;
            stats.AvgSuccessDelay = stats.SuccessCount > 0 ? (int)(sumSuccessDelay / stats.SuccessCount) : 0;

            if (total > 0)
            {
                if (stats.FailRate >= 0.4)
                    stats.Label = string.Format("10日稳 {0}/{1}·降权", stats.SuccessCount, total);
                else
                    stats.Label = string.Format("10日稳 {0}/{1}", stats.SuccessCount, total);
            }
            return stats;
        }
    }

    public static class NodeScorer
    {
        public static bool IsRealNode(string name, string type)
        {
            if (string.IsNullOrWhiteSpace(name) || IsInfoNode(name)) return false;
            switch (name.ToUpperInvariant())
            {
                case "GLOBAL": case "DIRECT": case "REJECT": case "REJECT-DROP": case "PASS": case "COMPATIBLE": return false;
            }
            switch ((type ?? "").ToUpperInvariant())
            {
                case "SELECTOR": case "URLTEST": case "FALLBACK": case "LOADBALANCE": case "RELAY":
                case "DIRECT": case "REJECT": case "REJECTDROP": case "PASS": case "COMPATIBLE": return false;
            }
            return true;
        }

        public static bool IsInfoNode(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            string[] kw = new[]
            {
                "剩余流量", "剩餘流量", "套餐到期", "到期时间", "到期時間", "距离下次",
                "重置剩余", "流量重置", "官网", "官網", "最新网址", "防失联", "过期", "過期",
                "剩余", "到期", "套餐", "客服", "群组", "订阅", "Traffic", "Expire", "Expired", "Reset"
            };
            for (int i = 0; i < kw.Length; i++)
            {
                if (name.IndexOf(kw[i], StringComparison.OrdinalIgnoreCase) >= 0) return true;
            }
            return false;
        }

        public static bool IsHongKongNode(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            return name.Contains("🇭🇰") || name.Contains("香港") ||
                   name.IndexOf("Hong Kong", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   name.IndexOf("HongKong", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   ContainsCountryCode(name, "HK");
        }

        public static int RegionRank(string name)
        {
            if (IsHongKongNode(name)) return 0;
            if (IsJapanNode(name)) return 1;
            if (IsSingaporeNode(name)) return 2;
            if (IsTaiwanNode(name)) return 3;
            return 4;
        }

        public static bool IsDownloadNode(string name)
        {
            return IsRealNode(name, null) && RegionRank(name) < 3;
        }

        public static string FixedAiNode(AppSettings settings, List<string> nodes)
        {
            string pin = string.IsNullOrEmpty(settings.DefaultAiNode) ? settings.AiSelectedNode : settings.DefaultAiNode;
            if (!string.IsNullOrEmpty(pin)) return nodes.Contains(pin) ? pin : "REJECT";
            var sg = nodes.FindAll(IsSingaporeNode);
            sg.Sort(StringComparer.Ordinal);
            return sg.Count > 0 ? sg[0] : "REJECT";
        }

        public static bool IsTaiwanNode(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            return name.Contains("🇹🇼") || name.Contains("台湾") || name.Contains("台灣") ||
                   name.IndexOf("Taiwan", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   ContainsCountryCode(name, "TW");
        }

        public static bool IsJapanNode(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            return name.Contains("🇯🇵") || name.Contains("日本") || name.Contains("东京") || name.Contains("東京") ||
                   name.Contains("大阪") || name.IndexOf("Japan", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   name.IndexOf("Tokyo", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   name.IndexOf("Osaka", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   ContainsCountryCode(name, "JP");
        }

        public static bool IsSingaporeNode(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            return name.Contains("🇸🇬") || name.Contains("新加坡") || name.Contains("狮城") || name.Contains("獅城") ||
                   name.IndexOf("Singapore", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   ContainsCountryCode(name, "SG");
        }

        public static bool IsUsNode(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            return name.Contains("美国") || name.Contains("美國") || name.Contains("洛杉矶") ||
                   name.Contains("圣何塞") || name.Contains("硅谷") || name.Contains("纽约") ||
                   name.Contains("西雅图") || name.Contains("达拉斯") ||
                   name.IndexOf("United States", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   name.IndexOf("America", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   ContainsCountryCode(name, "US") || ContainsCountryCode(name, "USA");
        }

        public static bool IsClaudeFriendly(string name)
        {
            if (string.IsNullOrEmpty(name)) return false;
            string n = name.ToLowerInvariant();
            if (n.Contains("香港") || n.Contains("hong kong") || ContainsCountryCode(name, "HK") ||
                n.Contains("俄罗斯") || n.Contains("俄") || ContainsCountryCode(name, "RU") ||
                n.Contains("中国") || n.Contains("澳門") || n.Contains("澳门") ||
                n.Contains("直连") || n.Contains("direct") || n.Contains("reject") ||
                n.Contains("剩余流量") || n.Contains("到期") || n.Contains("官网") || n.Contains("网址"))
            {
                return false;
            }
            return true;
        }

        private static bool ContainsCountryCode(string name, string code)
        {
            if (string.IsNullOrEmpty(name) || string.IsNullOrEmpty(code)) return false;
            int idx = name.IndexOf(code, StringComparison.OrdinalIgnoreCase);
            while (idx >= 0)
            {
                bool leftOk = idx == 0 || !char.IsLetter(name[idx - 1]);
                int end = idx + code.Length;
                bool rightOk = end >= name.Length || !char.IsLetter(name[end]);
                if (leftOk && rightOk) return true;
                idx = name.IndexOf(code, idx + 1, StringComparison.OrdinalIgnoreCase);
            }
            return false;
        }

        public static string GetBackupRegionTag(string name)
        {
            return IsHongKongNode(name) ? "香港" : IsJapanNode(name) ? "日本" : IsSingaporeNode(name) ? "新加坡" : "其他";
        }

        public static int ComputeBackupScore(string name, int currentDelay, NodeReliabilityStats stats)
        {
            int regionBase = RegionRank(name) * 100000;
            int effectiveDelay = currentDelay > 0 ? currentDelay : 3000;
            if (stats != null && stats.AvgSuccessDelay > 0 && currentDelay > 0)
            {
                effectiveDelay = (int)(currentDelay * 0.6 + stats.AvgSuccessDelay * 0.4);
            }

            int historyPenalty = 0;
            if (stats != null && stats.TotalCount > 0)
            {
                historyPenalty += (int)(stats.FailRate * 1600.0);
                historyPenalty += stats.FailCount * 120;
                if (stats.TotalCount >= 2 && stats.FailCount == 0)
                {
                    historyPenalty -= 80;
                }
            }

            return regionBase + effectiveDelay + historyPenalty;
        }

        public static int ComputeTaiwanScore(int currentDelay, NodeReliabilityStats stats)
        {
            int effectiveDelay = currentDelay > 0 ? currentDelay : 3000;
            int penalty = 0;
            if (stats != null && stats.TotalCount > 0)
            {
                penalty += (int)(stats.FailRate * 1600.0) + stats.FailCount * 120;
                if (stats.TotalCount >= 2 && stats.FailCount == 0) penalty -= 80;
            }
            return effectiveDelay + penalty;
        }

        public static string GetProbeUrl(AppSettings settings)
        {
            if (settings != null && string.Equals(settings.TestTargetMode, "claude", StringComparison.OrdinalIgnoreCase))
            {
                return "https://claude.ai/cdn-cgi/trace";
            }
            return "http://cp.cloudflare.com/generate_204";
        }

        public static List<RecommendedNode> BuildTop5FromNodes(List<ProxyNodeInfo> nodes, string excludeDefaultTaiwanNode)
        {
            var result = new List<RecommendedNode>();
            if (nodes == null || nodes.Count == 0) return result;

            var histDb = NodeHistoryStore.Load();
            var candidates = new List<RecommendedNode>();
            var scores = new Dictionary<string, int>(StringComparer.Ordinal);

            foreach (var n in nodes)
            {
                if (n == null || n.IsGroup || string.IsNullOrEmpty(n.Name)) continue;
                if (!IsDownloadNode(n.Name)) continue;
                if (!string.IsNullOrEmpty(excludeDefaultTaiwanNode) && string.Equals(n.Name, excludeDefaultTaiwanNode, StringComparison.Ordinal))
                    continue;
                if (n.Delay <= 0) continue;

                var stats = NodeHistoryStore.GetTenDayStats(histDb, n.Name);
                int score = ComputeBackupScore(n.Name, n.Delay, stats);
                var rec = new RecommendedNode
                {
                    Name = n.Name,
                    Delay = n.Delay,
                    Tag = GetBackupRegionTag(n.Name),
                    ReliabilityText = stats.Label,
                    HistoryTotal = stats.TotalCount,
                    HistoryFails = stats.FailCount
                };
                candidates.Add(rec);
                scores[n.Name] = score;
            }

            candidates.Sort(delegate(RecommendedNode a, RecommendedNode b)
            {
                return scores[a.Name].CompareTo(scores[b.Name]);
            });

            for (int i = 0; i < candidates.Count && i < 5; i++) result.Add(candidates[i]);
            return result;
        }
    }
}
