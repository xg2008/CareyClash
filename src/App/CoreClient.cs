using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using CareyClash.Shared;

namespace CareyClash.App
{
    public class PipelineHealth
    {
        public bool AppToCoreOk { get; set; }
        public bool CoreToProxyOk { get; set; }
        public bool CompetingProxyDetected { get; set; }
        public string CompetingProxyName { get; set; }
        public string AppToCoreIssueTitle { get; set; }
        public string AppToCoreIssueDetail { get; set; }
        public string AppToCoreFixAction { get; set; }
        public string CoreToProxyIssueTitle { get; set; }
        public string CoreToProxyIssueDetail { get; set; }
        public string CoreToProxyFixAction { get; set; }
        public bool EffectivelyConnected { get { return AppToCoreOk && CoreToProxyOk && !CompetingProxyDetected; } }
    }

    public class CoreClient
    {
        private Process _localCoreProc;
        private readonly object _localLock = new object();

        [DllImport("wininet.dll", SetLastError = true)]
        private static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);

        private static Uri BuildLoopbackUri(int port, string pathAndQuery)
        {
            var ub = new UriBuilder("http", IPAddress.Loopback.ToString(), port);
            int qIdx = pathAndQuery.IndexOf('?');
            if (qIdx >= 0) { ub.Path = pathAndQuery.Substring(0, qIdx); ub.Query = pathAndQuery.Substring(qIdx + 1); }
            else ub.Path = pathAndQuery;
            return ub.Uri;
        }

        public bool IsWindowsSystemProxyEnabled()
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Internet Settings", false))
                {
                    if (key != null)
                    {
                        object val = key.GetValue("ProxyEnable", 0);
                        int iv;
                        if (val != null && int.TryParse(val.ToString(), out iv)) return iv != 0;
                    }
                }
            }
            catch { }
            return false;
        }

        public void DisableWindowsSystemProxy()
        {
            try
            {
                using (var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Internet Settings", true))
                {
                    if (key != null) key.SetValue("ProxyEnable", 0, RegistryValueKind.DWord);
                }
                InternetSetOption(IntPtr.Zero, 39, IntPtr.Zero, 0);
                InternetSetOption(IntPtr.Zero, 37, IntPtr.Zero, 0);
            }
            catch { }
        }

        public string GetCurrentWifiSsid()
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = "netsh.exe",
                    Arguments = "wlan show interfaces",
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    StandardOutputEncoding = Encoding.UTF8
                };
                using (var p = Process.Start(psi))
                {
                    string output = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(2000);
                    foreach (string rawLine in output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        string line = rawLine.Trim();
                        if (line.StartsWith("SSID", StringComparison.OrdinalIgnoreCase) && !line.StartsWith("BSSID", StringComparison.OrdinalIgnoreCase))
                        {
                            int colon = line.IndexOf(':');
                            if (colon > 0) return line.Substring(colon + 1).Trim();
                        }
                    }
                }
            }
            catch { }
            return "";
        }

        public DaemonStatus GetDaemonStatus(AppSettings settings)
        {
            try
            {
                string json = HttpRequest("GET", BuildLoopbackUri(settings.ServicePort, "/status"), null, null, 1500);
                var ser = new JavaScriptSerializer();
                var st = ser.Deserialize<DaemonStatus>(json);
                if (st != null)
                {
                    st.ServiceReachable = true;
                    if (st.RecommendedNodes == null) st.RecommendedNodes = new List<RecommendedNode>();
                    return st;
                }
            }
            catch { }

            var local = new DaemonStatus();
            local.ServiceReachable = false;
            local.CoreRunning = IsLocalCoreAlive() || ProbeMihomoDirect(settings);
            local.TunEnabled = settings.TunEnabled;
            local.AutoHealEnabled = settings.AutoHealEnabled;
            local.Mode = settings.Mode;
            local.PrimaryGroup = settings.PrimaryGroupName;
            local.AiGroup = settings.AiGroupName;
            local.ActiveAiNode = settings.AiSelectedNode ?? "";
            local.HealthState = local.CoreRunning ? "ok" : "stopped";
            local.LastHealReason = local.CoreRunning ? "本地直连模式" : "待命";
            local.AiHealthy = local.CoreRunning;
            local.AiExitIp = "--";
            local.KillSwitchActive = File.Exists(AppPaths.KillSwitchMarkerPath);
            return local;
        }

        public void ReadOfflineNodesFromYaml(AppSettings settings, out List<ProxyNodeInfo> airportNodes, out List<ProxyNodeInfo> aiNodes)
        {
            airportNodes = new List<ProxyNodeInfo>();
            aiNodes = new List<ProxyNodeInfo>();
            try
            {
                string path = AppPaths.RuntimeConfigPath;
                if (!File.Exists(path)) return;
                string[] lines = File.ReadAllLines(path, Encoding.UTF8);

                var allNames = new List<string>();
                var aiNameSet = new HashSet<string>(StringComparer.Ordinal);
                string aiGroupName = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;

                bool inProxies = false;
                bool inGroups = false;
                bool inAiGroup = false;
                bool inAiProxiesList = false;

                for (int i = 0; i < lines.Length; i++)
                {
                    string raw = lines[i];
                    string trim = raw.Trim();
                    if (trim.Length == 0 || trim.StartsWith("#")) continue;

                    if (raw.Length > 0 && !char.IsWhiteSpace(raw[0]))
                    {
                        inProxies = trim.StartsWith("proxies:");
                        inGroups = trim.StartsWith("proxy-groups:");
                        inAiGroup = false;
                        inAiProxiesList = false;
                        continue;
                    }

                    if (inProxies)
                    {
                        string nm = ExtractYamlNameField(trim);
                        if (!string.IsNullOrEmpty(nm) && !NodeScorer.IsInfoNode(nm) && !allNames.Contains(nm)) allNames.Add(nm);
                    }
                    else if (inGroups)
                    {
                        if (trim.StartsWith("- "))
                        {
                            string grpNm = ExtractYamlNameField(trim);
                            if (!string.IsNullOrEmpty(grpNm))
                            {
                                inAiGroup = string.Equals(grpNm, aiGroupName, StringComparison.OrdinalIgnoreCase);
                                inAiProxiesList = false;
                            }
                            else if (inAiGroup && inAiProxiesList)
                            {
                                string item = trim.Substring(2).Trim().Trim('"', '\'');
                                if (!string.IsNullOrEmpty(item) && item != "DIRECT" && item != "REJECT" && !string.Equals(item, settings.PrimaryGroupName, StringComparison.OrdinalIgnoreCase))
                                {
                                    aiNameSet.Add(item);
                                }
                            }
                        }
                        else if (inAiGroup)
                        {
                            if (trim.StartsWith("proxies:"))
                            {
                                inAiProxiesList = true;
                                int lb = trim.IndexOf('[');
                                int rb = trim.LastIndexOf(']');
                                if (lb >= 0 && rb > lb)
                                {
                                    string inside = trim.Substring(lb + 1, rb - lb - 1);
                                    foreach (string part in inside.Split(','))
                                    {
                                        string item = part.Trim().Trim('"', '\'');
                                        if (!string.IsNullOrEmpty(item) && item != "DIRECT" && item != "REJECT" && !string.Equals(item, settings.PrimaryGroupName, StringComparison.OrdinalIgnoreCase))
                                            aiNameSet.Add(item);
                                    }
                                    inAiProxiesList = false;
                                }
                            }
                            else if (trim.StartsWith("name:"))
                            {
                                string grpNm = ExtractYamlNameField(trim);
                                inAiGroup = string.Equals(grpNm, aiGroupName, StringComparison.OrdinalIgnoreCase);
                                inAiProxiesList = false;
                            }
                            else if (!trim.StartsWith("-"))
                            {
                                inAiProxiesList = false;
                            }
                        }
                    }
                }

                bool singleSubReuse = ConfigBuilder.IsSingleSubscriptionReuseMode(settings);
                if (singleSubReuse)
                {
                    foreach (string nm in allNames)
                    {
                        airportNodes.Add(new ProxyNodeInfo { Name = nm, Delay = -1, IsGroup = false });
                        if (aiNameSet.Count == 0 || aiNameSet.Contains(nm))
                        {
                            aiNodes.Add(new ProxyNodeInfo { Name = nm, Delay = -1, IsGroup = false });
                        }
                    }
                }
                else
                {
                    foreach (string nm in allNames)
                    {
                        if (aiNameSet.Contains(nm))
                        {
                            aiNodes.Add(new ProxyNodeInfo { Name = nm, Delay = -1, IsGroup = false });
                        }
                        else
                        {
                            airportNodes.Add(new ProxyNodeInfo { Name = nm, Delay = -1, IsGroup = false });
                        }
                    }
                }
                if (aiNodes.Count == 0 && aiNameSet.Count > 0)
                {
                    foreach (string nm in aiNameSet)
                    {
                        aiNodes.Add(new ProxyNodeInfo { Name = nm, Delay = -1, IsGroup = false });
                    }
                }
            }
            catch { }
        }

        private static string ExtractYamlNameField(string line)
        {
            int searchFrom = 0;
            while (searchFrom < line.Length)
            {
                int idx = line.IndexOf("name:", searchFrom, StringComparison.OrdinalIgnoreCase);
                if (idx < 0) return "";
                if (idx > 0)
                {
                    char prev = line[idx - 1];
                    if (char.IsLetterOrDigit(prev) || prev == '_' || prev == '-')
                    {
                        searchFrom = idx + 5;
                        continue;
                    }
                }
                string rest = line.Substring(idx + 5).Trim();
                if (rest.StartsWith("\""))
                {
                    int end = rest.IndexOf('"', 1);
                    if (end > 1) return rest.Substring(1, end - 1).Trim();
                }
                else if (rest.StartsWith("'"))
                {
                    int end = rest.IndexOf('\'', 1);
                    if (end > 1) return rest.Substring(1, end - 1).Trim();
                }
                int stop = rest.IndexOfAny(new[] { ',', '}' });
                if (stop >= 0) rest = rest.Substring(0, stop);
                return rest.Trim().Trim('"', '\'');
            }
            return "";
        }

        public void DismissUnstableAlert(AppSettings settings)
        {
            try { HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, "/dismiss_alert"), "{}", null, 2000); }
            catch { }
        }

        public void StartCore(AppSettings settings)
        {
            if (settings.DisableSystemProxy) DisableWindowsSystemProxy();
            if (!File.Exists(AppPaths.RuntimeConfigPath))
            {
                try { ConfigBuilder.EnsureBuiltInSubscription(settings); } catch { }
            }
            var st = GetDaemonStatus(settings);
            if (st.ServiceReachable)
            {
                HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, "/start"), "{}", null, 15000);
                return;
            }
            StartLocalCore(settings);
        }

        public void StopCore(AppSettings settings)
        {
            var st = GetDaemonStatus(settings);
            if (st.ServiceReachable)
            {
                HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, "/stop"), "{}", null, 8000);
                return;
            }
            StopLocalCore();
        }

        public void RestartCore(AppSettings settings)
        {
            if (settings.DisableSystemProxy) DisableWindowsSystemProxy();
            try { ConfigBuilder.RebuildFromSaved(settings); } catch { }
            var st = GetDaemonStatus(settings);
            if (st.ServiceReachable)
            {
                HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, "/restart"), "{}", null, 15000);
                return;
            }
            StopLocalCore();
            Thread.Sleep(250);
            StartLocalCore(settings);
        }

        public void HotReloadConfig(AppSettings settings)
        {
            if (settings.DisableSystemProxy) DisableWindowsSystemProxy();
            try { ConfigBuilder.RebuildFromSaved(settings); } catch { }
            var st = GetDaemonStatus(settings);
            if (st.ServiceReachable)
            {
                try
                {
                    HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, "/reload"), "{}", null, 10000);
                    return;
                }
                catch { }
            }
            if (st.CoreRunning)
            {
                try
                {
                    string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "path", AppPaths.RuntimeConfigPath } });
                    HttpRequest("PUT", BuildLoopbackUri(settings.ControllerPort, "/configs?force=true"), body, settings.ControllerSecret, 6000);
                    return;
                }
                catch { }
            }
            RestartCore(settings);
        }

        public string ResetAiIpGuard(AppSettings settings, bool updateLockedIp)
        {
            var st = GetDaemonStatus(settings);
            if (st.ServiceReachable)
            {
                string path = updateLockedIp ? "/ai_guard_reset?update=1" : "/ai_guard_reset";
                string json = HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, path), "{}", null, 10000);
                try
                {
                    var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json);
                    if (d != null && d.ContainsKey("lockedIp") && d["lockedIp"] != null)
                    {
                        string lip = d["lockedIp"].ToString().Trim();
                        if (updateLockedIp && !string.IsNullOrEmpty(lip))
                        {
                            settings.LockedAiExitIp = lip;
                            settings.AiIpGuardEnabled = true;
                            SettingsStore.Save(settings);
                        }
                        return lip;
                    }
                }
                catch { }
                return settings.LockedAiExitIp ?? "";
            }

            string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
            string target = settings.AiSelectedNode ?? "";
            if (string.IsNullOrEmpty(target) || string.Equals(target, "REJECT", StringComparison.OrdinalIgnoreCase))
            {
                string curAi;
                var list = FetchAiGroupNodes(settings, out curAi);
                foreach (var n in list)
                {
                    if (!n.IsGroup && n.Name != "REJECT" && n.Name != "DIRECT" && n.Name != settings.PrimaryGroupName)
                    {
                        target = n.Name;
                        break;
                    }
                }
            }
            if (!string.IsNullOrEmpty(target))
            {
                SelectGroupNode(settings, aiGroup, target, true);
            }
            try { HttpRequest("DELETE", BuildLoopbackUri(settings.ControllerPort, "/connections"), null, settings.ControllerSecret, 2500); } catch { }
            if (updateLockedIp)
            {
                Thread.Sleep(500);
                string aiIp, dlIp;
                FetchDualChannelIps(settings, out aiIp, out dlIp);
                if (!string.IsNullOrEmpty(aiIp) && aiIp != "--")
                {
                    settings.LockedAiExitIp = aiIp;
                    settings.AiIpGuardEnabled = true;
                    SettingsStore.Save(settings);
                    return aiIp;
                }
            }
            return settings.LockedAiExitIp ?? "";
        }

        public void TriggerHeal(AppSettings settings)
        {
            var st = GetDaemonStatus(settings);
            if (st.ServiceReachable)
            {
                HttpRequest("POST", BuildLoopbackUri(settings.ServicePort, "/heal"), "{}", null, 4000);
                return;
            }
            try { HttpRequest("DELETE", BuildLoopbackUri(settings.ControllerPort, "/connections"), null, settings.ControllerSecret, 2500); }
            catch { }
        }

        public void SetMode(AppSettings settings, string mode)
        {
            settings.Mode = mode;
            SettingsStore.Save(settings);
            try
            {
                string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "mode", mode } });
                HttpRequest("PATCH", BuildLoopbackUri(settings.ControllerPort, "/configs"), body, settings.ControllerSecret, 3000);
            }
            catch { }
        }

        public List<ProxyNodeInfo> FetchNodes(AppSettings settings, out string activeGroup, out string currentSelected)
        {
            return FetchGroupNodes(settings, settings.PrimaryGroupName, true, out activeGroup, out currentSelected);
        }

        public List<ProxyNodeInfo> FetchAiGroupNodes(AppSettings settings, out string currentAiSelected)
        {
            string actualGrp;
            return FetchGroupNodes(settings, settings.AiGroupName, false, out actualGrp, out currentAiSelected);
        }

        private List<ProxyNodeInfo> FetchGroupNodes(AppSettings settings, string targetGroup, bool fallbackToAnySelector, out string resolvedGroup, out string currentSelected)
        {
            resolvedGroup = targetGroup;
            currentSelected = "";
            var result = new List<ProxyNodeInfo>();

            string json = HttpRequest("GET", BuildLoopbackUri(settings.ControllerPort, "/proxies"), null, settings.ControllerSecret, 3000);
            var ser = new JavaScriptSerializer();
            ser.MaxJsonLength = 10 * 1024 * 1024;
            var root = ser.Deserialize<Dictionary<string, object>>(json);
            if (root == null || !root.ContainsKey("proxies")) return result;

            var proxies = root["proxies"] as Dictionary<string, object>;
            if (proxies == null) return result;

            Dictionary<string, object> groupObj = null;
            if (!string.IsNullOrEmpty(resolvedGroup) && proxies.ContainsKey(resolvedGroup))
                groupObj = proxies[resolvedGroup] as Dictionary<string, object>;

            if (groupObj == null && fallbackToAnySelector)
            {
                foreach (var kv in proxies)
                {
                    if (string.Equals(kv.Key, settings.AiGroupName, StringComparison.OrdinalIgnoreCase)) continue;
                    var d = kv.Value as Dictionary<string, object>;
                    if (d != null && d.ContainsKey("type") && string.Equals(d["type"].ToString(), "Selector", StringComparison.OrdinalIgnoreCase))
                    {
                        if (kv.Key != "GLOBAL") { resolvedGroup = kv.Key; groupObj = d; break; }
                    }
                }
                if (groupObj == null && proxies.ContainsKey("GLOBAL")) { resolvedGroup = "GLOBAL"; groupObj = proxies["GLOBAL"] as Dictionary<string, object>; }
            }
            if (groupObj == null) return result;

            if (groupObj.ContainsKey("now") && groupObj["now"] != null) currentSelected = groupObj["now"].ToString();
            var allList = groupObj.ContainsKey("all") ? groupObj["all"] as System.Collections.ArrayList : null;
            if (allList == null) return result;

            foreach (object itemObj in allList)
            {
                string name = itemObj != null ? itemObj.ToString() : "";
                if (string.IsNullOrEmpty(name) || NodeScorer.IsInfoNode(name)) continue;
                var info = new ProxyNodeInfo { Name = name };
                if (proxies.ContainsKey(name))
                {
                    var nd = proxies[name] as Dictionary<string, object>;
                    if (nd != null)
                    {
                        if (nd.ContainsKey("type") && nd["type"] != null)
                        {
                            info.Type = nd["type"].ToString();
                            info.IsGroup = info.Type == "Selector" || info.Type == "URLTest" || info.Type == "Fallback";
                        }
                        if (nd.ContainsKey("history"))
                        {
                            var hist = nd["history"] as System.Collections.ArrayList;
                            if (hist != null && hist.Count > 0)
                            {
                                var last = hist[hist.Count - 1] as Dictionary<string, object>;
                                if (last != null && last.ContainsKey("delay") && last["delay"] != null)
                                {
                                    int dval;
                                    if (int.TryParse(last["delay"].ToString(), out dval)) info.Delay = dval;
                                }
                            }
                        }
                    }
                }
                result.Add(info);
            }
            return result;
        }

        public void SelectNode(AppSettings settings, string groupName, string nodeName)
        {
            SelectGroupNode(settings, groupName, nodeName, false);
        }

        public void SelectGroupNode(AppSettings settings, string groupName, string nodeName, bool isAiGroup)
        {
            string encodedGroup = Uri.EscapeDataString(groupName);
            string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "name", nodeName } });
            HttpRequest("PUT", BuildLoopbackUri(settings.ControllerPort, "/proxies/" + encodedGroup), body, settings.ControllerSecret, 3000);
            if (isAiGroup) settings.AiSelectedNode = nodeName;
            else settings.LastSelectedNode = nodeName;
            SettingsStore.Save(settings);
            if (!isAiGroup) DismissUnstableAlert(settings);
        }

        public int TestNodeDelay(AppSettings settings, string nodeName)
        {
            try
            {
                string encoded = Uri.EscapeDataString(nodeName);
                string probeTarget = Uri.EscapeDataString(NodeScorer.GetProbeUrl(settings));
                string pathAndQuery = string.Format("/proxies/{0}/delay?timeout=4500&url={1}", encoded, probeTarget);
                string json = HttpRequest("GET", BuildLoopbackUri(settings.ControllerPort, pathAndQuery), null, settings.ControllerSecret, 5500);
                var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json);
                if (d != null && d.ContainsKey("delay") && d["delay"] != null)
                {
                    int val;
                    if (int.TryParse(d["delay"].ToString(), out val)) return val;
                }
            }
            catch { }
            return 0;
        }

        public List<RecentDomainItem> FetchRecentDomains(AppSettings settings, int limit)
        {
            var map = new Dictionary<string, RecentDomainItem>(StringComparer.OrdinalIgnoreCase);

            // 1. Live active connections from Mihomo /connections
            try
            {
                string json = HttpRequest("GET", BuildLoopbackUri(settings.ControllerPort, "/connections"), null, settings.ControllerSecret, 2000);
                var ser = new JavaScriptSerializer();
                ser.MaxJsonLength = 8 * 1024 * 1024;
                var root = ser.Deserialize<Dictionary<string, object>>(json);
                if (root != null && root.ContainsKey("connections"))
                {
                    var conns = root["connections"] as System.Collections.ArrayList;
                    if (conns != null)
                    {
                        foreach (object cObj in conns)
                        {
                            var cd = cObj as Dictionary<string, object>;
                            if (cd == null) continue;
                            var meta = cd.ContainsKey("metadata") ? cd["metadata"] as Dictionary<string, object> : null;
                            if (meta == null) continue;
                            string host = meta.ContainsKey("host") && meta["host"] != null ? meta["host"].ToString().Trim().ToLowerInvariant() : "";
                            if (string.IsNullOrEmpty(host) || !host.Contains(".")) continue;
                            string rootDom = ExtractRootDomain(host);
                            string routeLabel = "代理";
                            var chains = cd.ContainsKey("chains") ? cd["chains"] as System.Collections.ArrayList : null;
                            if (chains != null && chains.Count > 0)
                            {
                                string c0 = chains[0].ToString();
                                if (string.Equals(c0, "DIRECT", StringComparison.OrdinalIgnoreCase)) routeLabel = "直连";
                                else if (chains.Count > 1 && string.Equals(chains[chains.Count - 1].ToString(), settings.AiGroupName, StringComparison.OrdinalIgnoreCase)) routeLabel = "AI落地";
                                else routeLabel = c0;
                            }
                            RecentDomainItem item;
                            if (!map.TryGetValue(rootDom, out item))
                            {
                                item = new RecentDomainItem { Host = rootDom, Route = routeLabel, Hits = 1 };
                                map[rootDom] = item;
                            }
                            else { item.Hits++; }
                        }
                    }
                }
            }
            catch { }

            // 2. Merge top recent domains from HabitStore
            try
            {
                var db = HabitStore.Load();
                var entries = new List<DomainHabitEntry>(db.Domains.Values);
                entries.Sort(delegate(DomainHabitEntry a, DomainHabitEntry b) { return b.Hits.CompareTo(a.Hits); });
                foreach (var e in entries)
                {
                    string rootDom = ExtractRootDomain(e.Host);
                    if (string.IsNullOrEmpty(rootDom) || map.ContainsKey(rootDom)) continue;
                    string rt = e.DirectHits > e.ProxyHits ? "直连" : "代理";
                    map[rootDom] = new RecentDomainItem { Host = rootDom, Route = rt, Hits = e.Hits };
                    if (map.Count >= limit) break;
                }
            }
            catch { }

            var list = new List<RecentDomainItem>(map.Values);
            list.Sort(delegate(RecentDomainItem a, RecentDomainItem b) { return b.Hits.CompareTo(a.Hits); });
            if (list.Count > limit) list = list.GetRange(0, limit);
            return list;
        }

        public ClaudeCheckResult RunClaudeQualityCheck(AppSettings settings, DaemonStatus st, string currentNode)
        {
            var res = new ClaudeCheckResult();
            res.CheckedAt = DateTime.Now.ToString("HH:mm:ss");
            res.CoreRunning = st.CoreRunning;
            res.ServiceRunning = st.ServiceReachable;
            res.CurrentNodeName = !string.IsNullOrEmpty(st.ActiveAiNode) ? (st.ActiveAiNode + " (AI代理通道)") : (currentNode ?? "");
            res.TunOn = settings.TunEnabled;
            res.StrictRouteOn = settings.StrictRoute;
            res.SystemProxyOff = !IsWindowsSystemProxyEnabled();
            res.BlockQuicOn = settings.BlockQuic;
            res.NodeLocked = !string.IsNullOrEmpty(res.CurrentNodeName) && !res.CurrentNodeName.Contains("自动") && !res.CurrentNodeName.Contains("故障");

            bool dohSafe;
            int browserCnt;
            string dohSummary;
            CheckAllBrowsersSecureDns(out dohSafe, out browserCnt, out dohSummary);
            res.BrowserDohSafe = dohSafe;
            res.BrowserCount = browserCnt;
            res.BrowserDohSummary = dohSummary;

            bool ipv6Safe;
            string ipv6Summary;
            CheckPhysicalAdaptersIpv6(out ipv6Safe, out ipv6Summary);
            res.Ipv6DisabledSafe = ipv6Safe;
            res.Ipv6Summary = ipv6Summary;

            bool ksActive;
            string ksSummary;
            CheckKillSwitchStatus(out ksActive, out ksSummary);
            res.KillSwitchActive = ksActive;
            res.KillSwitchSummary = ksSummary;

            if (settings.AiIpGuardEnabled && !string.IsNullOrWhiteSpace(settings.LockedAiExitIp))
            {
                if (st.AiIpDriftDetected)
                {
                    res.AiIpGuardSafe = false;
                    res.AiIpGuardSummary = "IP 漂移已熔断！锁定 " + settings.LockedAiExitIp.Trim();
                }
                else
                {
                    res.AiIpGuardSafe = true;
                    res.AiIpGuardSummary = "已开启 IP 锁 (" + settings.LockedAiExitIp.Trim() + ")";
                }
            }
            else
            {
                res.AiIpGuardSafe = false;
                res.AiIpGuardSummary = "未开启 AI IP 漂移熔断锁";
            }

            if (!st.CoreRunning) return res;

            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            var proxy = new WebProxy(IPAddress.Loopback.ToString(), settings.MixedPort);

            // Check exit IP & region via claude.ai/cdn-cgi/trace (uses the exact AI landing channel!)
            try
            {
                var sw = Stopwatch.StartNew();
                var ub = new UriBuilder("https", "claude.ai", 443, "/cdn-cgi/trace");
                var req = (HttpWebRequest)WebRequest.Create(ub.Uri);
                req.Method = "GET";
                req.Timeout = 7000;
                req.Proxy = proxy;
                req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36";
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var reader = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    sw.Stop();
                    res.ClaudeReachable = true;
                    res.ClaudeLatencyMs = (int)sw.ElapsedMilliseconds;
                    string txt = reader.ReadToEnd();
                    foreach (string line in txt.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        if (line.StartsWith("ip=")) res.ExitIp = line.Substring(3).Trim();
                        else if (line.StartsWith("loc=")) res.ExitRegion = line.Substring(4).Trim().ToUpperInvariant();
                    }
                }
                res.RegionAllowedForClaude = IsClaudeAllowedCountry(res.ExitRegion);
            }
            catch
            {
                // Fallback to cloudflare.com trace
                try
                {
                    var ub = new UriBuilder("https", "cloudflare.com", 443, "/cdn-cgi/trace");
                    var req = (HttpWebRequest)WebRequest.Create(ub.Uri);
                    req.Method = "GET";
                    req.Timeout = 6000;
                    req.Proxy = proxy;
                    using (var resp = (HttpWebResponse)req.GetResponse())
                    using (var reader = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    {
                        string txt = reader.ReadToEnd();
                        foreach (string line in txt.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                        {
                            if (line.StartsWith("ip=")) res.ExitIp = line.Substring(3).Trim();
                            else if (line.StartsWith("loc=")) res.ExitRegion = line.Substring(4).Trim().ToUpperInvariant();
                        }
                    }
                    res.RegionAllowedForClaude = IsClaudeAllowedCountry(res.ExitRegion);
                }
                catch { }
            }

            return res;
        }

        public void FetchDualChannelIps(AppSettings settings, out string aiIp, out string downloadIp)
        {
            aiIp = "--";
            downloadIp = "--";
            try
            {
                ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
                var proxy = new WebProxy(IPAddress.Loopback.ToString(), settings.MixedPort);
                aiIp = FetchTraceIp(proxy, "claude.ai", "/cdn-cgi/trace");
                downloadIp = FetchTraceIp(proxy, "www.cloudflare.com", "/cdn-cgi/trace");
            }
            catch { }
        }

        private static string FetchTraceIp(WebProxy proxy, string host, string path)
        {
            try
            {
                var ub = new UriBuilder("https", host, 443, path);
                var req = (HttpWebRequest)WebRequest.Create(ub.Uri);
                req.Method = "GET";
                req.Timeout = 4500;
                req.ReadWriteTimeout = 4500;
                req.Proxy = proxy;
                req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36";
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var reader = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    string txt = reader.ReadToEnd();
                    foreach (string line in txt.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        if (line.StartsWith("ip="))
                        {
                            string v = line.Substring(3).Trim();
                            if (!string.IsNullOrEmpty(v)) return v;
                        }
                    }
                }
            }
            catch { }
            return "--";
        }

        public void CheckPhysicalAdaptersIpv6(out bool allDisabled, out string summary)
        {
            allDisabled = false;
            summary = "未检测";
            try
            {
                string scriptPath = Path.Combine(AppPaths.ScriptsDir, "disable_ipv6.ps1");
                if (!File.Exists(scriptPath))
                {
                    summary = "缺少 scripts\\disable_ipv6.ps1";
                    return;
                }
                var psi = new ProcessStartInfo
                {
                    FileName = "powershell.exe",
                    Arguments = string.Format("-NoProfile -ExecutionPolicy Bypass -File \"{0}\" -Action check", scriptPath),
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    StandardOutputEncoding = Encoding.UTF8
                };
                string output = "";
                using (var p = Process.Start(psi))
                {
                    output = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(6000);
                }
                if (string.IsNullOrWhiteSpace(output))
                {
                    summary = "未能读取物理网卡状态";
                    return;
                }
                var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(output.Trim());
                if (d != null)
                {
                    bool allDis = d.ContainsKey("allDisabled") && d["allDisabled"] != null && Convert.ToBoolean(d["allDisabled"]);
                    int enabledCnt = d.ContainsKey("enabledCount") && d["enabledCount"] != null ? Convert.ToInt32(d["enabledCount"]) : 0;
                    int totalCnt = d.ContainsKey("totalPhysicalCount") && d["totalPhysicalCount"] != null ? Convert.ToInt32(d["totalPhysicalCount"]) : 0;
                    allDisabled = allDis;
                    if (totalCnt == 0)
                    {
                        allDisabled = true;
                        summary = "未检测到启用中的物理网卡";
                    }
                    else if (allDis)
                    {
                        summary = string.Format("共 {0} 张物理网卡已全部安全关闭 IPv6", totalCnt);
                    }
                    else
                    {
                        summary = string.Format("检测 {0} 张物理网卡，仍有 {1} 张开启 IPv6（点右侧一键关闭）", totalCnt, enabledCnt);
                    }
                    return;
                }
            }
            catch (Exception ex)
            {
                summary = "检测异常：" + ex.Message;
            }
        }

        public void CheckKillSwitchStatus(out bool active, out string summary)
        {
            active = false;
            summary = "未开启（建议极严零泄露场景开启）";
            try
            {
                string scriptPath = Path.Combine(AppPaths.ScriptsDir, "killswitch_fw.ps1");
                if (File.Exists(scriptPath))
                {
                    var psi = new ProcessStartInfo
                    {
                        FileName = "powershell.exe",
                        Arguments = string.Format("-NoProfile -ExecutionPolicy Bypass -File \"{0}\" -Action status", scriptPath),
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        RedirectStandardOutput = true,
                        StandardOutputEncoding = Encoding.UTF8
                    };
                    string output = "";
                    using (var p = Process.Start(psi))
                    {
                        output = p.StandardOutput.ReadToEnd();
                        p.WaitForExit(5000);
                    }
                    if (!string.IsNullOrWhiteSpace(output) && string.Equals(output.Trim(), "ACTIVE", StringComparison.OrdinalIgnoreCase))
                    {
                        active = true;
                        summary = "已开启（仅放行 Mihomo / 局域网 / Tailscale，阻断公网直连与 IPv6）";
                        return;
                    }
                }
                else if (File.Exists(AppPaths.KillSwitchMarkerPath))
                {
                    active = true;
                    summary = "已开启（状态标记生效中）";
                }
            }
            catch
            {
                if (File.Exists(AppPaths.KillSwitchMarkerPath))
                {
                    active = true;
                    summary = "已开启（状态标记生效中）";
                }
            }
        }

        public static void CheckAllBrowsersSecureDns(out bool allSafe, out int foundCount, out string summary)
        {
            allSafe = true;
            foundCount = 0;
            var safeNames = new List<string>();
            var riskyNames = new List<string>();

            string localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            string pf86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);

            // 1. Google Chrome
            bool hasChrome = File.Exists(Path.Combine(pf, @"Google\Chrome\Application\chrome.exe"))
                || File.Exists(Path.Combine(pf86, @"Google\Chrome\Application\chrome.exe"))
                || File.Exists(Path.Combine(localApp, @"Google\Chrome\Application\chrome.exe"))
                || Directory.Exists(Path.Combine(localApp, @"Google\Chrome\User Data"));
            if (hasChrome)
            {
                foundCount++;
                if (IsChromiumDohDisabled(@"SOFTWARE\Policies\Google\Chrome", Path.Combine(localApp, @"Google\Chrome\User Data\Local State")))
                    safeNames.Add("Chrome");
                else { allSafe = false; riskyNames.Add("Chrome"); }
            }

            // 2. Microsoft Edge
            bool hasEdge = File.Exists(Path.Combine(pf86, @"Microsoft\Edge\Application\msedge.exe"))
                || File.Exists(Path.Combine(pf, @"Microsoft\Edge\Application\msedge.exe"))
                || Directory.Exists(Path.Combine(localApp, @"Microsoft\Edge\User Data"));
            if (hasEdge)
            {
                foundCount++;
                if (IsChromiumDohDisabled(@"SOFTWARE\Policies\Microsoft\Edge", Path.Combine(localApp, @"Microsoft\Edge\User Data\Local State")))
                    safeNames.Add("Edge");
                else { allSafe = false; riskyNames.Add("Edge"); }
            }

            // 3. Brave
            bool hasBrave = File.Exists(Path.Combine(pf, @"BraveSoftware\Brave-Browser\Application\brave.exe"))
                || File.Exists(Path.Combine(pf86, @"BraveSoftware\Brave-Browser\Application\brave.exe"))
                || File.Exists(Path.Combine(localApp, @"BraveSoftware\Brave-Browser\Application\brave.exe"))
                || Directory.Exists(Path.Combine(localApp, @"BraveSoftware\Brave-Browser\User Data"));
            if (hasBrave)
            {
                foundCount++;
                if (IsChromiumDohDisabled(@"SOFTWARE\Policies\BraveSoftware\Brave", Path.Combine(localApp, @"BraveSoftware\Brave-Browser\User Data\Local State")))
                    safeNames.Add("Brave");
                else { allSafe = false; riskyNames.Add("Brave"); }
            }

            // 4. Vivaldi
            bool hasVivaldi = File.Exists(Path.Combine(localApp, @"Vivaldi\Application\vivaldi.exe"))
                || File.Exists(Path.Combine(pf, @"Vivaldi\Application\vivaldi.exe"))
                || Directory.Exists(Path.Combine(localApp, @"Vivaldi\User Data"));
            if (hasVivaldi)
            {
                foundCount++;
                if (IsChromiumDohDisabled(@"SOFTWARE\Policies\Vivaldi", Path.Combine(localApp, @"Vivaldi\User Data\Local State")))
                    safeNames.Add("Vivaldi");
                else { allSafe = false; riskyNames.Add("Vivaldi"); }
            }

            // 5. Mozilla Firefox
            bool hasFirefox = File.Exists(Path.Combine(pf, @"Mozilla Firefox\firefox.exe"))
                || File.Exists(Path.Combine(pf86, @"Mozilla Firefox\firefox.exe"))
                || Directory.Exists(Path.Combine(appData, @"Mozilla\Firefox\Profiles"));
            if (hasFirefox)
            {
                foundCount++;
                if (IsFirefoxDohDisabled(Path.Combine(appData, @"Mozilla\Firefox\Profiles")))
                    safeNames.Add("Firefox");
                else { allSafe = false; riskyNames.Add("Firefox"); }
            }

            if (foundCount == 0)
            {
                allSafe = true;
                summary = "未检测到常见浏览器";
            }
            else if (allSafe)
            {
                summary = string.Format("共 {0} 个浏览器已全部安全关闭（{1}）", foundCount, string.Join("、", safeNames.ToArray()));
            }
            else
            {
                summary = string.Format("检测 {0} 个浏览器，风险开启：{1}（点右侧一键关闭）", foundCount, string.Join("、", riskyNames.ToArray()));
            }
        }

        private static bool IsChromiumDohDisabled(string policySubKey, string localStatePath)
        {
            try
            {
                string pol = ReadRegString(Registry.LocalMachine, policySubKey, "DnsOverHttpsMode");
                if (string.IsNullOrEmpty(pol)) pol = ReadRegString(Registry.CurrentUser, policySubKey, "DnsOverHttpsMode");
                if (string.Equals(pol, "off", StringComparison.OrdinalIgnoreCase)) return true;
                if (!string.IsNullOrEmpty(pol)) return false;
            }
            catch { }

            try
            {
                if (File.Exists(localStatePath))
                {
                    string json = File.ReadAllText(localStatePath, Encoding.UTF8);
                    var m = System.Text.RegularExpressions.Regex.Match(json, @"""dns_over_https""\s*:\s*\{[^}]*""mode""\s*:\s*""([^""]+)""", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
                    if (m.Success)
                    {
                        return string.Equals(m.Groups[1].Value.Trim(), "off", StringComparison.OrdinalIgnoreCase);
                    }
                }
            }
            catch { }

            // Chromium defaults to "automatic" DoH when unset
            return false;
        }

        private static bool IsFirefoxDohDisabled(string profilesDir)
        {
            try
            {
                using (var k = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS", false))
                {
                    if (k != null)
                    {
                        object v = k.GetValue("Enabled");
                        if (v != null && Convert.ToInt32(v) == 0) return true;
                    }
                }
            }
            catch { }

            try
            {
                if (Directory.Exists(profilesDir))
                {
                    foreach (string dir in Directory.GetDirectories(profilesDir))
                    {
                        string prefs = Path.Combine(dir, "prefs.js");
                        if (!File.Exists(prefs)) continue;
                        string txt = File.ReadAllText(prefs, Encoding.UTF8);
                        if (txt.IndexOf("network.trr.mode\", 5", StringComparison.OrdinalIgnoreCase) >= 0) return true;
                    }
                }
            }
            catch { }

            return false;
        }

        private static string ReadRegString(RegistryKey root, string subKey, string valueName)
        {
            try
            {
                using (var k = root.OpenSubKey(subKey, false))
                {
                    if (k == null) return "";
                    object v = k.GetValue(valueName);
                    return v != null ? v.ToString().Trim() : "";
                }
            }
            catch { return ""; }
        }

        private static bool IsClaudeAllowedCountry(string loc)
        {
            if (string.IsNullOrEmpty(loc) || loc == "--") return false;
            string[] blocked = new[] { "CN", "HK", "MO", "RU", "BY", "KP", "IR", "SY", "CU" };
            foreach (string b in blocked) { if (string.Equals(loc, b, StringComparison.OrdinalIgnoreCase)) return false; }
            return true;
        }

        public List<RuleSuggestion> GenerateWeeklyRuleSuggestions(AppSettings settings)
        {
            var suggestions = new List<RuleSuggestion>();
            var db = HabitStore.Load();
            var existing = new HashSet<string>(settings.CustomRules, StringComparer.OrdinalIgnoreCase);

            var entries = new List<DomainHabitEntry>(db.Domains.Values);
            entries.Sort(delegate(DomainHabitEntry a, DomainHabitEntry b) { return b.Hits.CompareTo(a.Hits); });

            string[] aiHints = new[] { "claude", "anthropic", "openai", "chatgpt", "gemini", "cursor", "copilot", "huggingface", "vercel", "perplexity", "antigravity" };
            string[] cnHints = new[] { ".cn", "baidu.com", "qq.com", "weixin.qq.com", "taobao.com", "jd.com", "bilibili.com", "zhihu.com", "aliyun.com", "dingtalk.com", "feishu.cn" };

            foreach (var e in entries)
            {
                if (e.Hits < 3) continue;
                string rootDomain = ExtractRootDomain(e.Host);
                if (string.IsNullOrEmpty(rootDomain)) continue;

                bool isAi = false;
                foreach (string h in aiHints) { if (rootDomain.Contains(h)) { isAi = true; break; } }
                if (isAi && e.DirectHits > 0)
                {
                    string rule = "DOMAIN-SUFFIX," + rootDomain + ",{AI}";
                    if (!existing.Contains(rule))
                    {
                        suggestions.Add(new RuleSuggestion { RuleLine = rule, Reason = string.Format("高频 AI 域（访问 {0} 次），建议固化走谷歌纯净落地通道", e.Hits) });
                        existing.Add(rule);
                    }
                }

                bool isCn = false;
                foreach (string h in cnHints) { if (rootDomain.EndsWith(h)) { isCn = true; break; } }
                if (isCn && e.ProxyHits > 0)
                {
                    string rule = "DOMAIN-SUFFIX," + rootDomain + ",DIRECT";
                    if (!existing.Contains(rule))
                    {
                        suggestions.Add(new RuleSuggestion { RuleLine = rule, Reason = string.Format("高频国内域（曾误走代理 {0} 次），建议直连提速省流量", e.ProxyHits) });
                        existing.Add(rule);
                    }
                }
                if (suggestions.Count >= 6) break;
            }

            if (suggestions.Count == 0)
            {
                suggestions.Add(new RuleSuggestion
                {
                    RuleLine = "DOMAIN-SUFFIX,perplexity.ai,{AI}",
                    Reason = "习惯数据积累中（已采集 " + db.Domains.Count + " 个域名），可点击下方最近访问域名直接一键设规则"
                });
            }
            return suggestions;
        }

        public string ApplyNaturalRuleCommand(AppSettings settings, string cmd)
        {
            string raw = (cmd ?? "").Trim();
            if (string.IsNullOrEmpty(raw)) throw new Exception("请输入规则指令，例如：直连 baidu.com、AI落地 claude.ai 或 机场 youtube.com");

            string ruleLine = "";
            if (raw.StartsWith("直连 ") || raw.StartsWith("direct ", StringComparison.OrdinalIgnoreCase))
            {
                string domain = raw.Substring(raw.IndexOf(' ') + 1).Trim();
                ruleLine = "DOMAIN-SUFFIX," + domain + ",DIRECT";
            }
            else if (raw.StartsWith("AI落地 ", StringComparison.OrdinalIgnoreCase) || raw.StartsWith("ai ", StringComparison.OrdinalIgnoreCase))
            {
                string domain = raw.Substring(raw.IndexOf(' ') + 1).Trim();
                ruleLine = "DOMAIN-SUFFIX," + domain + ",{AI}";
            }
            else if (raw.StartsWith("代理 ") || raw.StartsWith("机场 ") || raw.StartsWith("proxy ", StringComparison.OrdinalIgnoreCase))
            {
                string domain = raw.Substring(raw.IndexOf(' ') + 1).Trim();
                ruleLine = "DOMAIN-SUFFIX," + domain + ",{PROXY}";
            }
            else if (raw.StartsWith("屏蔽 ") || raw.StartsWith("拦截 ") || raw.StartsWith("reject ", StringComparison.OrdinalIgnoreCase))
            {
                string domain = raw.Substring(raw.IndexOf(' ') + 1).Trim();
                ruleLine = "DOMAIN-SUFFIX," + domain + ",REJECT";
            }
            else if (raw.Contains(","))
            {
                ruleLine = raw;
            }
            else
            {
                throw new Exception("格式示例：「直连 baidu.com」「AI落地 cursor.sh」「机场 youtube.com」「屏蔽 ads.com」");
            }

            // Replace any conflicting custom rule for the same domain
            string[] parts = ruleLine.Split(',');
            if (parts.Length >= 2)
            {
                string targetDom = parts[1].Trim();
                settings.CustomRules.RemoveAll(delegate(string existing)
                {
                    return existing != null && existing.IndexOf("," + targetDom + ",", StringComparison.OrdinalIgnoreCase) >= 0;
                });
            }

            settings.CustomRules.Add(ruleLine);
            SettingsStore.Save(settings);
            HotReloadConfig(settings);
            return ruleLine;
        }

        private static string ExtractRootDomain(string host)
        {
            string[] parts = (host ?? "").Split('.');
            if (parts.Length < 2) return host;
            return parts[parts.Length - 2] + "." + parts[parts.Length - 1];
        }

        private static readonly string[] CompetingProxyProcessNames = new[]
        {
            "flclashcore", "flclash",
            "nano", "nanoclash", "clash-nano",
            "clash-verge", "verge-mihomo",
            "clash-nyanpasu", "nyanpasu",
            "clashmi",
            "clash", "clash for windows",
            "v2rayn", "v2ray", "xray", "sing-box",
            "hiddify", "hiddify-cli",
            "nekoray", "nekobox", "nekobox_core",
            "shadowsocks"
        };

        private static string NormalizeFullPath(string path)
        {
            if (string.IsNullOrEmpty(path)) return "";
            try { return Path.GetFullPath(path).TrimEnd('\\'); }
            catch { return path.Trim(); }
        }

        public string DetectCompetingProxyProcess()
        {
            try
            {
                int ourCoreCount = 0;
                string ownExe = NormalizeFullPath(AppPaths.CoreExePath ?? "");
                foreach (var p in Process.GetProcesses())
                {
                    try
                    {
                        string pn = (p.ProcessName ?? "").Trim();
                        string pl = pn.ToLowerInvariant();
                        if (string.IsNullOrEmpty(pl)) continue;
                        if (pl.Contains("careyclash") || pl.Contains("tailscale")) continue;

                        if (pl == "mihomo" || pl.StartsWith("clash-meta", StringComparison.OrdinalIgnoreCase))
                        {
                            ourCoreCount++;
                            try
                            {
                                string exePath = NormalizeFullPath(p.MainModule != null ? p.MainModule.FileName : "");
                                if (!string.IsNullOrEmpty(exePath) && !string.Equals(exePath, ownExe, StringComparison.OrdinalIgnoreCase))
                                    return "其他 Mihomo 内核";
                            }
                            catch { }
                            continue;
                        }

                        foreach (string target in CompetingProxyProcessNames)
                        {
                            if (pl == target)
                            {
                                return FormatCompetingName(pn);
                            }
                        }
                    }
                    catch { }
                    finally { try { p.Dispose(); } catch { } }
                }
                if (ourCoreCount > 1) return "其他 Mihomo 内核";
            }
            catch { }
            return "";
        }

        private static string FormatCompetingName(string procName)
        {
            string l = (procName ?? "").ToLowerInvariant();
            if (l.Contains("flclash")) return "FlClash";
            if (l == "nano" || l.Contains("nanoclash") || l.Contains("clash-nano")) return "Nano Clash";
            if (l.Contains("verge")) return "Clash Verge";
            if (l.Contains("nyanpasu")) return "Clash Nyanpasu";
            if (l.Contains("clashmi")) return "ClashMi";
            if (l.Contains("v2ray")) return "v2rayN";
            if (l.Contains("xray")) return "Xray";
            if (l.Contains("sing-box")) return "sing-box";
            if (l.Contains("hiddify")) return "Hiddify";
            if (l.Contains("neko")) return "NekoBox";
            if (l.Contains("clash")) return "其他 Clash 客户端";
            return procName;
        }

        private static void CheckRecentCoreLogErrors(out bool portBindError, out bool tunError, out string errorDetail)
        {
            portBindError = false;
            tunError = false;
            errorDetail = "";
            try
            {
                if (!File.Exists(AppPaths.CoreLogPath)) return;
                string[] allLines = File.ReadAllLines(AppPaths.CoreLogPath, Encoding.UTF8);
                int startIdx = Math.Max(0, allLines.Length - 60);
                for (int i = allLines.Length - 1; i >= Math.Max(0, allLines.Length - 120); i--)
                {
                    if (allLines[i].IndexOf("=== CAREYCLASH_CORE_SESSION_START ===", StringComparison.Ordinal) >= 0)
                    {
                        startIdx = i + 1;
                        break;
                    }
                }
                for (int i = startIdx; i < allLines.Length; i++)
                {
                    string ln = allLines[i];
                    if (ln.IndexOf("bind: Only one usage", StringComparison.OrdinalIgnoreCase) >= 0
                        || ln.IndexOf("address already in use", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        portBindError = true;
                        errorDetail = "本地混合代理端口被其他程序占用（bind error）";
                    }
                    if (ln.IndexOf("Start TUN listening error", StringComparison.OrdinalIgnoreCase) >= 0
                        || ln.IndexOf("configure tun interface", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        tunError = true;
                        errorDetail = "TUN 虚拟网卡创建失败（可能被其他 VPN 占用或权限不足）";
                    }
                }
            }
            catch { }
        }

        public bool ProbeProxy204(AppSettings settings)
        {
            try
            {
                var ub = new UriBuilder("http", "cp.cloudflare.com", 80, "/generate_204");
                var req = (HttpWebRequest)WebRequest.Create(ub.Uri);
                req.Method = "GET";
                req.Timeout = 3500;
                req.ReadWriteTimeout = 3500;
                req.Proxy = new WebProxy(IPAddress.Loopback.ToString(), settings.MixedPort);
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    int code = (int)resp.StatusCode;
                    return code == 204 || code == 200;
                }
            }
            catch { return false; }
        }

        public PipelineHealth InspectPipelineAndConflicts(AppSettings settings, DaemonStatus st)
        {
            var h = new PipelineHealth();
            string competing = DetectCompetingProxyProcess();
            bool portErr, tunErr;
            string logErr;
            CheckRecentCoreLogErrors(out portErr, out tunErr, out logErr);

            if (!st.CoreRunning)
            {
                h.AppToCoreOk = false;
                h.AppToCoreIssueTitle = "代理核心未启动";
                h.AppToCoreIssueDetail = "CareyClash 的 Mihomo 内核当前处于停止状态，本机流量尚未接入代理核心。";
                h.AppToCoreFixAction = "start_core";

                h.CoreToProxyOk = false;
                h.CoreToProxyIssueTitle = "代理通道未建立";
                h.CoreToProxyIssueDetail = "请先启动代理核心，建立双通道代理链路。";
                h.CoreToProxyFixAction = "start_core";
                if (!string.IsNullOrEmpty(competing))
                {
                    h.CompetingProxyName = competing;
                }
                return h;
            }

            if (!string.IsNullOrEmpty(competing) || portErr || tunErr)
            {
                string who = !string.IsNullOrEmpty(competing) ? competing : "其他代理程序";
                h.CompetingProxyDetected = true;
                h.CompetingProxyName = who;
                h.AppToCoreOk = false;
                h.AppToCoreIssueTitle = "检测到 " + who + " 冲突，CareyClash 失效中";
                h.AppToCoreIssueDetail = !string.IsNullOrEmpty(logErr)
                    ? ("另一个代理进程（" + who + "）已打开并导致：" + logErr + "。点击下方「一键修复」可结束冲突核心并重启 CareyClash 重新接管网络。")
                    : ("检测到本机同时运行了 " + who + "，后启动的代理会接管端口或 TUN 虚拟网卡，导致 CareyClash 当前失效。点击「一键修复」即可重启核心并重新接管。");
                h.AppToCoreFixAction = "takeover";

                h.CoreToProxyOk = false;
                h.CoreToProxyIssueTitle = "代理链路已被 " + who + " 顶掉";
                h.CoreToProxyIssueDetail = "当前流量未经过 CareyClash 节点，IP 与延迟检测已暂停。点击「一键修复」重启核心即可夺回代理控制权。";
                h.CoreToProxyFixAction = "takeover";
                return h;
            }

            if (settings.DisableSystemProxy && IsWindowsSystemProxyEnabled())
            {
                h.AppToCoreOk = false;
                h.AppToCoreIssueTitle = "Windows 系统代理冲突";
                h.AppToCoreIssueDetail = "检测到系统代理被开启，可能与 CareyClash 的 TUN 模式冲突并导致浏览器走错端口。点击「一键修复」立即关闭系统代理。";
                h.AppToCoreFixAction = "disable_sysproxy";
            }
            else
            {
                h.AppToCoreOk = true;
            }

            if (st.WifiBypassActive)
            {
                h.CoreToProxyOk = true;
            }
            else if (ProbeProxy204(settings))
            {
                h.CoreToProxyOk = true;
            }
            else
            {
                h.CoreToProxyOk = false;
                h.CoreToProxyIssueTitle = "代理节点无法连通外网";
                h.CoreToProxyIssueDetail = "应用已连接到本地核心，但当前选中节点无法访问外网（可能是节点超时、波动或本机断网）。点击「一键修复」刷新连接并尝试恢复。";
                h.CoreToProxyFixAction = "heal";
            }
            return h;
        }

        public void ForceTakeoverAndRestartCore(AppSettings settings)
        {
            string ownExe = NormalizeFullPath(AppPaths.CoreExePath ?? "");
            try
            {
                foreach (var p in Process.GetProcesses())
                {
                    try
                    {
                        string pl = (p.ProcessName ?? "").Trim().ToLowerInvariant();
                        if (string.IsNullOrEmpty(pl)) continue;
                        if (pl.Contains("careyclash") || pl.Contains("tailscale")) continue;

                        bool shouldKill = false;
                        if (pl == "mihomo" || pl.StartsWith("clash-meta", StringComparison.OrdinalIgnoreCase))
                        {
                            try
                            {
                                string exePath = NormalizeFullPath(p.MainModule != null ? p.MainModule.FileName : "");
                                if (!string.IsNullOrEmpty(exePath) && !string.Equals(exePath, ownExe, StringComparison.OrdinalIgnoreCase))
                                    shouldKill = true;
                            }
                            catch { }
                        }
                        else
                        {
                            foreach (string target in CompetingProxyProcessNames)
                            {
                                if (pl == target) { shouldKill = true; break; }
                            }
                        }
                        if (shouldKill)
                        {
                            try { p.Kill(); p.WaitForExit(1500); } catch { }
                        }
                    }
                    catch { }
                    finally { try { p.Dispose(); } catch { } }
                }
            }
            catch { }

            DisableWindowsSystemProxy();
            Thread.Sleep(550);
            RestartCore(settings);
            Thread.Sleep(900);
        }

        private bool ProbeMihomoDirect(AppSettings settings)
        {
            try { HttpRequest("GET", BuildLoopbackUri(settings.ControllerPort, "/version"), null, settings.ControllerSecret, 1000); return true; }
            catch { return false; }
        }

        private bool IsLocalCoreAlive()
        {
            lock (_localLock)
            {
                try { return _localCoreProc != null && !_localCoreProc.HasExited; }
                catch { return false; }
            }
        }

        private void StartLocalCore(AppSettings settings)
        {
            lock (_localLock)
            {
                if (!File.Exists(AppPaths.CoreExePath))
                    throw new FileNotFoundException("未找到 Mihomo 内核，请先运行「一键编译并启动.bat」或手动放入 core\\mihomo.exe");
                StopLocalCoreUnlocked();
                try
                {
                    string logDir = Path.GetDirectoryName(AppPaths.CoreLogPath);
                    if (!string.IsNullOrEmpty(logDir)) Directory.CreateDirectory(logDir);
                    File.AppendAllText(AppPaths.CoreLogPath, "=== CAREYCLASH_CORE_SESSION_START ===" + Environment.NewLine, Encoding.UTF8);
                }
                catch { }
                var psi = new ProcessStartInfo();
                psi.FileName = AppPaths.CoreExePath;
                psi.Arguments = string.Format("-d \"{0}\" -f \"{1}\"", AppPaths.DataDir, AppPaths.RuntimeConfigPath);
                psi.WorkingDirectory = AppPaths.DataDir;
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                _localCoreProc = new Process();
                _localCoreProc.StartInfo = psi;
                _localCoreProc.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) AppendLocalCoreLog(e.Data); };
                _localCoreProc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) AppendLocalCoreLog("[ERR] " + e.Data); };
                _localCoreProc.Start();
                _localCoreProc.BeginOutputReadLine();
                _localCoreProc.BeginErrorReadLine();
            }
        }

        private static void AppendLocalCoreLog(string line)
        {
            try { File.AppendAllText(AppPaths.CoreLogPath, line + Environment.NewLine, Encoding.UTF8); }
            catch { }
        }

        public void StopLocalCore() { lock (_localLock) { StopLocalCoreUnlocked(); } }

        private void StopLocalCoreUnlocked()
        {
            try
            {
                if (_localCoreProc != null)
                {
                    if (!_localCoreProc.HasExited) { _localCoreProc.Kill(); _localCoreProc.WaitForExit(2000); }
                    _localCoreProc.Dispose();
                    _localCoreProc = null;
                }
            }
            catch { }
        }

        private static string HttpRequest(string method, Uri uri, string jsonBody, string bearerSecret, int timeoutMs)
        {
            var req = (HttpWebRequest)WebRequest.Create(uri);
            req.Method = method;
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.Proxy = null;
            if (!string.IsNullOrEmpty(bearerSecret)) req.Headers["Authorization"] = "Bearer " + bearerSecret;
            if (jsonBody != null)
            {
                req.ContentType = "application/json; charset=utf-8";
                byte[] bytes = Encoding.UTF8.GetBytes(jsonBody);
                using (var s = req.GetRequestStream()) { s.Write(bytes, 0, bytes.Length); }
            }
            using (var resp = (HttpWebResponse)req.GetResponse())
            using (var stream = resp.GetResponseStream())
            using (var reader = new StreamReader(stream, Encoding.UTF8))
            {
                return reader.ReadToEnd();
            }
        }
    }
}
