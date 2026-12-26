using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.ServiceProcess;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using CareyClash.Shared;

namespace CareyClash.Service
{
    public class CareyClashDaemon : ServiceBase
    {
        private readonly object _coreLock = new object();
        private Process _coreProcess;
        private HttpListener _httpListener;
        private Thread _httpThread;
        private Timer _watchdogTimer;
        private Timer _habitTimer;
        private Timer _sovereigntyTimer;
        private int _sovereigntyTickBusy = 0;
        private string _lastTakeoverReason = "";
        private int _takeoverCount = 0;
        private bool _tunMetricLockedLogged = false;
        private volatile bool _stopping = false;

        [DllImport("wininet.dll", SetLastError = true)]
        private static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);

        private static readonly string[] CompetingProxyProcessNames = new[]
        {
            "flclash", "flclashcore",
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

        private static readonly string[] CompetingServiceNames = new[]
        {
            "clash_verge_service",
            "Clash Verge Service",
            "flclash_service",
            "FlClashService",
            "nyanpasu_service",
            "clash_nyanpasu_service",
            "nano_service",
            "nanoclash_service"
        };
        private volatile bool _shouldRunCore = true;
        private volatile bool _healingInProgress = false;
        private int _consecutiveFailures = 0;
        private DateTime _lastHealUtc = DateTime.MinValue;
        private string _lastHealTime = "--:--";
        private string _lastHealReason = "待命";
        private int _healCount = 0;
        private string _healthState = "idle";
        private string _lastError = "";

        private readonly object _alertLock = new object();
        private bool _isUnstable = false;
        private string _unstableMessage = "";
        private string _alertId = "";
        private int _defaultTaiwanDelay = -1;
        private string _activeAiNode = "";
        private string _activeWifiSsid = "";
        private bool _wifiBypassActive = false;
        private string _lastCheckedRolloverYm = "";
        private List<RecommendedNode> _recommendedNodes = new List<RecommendedNode>();
        private readonly Dictionary<string, long> _connLastBytes = new Dictionary<string, long>(StringComparer.Ordinal);
        private volatile bool _aiHealthy = true;
        private string _aiExitIp = "--";
        private volatile bool _aiIpDriftDetected = false;
        private string _aiIpDriftMessage = "";
        private DateTime _lastAiProbeUtc = DateTime.MinValue;
        private string _lastNightlyCleanupDate = "";
        private static int _serviceLogWrites = 0;
        private static int _coreLogWrites = 0;

        public CareyClashDaemon()
        {
            this.ServiceName = "CareyClashService";
            this.CanStop = true;
            this.CanPauseAndContinue = false;
            this.CanHandlePowerEvent = true;
            this.AutoLog = true;
        }

        public static void Main(string[] args)
        {
            if (Environment.UserInteractive)
            {
                var daemon = new CareyClashDaemon();
                daemon.StartInteractive();
                Console.WriteLine("CareyClashService running in console mode. Press Enter to exit...");
                Console.ReadLine();
                daemon.StopInteractive();
            }
            else
            {
                ServiceBase.Run(new CareyClashDaemon());
            }
        }

        public void StartInteractive() { OnStart(new string[0]); }
        public void StopInteractive() { OnStop(); }

        protected override void OnStart(string[] args)
        {
            _stopping = false;
            try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.High; } catch { }
            Log("CareyClashService starting (boot-first dual-channel protection + sovereignty guard)...");

            NetworkChange.NetworkAddressChanged += OnNetworkChanged;
            NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;

            StartHttpServer();

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    var settings = SettingsStore.Load();
                    ConfigBuilder.EnsureBuiltInSubscription(settings);
                    if (File.Exists(AppPaths.CoreExePath))
                    {
                        _shouldRunCore = true;
                        StartCoreInternal(settings);
                        WaitForControllerReady(settings, 8000);
                        if (settings.SovereigntyGuardEnabled && settings.TunEnabled) EnsureTunInterfaceMetric(true);
                        EnsureDefaultTaiwanNodeSelected(settings);
                        EnsureDefaultAiNodeSelected(settings);
                        CheckWifiOnDemand(settings);
                    }
                }
                catch (Exception ex)
                {
                    _lastError = ex.Message;
                    Log("Auto-start error: " + ex.Message);
                }
            });

            _watchdogTimer = new Timer(OnWatchdogTick, null, 20000, 30000);
            _habitTimer = new Timer(OnHabitSampleTick, null, 45000, 60000);
            _sovereigntyTimer = new Timer(OnSovereigntyTick, null, 5000, 5000);
        }

        protected override void OnStop()
        {
            _stopping = true;
            Log("CareyClashService stopping...");
            try
            {
                NetworkChange.NetworkAddressChanged -= OnNetworkChanged;
                NetworkChange.NetworkAvailabilityChanged -= OnNetworkAvailabilityChanged;
            }
            catch { }

            if (_sovereigntyTimer != null) { _sovereigntyTimer.Dispose(); _sovereigntyTimer = null; }
            if (_watchdogTimer != null) { _watchdogTimer.Dispose(); _watchdogTimer = null; }
            if (_habitTimer != null) { _habitTimer.Dispose(); _habitTimer = null; }

            StopHttpServer();
            StopCoreInternal();
        }

        protected override bool OnPowerEvent(PowerBroadcastStatus powerStatus)
        {
            Log("PowerEvent: " + powerStatus.ToString());
            if (powerStatus == PowerBroadcastStatus.ResumeAutomatic ||
                powerStatus == PowerBroadcastStatus.ResumeSuspend ||
                powerStatus == PowerBroadcastStatus.ResumeCritical)
            {
                var settings = SettingsStore.Load();
                if (settings.AutoHealEnabled && _shouldRunCore)
                {
                    TriggerHealAsync("休眠唤醒自动巡检", 1500);
                }
            }
            return true;
        }

        private void OnNetworkChanged(object sender, EventArgs e)
        {
            if (_stopping || !_shouldRunCore) return;
            var settings = SettingsStore.Load();
            ThreadPool.QueueUserWorkItem(delegate
            {
                try { Thread.Sleep(1200); CheckWifiOnDemand(settings); } catch { }
            });
            if (settings.AutoHealEnabled) TriggerHealAsync("网络接口变更自愈", 1500);
        }

        private void OnNetworkAvailabilityChanged(object sender, NetworkAvailabilityEventArgs e)
        {
            if (_stopping || !_shouldRunCore || !e.IsAvailable) return;
            var settings = SettingsStore.Load();
            if (settings.AutoHealEnabled) TriggerHealAsync("网络恢复自动重连", 1500);
        }

        private void OnWatchdogTick(object state)
        {
            if (_stopping || !_shouldRunCore || _healingInProgress) return;
            try
            {
                var settings = SettingsStore.Load();
                if (!IsCoreProcessAlive())
                {
                    Log("Watchdog detected mihomo exit. Restarting...");
                    StartCoreInternal(settings);
                    WaitForControllerReady(settings, 8000);
                    if (settings.SovereigntyGuardEnabled && settings.TunEnabled) EnsureTunInterfaceMetric(true);
                    EnsureDefaultTaiwanNodeSelected(settings);
                    EnsureDefaultAiNodeSelected(settings);
                    RecordHeal("内核异常自动拉起");
                    return;
                }

                // Note: Monthly 1st AI rollover runs ONLY on boot/core startup (never mid-session to protect Claude)
                CheckWifiOnDemand(settings);
                SampleTrafficStats(settings);
                CheckNightlyIdleCleanup(settings);

                if (!settings.AutoHealEnabled) return;

                if (!ProbeController(settings))
                {
                    TriggerHealAsync("内核无响应自愈", 200);
                    return;
                }

                if (_wifiBypassActive) return;

                if ((DateTime.UtcNow - _lastAiProbeUtc).TotalSeconds >= 60)
                {
                    _lastAiProbeUtc = DateTime.UtcNow;
                    ProbeAiChannelAndGuard(settings);
                }

                if (!ProbeInternetViaProxy(settings))
                {
                    _consecutiveFailures++;
                    Log("Proxy 204 probe failed (" + _consecutiveFailures + ")");
                    if (_consecutiveFailures >= 2)
                    {
                        if (!string.IsNullOrEmpty(settings.LastSelectedNode))
                        {
                            NodeHistoryStore.RecordSingle(settings.LastSelectedNode, 0, false, "watchdog_fail");
                        }
                        TriggerHealAsync("检测到节点连接不稳定", 100);
                    }
                }
                else
                {
                    _consecutiveFailures = 0;
                    ClearUnstableAlert();
                }
            }
            catch (Exception ex) { Log("Watchdog tick error: " + ex.Message); }
        }

        private void TriggerHealAsync(string reason, int delayMs)
        {
            if (_healingInProgress) return;
            if ((DateTime.UtcNow - _lastHealUtc).TotalSeconds < 8) return;

            ThreadPool.QueueUserWorkItem(delegate
            {
                if (_healingInProgress || _stopping) return;
                _healingInProgress = true;
                _healthState = "healing";
                try
                {
                    if (delayMs > 0) Thread.Sleep(delayMs);
                    if (_stopping || !_shouldRunCore) return;

                    var settings = SettingsStore.Load();
                    Log("Auto-Heal started: " + reason);

                    if (!IsCoreProcessAlive())
                    {
                        StartCoreInternal(settings);
                        Thread.Sleep(1000);
                    }

                    FlushMihomoConnections(settings);
                    Thread.Sleep(600);

                    if (ProbeInternetViaProxy(settings))
                    {
                        _consecutiveFailures = 0;
                        ClearUnstableAlert();
                        RecordHeal(reason);
                        _healthState = "ok";
                        return;
                    }

                    Log("Node remains unstable after socket flush. Measuring Top 5 recommended nodes (JP > SG > US + 10d history)...");
                    var top5 = BuildTop5Recommendations(settings);
                    lock (_alertLock)
                    {
                        _isUnstable = true;
                        _unstableMessage = "当前锁定节点出现波动或断流，未擅自切换。已按自定义地区排序并结合近 10 日稳定性加权筛出 Top 5：";
                        _alertId = DateTime.UtcNow.Ticks.ToString();
                        _recommendedNodes = top5;
                    }
                    RecordHeal("已生成推荐节点待确认");
                    _healthState = "unstable";
                }
                catch (Exception ex)
                {
                    _lastError = ex.Message;
                    _healthState = "error";
                    Log("Auto-Heal error: " + ex.Message);
                }
                finally { _healingInProgress = false; }
            });
        }

        private void ClearUnstableAlert()
        {
            lock (_alertLock)
            {
                _isUnstable = false;
                _unstableMessage = "";
            }
        }

        private void EnsureDefaultTaiwanNodeSelected(AppSettings settings)
        {
            try
            {
                var candidates = FetchSelectableNodes(settings);
                if (candidates.Count == 0) return;

                var taiwanNodes = new List<string>();
                foreach (string n in candidates)
                {
                    if (NodeScorer.IsTaiwanNode(n)) taiwanNodes.Add(n);
                }

                if (NodeScorer.IsInfoNode(settings.DefaultTaiwanNode)) settings.DefaultTaiwanNode = "";
                if (NodeScorer.IsInfoNode(settings.LastSelectedNode)) settings.LastSelectedNode = "";

                // Stage 1 (Fast Connect): immediately select priority Taiwan node without blocking on full sweep
                string target = "";
                if (!string.IsNullOrEmpty(settings.LastSelectedNode) && candidates.Contains(settings.LastSelectedNode))
                    target = settings.LastSelectedNode;
                else if (settings.LockTaiwanDefault && !string.IsNullOrEmpty(settings.DefaultTaiwanNode) && candidates.Contains(settings.DefaultTaiwanNode))
                    target = settings.DefaultTaiwanNode;
                else if (settings.LockTaiwanDefault && taiwanNodes.Count > 0)
                    target = taiwanNodes[0];
                else
                    target = candidates[0];

                SelectProxyInMihomo(settings, settings.PrimaryGroupName, target);
                int quickDelay = TestSingleDelay(settings, target);

                // Only if the priority Taiwan node failed quick test, fail over in parallel to other Taiwan nodes
                if (quickDelay <= 0 && settings.LockTaiwanDefault && taiwanNodes.Count > 1)
                {
                    var twDelays = new Dictionary<string, int>(StringComparer.Ordinal);
                    twDelays[target] = 0;
                    var others = new List<string>();
                    foreach (string tw in taiwanNodes)
                    {
                        if (!string.Equals(tw, target, StringComparison.Ordinal)) others.Add(tw);
                    }
                    int rem = others.Count;
                    var doneEvt = new ManualResetEvent(false);
                    var dLock = new object();
                    foreach (string tw in others)
                    {
                        string cap = tw;
                        ThreadPool.QueueUserWorkItem(delegate
                        {
                            try
                            {
                                int d = TestSingleDelay(settings, cap);
                                lock (dLock) { twDelays[cap] = d; }
                            }
                            finally { if (Interlocked.Decrement(ref rem) == 0) doneEvt.Set(); }
                        });
                    }
                    doneEvt.WaitOne(4500);

                    string bestTw = target;
                    int bestDelay = int.MaxValue;
                    foreach (var kv in twDelays)
                    {
                        if (kv.Value > 0 && kv.Value < bestDelay)
                        {
                            bestDelay = kv.Value;
                            bestTw = kv.Key;
                        }
                    }
                    if (!string.Equals(bestTw, target, StringComparison.Ordinal))
                    {
                        target = bestTw;
                        quickDelay = bestDelay;
                        SelectProxyInMihomo(settings, settings.PrimaryGroupName, target);
                    }
                }

                if (NodeScorer.IsTaiwanNode(target))
                {
                    settings.DefaultTaiwanNode = target;
                    _defaultTaiwanDelay = quickDelay > 0 ? quickDelay : -1;
                }
                settings.LastSelectedNode = target;
                SettingsStore.Save(settings);
                if (quickDelay > 0) NodeHistoryStore.RecordSingle(target, quickDelay, true, "fast_boot_tw");
                Log("Fast-connect active download node: " + target + " (" + quickDelay + "ms)");

                // Stage 2 (Background): after connection is live, quietly benchmark remaining Taiwan nodes for 10d history
                if (settings.LockTaiwanDefault && taiwanNodes.Count > 1)
                {
                    var bgTwNodes = new List<string>(taiwanNodes);
                    string activeTarget = target;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            Thread.Sleep(5000);
                            if (_stopping || !IsCoreProcessAlive()) return;
                            var bgDelays = new Dictionary<string, int>(StringComparer.Ordinal);
                            foreach (string tw in bgTwNodes)
                            {
                                if (string.Equals(tw, activeTarget, StringComparison.Ordinal)) continue;
                                if (_stopping) return;
                                bgDelays[tw] = TestSingleDelay(settings, tw);
                            }
                            if (bgDelays.Count > 0) NodeHistoryStore.RecordBatch(bgDelays, "bg_boot_tw");
                        }
                        catch { }
                    });
                }
            }
            catch (Exception ex) { Log("EnsureDefaultTaiwanNodeSelected warn: " + ex.Message); }
        }

        private List<RecommendedNode> BuildTop5Recommendations(AppSettings settings)
        {
            var result = new List<RecommendedNode>();
            try
            {
                var names = FetchSelectableNodes(settings);
                if (names.Count == 0) return result;

                // Prioritize JP/SG/US/TW candidates first and cap batch size to avoid ThreadPool starvation
                var prioritized = new List<string>();
                foreach (string nm in names)
                {
                    if (NodeScorer.IsJapanNode(nm) || NodeScorer.IsSingaporeNode(nm) || NodeScorer.IsUsNode(nm) || NodeScorer.IsTaiwanNode(nm))
                        prioritized.Add(nm);
                }
                foreach (string nm in names)
                {
                    if (prioritized.Count >= 28) break;
                    if (!prioritized.Contains(nm)) prioritized.Add(nm);
                }
                if (prioritized.Count > 28) prioritized = prioritized.GetRange(0, 28);

                var allDelays = new Dictionary<string, int>(StringComparer.Ordinal);
                var testedNodes = new List<ProxyNodeInfo>();
                int remaining = prioritized.Count;
                var doneEvt = new ManualResetEvent(false);
                var listLock = new object();

                foreach (string nm in prioritized)
                {
                    string captured = nm;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            int d = TestSingleDelay(settings, captured);
                            lock (listLock)
                            {
                                allDelays[captured] = d;
                                testedNodes.Add(new ProxyNodeInfo { Name = captured, Delay = d, IsGroup = false });
                            }
                        }
                        finally { if (Interlocked.Decrement(ref remaining) == 0) doneEvt.Set(); }
                    });
                }
                doneEvt.WaitOne(11000);

                // Persist EVERY test result (including failures/timeouts) for 10-day rolling weight
                NodeHistoryStore.RecordBatch(allDelays, "alert_sweep");

                if (!string.IsNullOrEmpty(settings.DefaultTaiwanNode) && allDelays.ContainsKey(settings.DefaultTaiwanNode))
                {
                    _defaultTaiwanDelay = allDelays[settings.DefaultTaiwanNode];
                }

                result = NodeScorer.BuildTop5FromNodes(testedNodes, settings.DefaultTaiwanNode);
            }
            catch (Exception ex) { Log("BuildTop5Recommendations error: " + ex.Message); }
            return result;
        }

        private void EnsureDefaultAiNodeSelected(AppSettings settings)
        {
            try
            {
                string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                var aiNodes = FetchGroupNodes(settings, aiGroup);
                if (aiNodes.Count == 0) return;

                bool usExhausted = ConfigBuilder.IsUsQuotaExhaustedThisMonth(settings);
                string currentYm = DateTime.Now.ToString("yyyy-MM");
                _lastCheckedRolloverYm = currentYm;

                bool singleSubReuse = ConfigBuilder.IsSingleSubscriptionReuseMode(settings);
                string target = "";
                if (singleSubReuse && !string.IsNullOrEmpty(settings.AiSelectedNode) && aiNodes.Contains(settings.AiSelectedNode))
                {
                    target = settings.AiSelectedNode;
                }
                if (string.IsNullOrEmpty(target))
                {
                    if (!usExhausted)
                    {
                        // From 1st of next month (or normal months), prefer US node
                        foreach (string n in aiNodes) { if (NodeScorer.IsUsNode(n)) { target = n; break; } }
                    }
                    else
                    {
                        // Current month US quota exhausted -> use Singapore
                        foreach (string n in aiNodes) { if (NodeScorer.IsSingaporeNode(n)) { target = n; break; } }
                    }
                }
                if (string.IsNullOrEmpty(target) && !string.IsNullOrEmpty(settings.AiSelectedNode) && aiNodes.Contains(settings.AiSelectedNode))
                    target = settings.AiSelectedNode;
                if (string.IsNullOrEmpty(target)) target = aiNodes[0];

                SelectProxyInMihomo(settings, aiGroup, target);
                _activeAiNode = target;
                settings.AiSelectedNode = target;
                SettingsStore.Save(settings);
                Log("CareyAI node active: " + target + (singleSubReuse ? " (single-sub dual-channel reuse, chain relay auto-disabled)" : (usExhausted ? " (US exhausted this month -> SG)" : " (US primary)")));
            }
            catch (Exception ex) { Log("EnsureDefaultAiNodeSelected warn: " + ex.Message); }
        }

        private void CheckMonthlyAiRollover(AppSettings settings)
        {
            try
            {
                string currentYm = DateTime.Now.ToString("yyyy-MM");
                if (string.Equals(_lastCheckedRolloverYm, currentYm, StringComparison.Ordinal)) return;
                _lastCheckedRolloverYm = currentYm;
                if (!ConfigBuilder.IsUsQuotaExhaustedThisMonth(settings))
                {
                    string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                    var aiNodes = FetchGroupNodes(settings, aiGroup);
                    foreach (string n in aiNodes)
                    {
                        if (NodeScorer.IsUsNode(n))
                        {
                            SelectProxyInMihomo(settings, aiGroup, n);
                            _activeAiNode = n;
                            settings.AiSelectedNode = n;
                            SettingsStore.Save(settings);
                            Log("Monthly 1st rollover: auto-switched CareyAI back to US node -> " + n);
                            break;
                        }
                    }
                }
            }
            catch { }
        }

        private void CheckWifiOnDemand(AppSettings settings)
        {
            try
            {
                string ssid = DetectCurrentWifiSsid();
                _activeWifiSsid = ssid;
                if (!settings.OnDemandWifiDirect || string.IsNullOrWhiteSpace(settings.TrustedWifiSsids))
                {
                    if (_wifiBypassActive)
                    {
                        _wifiBypassActive = false;
                        SetMihomoMode(settings, string.IsNullOrEmpty(settings.Mode) ? "rule" : settings.Mode);
                        Log("Wi-Fi On-Demand disabled -> restored proxy mode");
                    }
                    return;
                }

                bool matched = false;
                if (!string.IsNullOrEmpty(ssid))
                {
                    string[] trusted = settings.TrustedWifiSsids.Split(new[] { ',', ';', '，', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    foreach (string t in trusted)
                    {
                        if (string.Equals(t.Trim(), ssid, StringComparison.OrdinalIgnoreCase)) { matched = true; break; }
                    }
                }

                if (matched && !_wifiBypassActive)
                {
                    _wifiBypassActive = true;
                    SetMihomoMode(settings, "direct");
                    Log("Trusted Wi-Fi detected (" + ssid + ") -> switched to DIRECT mode");
                }
                else if (!matched && _wifiBypassActive)
                {
                    _wifiBypassActive = false;
                    SetMihomoMode(settings, string.IsNullOrEmpty(settings.Mode) ? "rule" : settings.Mode);
                    Log("Left trusted Wi-Fi (" + ssid + ") -> restored " + settings.Mode + " mode");
                }
            }
            catch { }
        }

        private void SetMihomoMode(AppSettings settings, string mode)
        {
            try
            {
                string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "mode", mode } });
                LoopbackHttp("PATCH", settings.ControllerPort, "/configs", body, settings.ControllerSecret, 2500);
            }
            catch { }
        }

        private static string DetectCurrentWifiSsid()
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

        private List<string> FetchSelectableNodes(AppSettings settings)
        {
            return FetchGroupNodes(settings, settings.PrimaryGroupName);
        }

        private List<string> FetchGroupNodes(AppSettings settings, string targetGroup)
        {
            var list = new List<string>();
            string json = LoopbackHttp("GET", settings.ControllerPort, "/proxies", null, settings.ControllerSecret, 3000);
            var ser = new JavaScriptSerializer();
            ser.MaxJsonLength = 10 * 1024 * 1024;
            var root = ser.Deserialize<Dictionary<string, object>>(json);
            if (root == null || !root.ContainsKey("proxies")) return list;
            var proxies = root["proxies"] as Dictionary<string, object>;
            if (proxies == null) return list;

            Dictionary<string, object> groupObj = null;
            if (!string.IsNullOrEmpty(targetGroup) && proxies.ContainsKey(targetGroup))
                groupObj = proxies[targetGroup] as Dictionary<string, object>;
            if (groupObj == null) return list;
            var all = groupObj.ContainsKey("all") ? groupObj["all"] as System.Collections.ArrayList : null;
            if (all == null) return list;

            foreach (object item in all)
            {
                string nm = item != null ? item.ToString() : "";
                if (string.IsNullOrEmpty(nm) || nm == "DIRECT" || nm == "REJECT" || NodeScorer.IsInfoNode(nm)) continue;
                if (proxies.ContainsKey(nm))
                {
                    var nd = proxies[nm] as Dictionary<string, object>;
                    if (nd != null && nd.ContainsKey("type") && nd["type"] != null)
                    {
                        string t = nd["type"].ToString();
                        if (t == "Selector" || t == "URLTest" || t == "Fallback") continue;
                    }
                }
                list.Add(nm);
            }
            return list;
        }

        private void SelectProxyInMihomo(AppSettings settings, string groupName, string nodeName)
        {
            string enc = Uri.EscapeDataString(groupName);
            string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "name", nodeName } });
            LoopbackHttp("PUT", settings.ControllerPort, "/proxies/" + enc, body, settings.ControllerSecret, 3000);
        }

        private int TestSingleDelay(AppSettings settings, string nodeName)
        {
            try
            {
                string enc = Uri.EscapeDataString(nodeName);
                string probe = Uri.EscapeDataString(NodeScorer.GetProbeUrl(settings));
                string path = string.Format("/proxies/{0}/delay?timeout=4000&url={1}", enc, probe);
                string json = LoopbackHttp("GET", settings.ControllerPort, path, null, settings.ControllerSecret, 5000);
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

        private void OnHabitSampleTick(object state)
        {
            if (_stopping || !IsCoreProcessAlive()) return;
            try
            {
                var settings = SettingsStore.Load();
                if (!settings.EnableHabitLearning) return;

                string json = LoopbackHttp("GET", settings.ControllerPort, "/connections", null, settings.ControllerSecret, 2500);
                var ser = new JavaScriptSerializer();
                ser.MaxJsonLength = 8 * 1024 * 1024;
                var root = ser.Deserialize<Dictionary<string, object>>(json);
                if (root == null || !root.ContainsKey("connections")) return;
                var conns = root["connections"] as System.Collections.ArrayList;
                if (conns == null || conns.Count == 0) return;

                var db = HabitStore.Load();
                string nowUtc = DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm:ss");
                bool changed = false;

                foreach (object cObj in conns)
                {
                    var cd = cObj as Dictionary<string, object>;
                    if (cd == null) continue;
                    var meta = cd.ContainsKey("metadata") ? cd["metadata"] as Dictionary<string, object> : null;
                    if (meta == null) continue;
                    string host = meta.ContainsKey("host") && meta["host"] != null ? meta["host"].ToString().Trim().ToLowerInvariant() : "";
                    if (string.IsNullOrEmpty(host) || !host.Contains(".")) continue;

                    bool isDirect = false;
                    var chains = cd.ContainsKey("chains") ? cd["chains"] as System.Collections.ArrayList : null;
                    if (chains != null && chains.Count > 0 && string.Equals(chains[0].ToString(), "DIRECT", StringComparison.OrdinalIgnoreCase))
                        isDirect = true;

                    DomainHabitEntry entry;
                    if (!db.Domains.TryGetValue(host, out entry))
                    {
                        entry = new DomainHabitEntry { Host = host };
                        db.Domains[host] = entry;
                    }
                    entry.Hits++;
                    if (isDirect) entry.DirectHits++; else entry.ProxyHits++;
                    entry.LastSeenUtc = nowUtc;
                    changed = true;
                }

                if (changed) HabitStore.Save(db);
            }
            catch { }
        }

        private void SampleTrafficStats(AppSettings settings)
        {
            if (_stopping || !IsCoreProcessAlive()) return;
            try
            {
                string json = LoopbackHttp("GET", settings.ControllerPort, "/connections", null, settings.ControllerSecret, 2500);
                var ser = new JavaScriptSerializer();
                ser.MaxJsonLength = 8 * 1024 * 1024;
                var root = ser.Deserialize<Dictionary<string, object>>(json);
                if (root == null || !root.ContainsKey("connections")) return;
                var conns = root["connections"] as System.Collections.ArrayList;
                if (conns == null) return;

                string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                var activeIds = new HashSet<string>(StringComparer.Ordinal);
                var deltas = new List<TrafficSourceStat>();

                foreach (object cObj in conns)
                {
                    var cd = cObj as Dictionary<string, object>;
                    if (cd == null) continue;
                    string id = cd.ContainsKey("id") && cd["id"] != null ? cd["id"].ToString() : "";
                    if (string.IsNullOrEmpty(id)) continue;
                    activeIds.Add(id);

                    long up = 0, down = 0;
                    if (cd.ContainsKey("upload") && cd["upload"] != null) long.TryParse(cd["upload"].ToString(), out up);
                    if (cd.ContainsKey("download") && cd["download"] != null) long.TryParse(cd["download"].ToString(), out down);
                    long total = up + down;

                    long prev = 0;
                    _connLastBytes.TryGetValue(id, out prev);
                    _connLastBytes[id] = total;
                    long delta = total - prev;
                    if (delta <= 0) continue;

                    var meta = cd.ContainsKey("metadata") ? cd["metadata"] as Dictionary<string, object> : null;
                    string source = "";
                    if (meta != null)
                    {
                        if (meta.ContainsKey("host") && meta["host"] != null) source = meta["host"].ToString().Trim();
                        if (string.IsNullOrEmpty(source) && meta.ContainsKey("process") && meta["process"] != null) source = meta["process"].ToString().Trim();
                        if (string.IsNullOrEmpty(source) && meta.ContainsKey("destinationIP") && meta["destinationIP"] != null) source = meta["destinationIP"].ToString().Trim();
                    }
                    if (string.IsNullOrEmpty(source)) source = "unknown";

                    string channel = "download";
                    var chains = cd.ContainsKey("chains") ? cd["chains"] as System.Collections.ArrayList : null;
                    if (chains != null)
                    {
                        bool sawDirect = false, sawAi = false;
                        foreach (object chObj in chains)
                        {
                            string chName = chObj != null ? chObj.ToString() : "";
                            if (string.Equals(chName, "DIRECT", StringComparison.OrdinalIgnoreCase)) sawDirect = true;
                            if (string.Equals(chName, aiGroup, StringComparison.OrdinalIgnoreCase)) sawAi = true;
                        }
                        if (sawDirect) channel = "direct";
                        else if (sawAi) channel = "ai";
                    }

                    deltas.Add(new TrafficSourceStat { Source = source, Channel = channel, Bytes = delta });
                }

                var stale = new List<string>();
                foreach (string k in _connLastBytes.Keys) { if (!activeIds.Contains(k)) stale.Add(k); }
                foreach (string k in stale) _connLastBytes.Remove(k);

                if (deltas.Count > 0) TrafficStore.AddDeltaBatch(deltas);
            }
            catch { }
        }

        private void RecordHeal(string reason)
        {
            _lastHealUtc = DateTime.UtcNow;
            _lastHealTime = DateTime.Now.ToString("HH:mm:ss");
            _lastHealReason = reason;
            _healCount++;
        }

        private bool IsCoreProcessAlive()
        {
            lock (_coreLock)
            {
                try { return _coreProcess != null && !_coreProcess.HasExited; }
                catch { return false; }
            }
        }

        private void StartCoreInternal(AppSettings settings)
        {
            lock (_coreLock)
            {
                if (!File.Exists(AppPaths.CoreExePath)) throw new FileNotFoundException("未找到 Mihomo 内核: " + AppPaths.CoreExePath);
                if (!File.Exists(AppPaths.RuntimeConfigPath)) ConfigBuilder.RebuildFromSaved(settings);
                StopCoreUnlocked();
                try
                {
                    if (File.Exists(AppPaths.CoreLogPath) && new FileInfo(AppPaths.CoreLogPath).Length > 524288)
                        File.WriteAllText(AppPaths.CoreLogPath, "", Encoding.UTF8);
                }
                catch { }
                AppendCoreLog("=== CAREYCLASH_CORE_SESSION_START ===");

                var psi = new ProcessStartInfo();
                psi.FileName = AppPaths.CoreExePath;
                psi.Arguments = string.Format("-d \"{0}\" -f \"{1}\"", AppPaths.DataDir, AppPaths.RuntimeConfigPath);
                psi.WorkingDirectory = AppPaths.DataDir;
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;

                _coreProcess = new Process();
                _coreProcess.StartInfo = psi;
                _coreProcess.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) AppendCoreLog(e.Data); };
                _coreProcess.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) AppendCoreLog("[ERR] " + e.Data); };

                _coreProcess.Start();
                try { _coreProcess.PriorityClass = ProcessPriorityClass.High; } catch { }
                _tunMetricLockedLogged = false;
                _coreProcess.BeginOutputReadLine();
                _coreProcess.BeginErrorReadLine();
                _healthState = "ok";
                _lastError = "";
                Log("Mihomo started, PID=" + _coreProcess.Id);
            }
        }

        private void OnSovereigntyTick(object state)
        {
            if (_stopping || !_shouldRunCore) return;
            if (Interlocked.CompareExchange(ref _sovereigntyTickBusy, 1, 0) != 0) return;
            try
            {
                var settings = SettingsStore.Load();
                if (!settings.SovereigntyGuardEnabled) return;

                // 1. Lock CareyClashTUN highest routing priority (metric=1)
                if (settings.TunEnabled && IsCoreProcessAlive())
                {
                    EnsureTunInterfaceMetric(false);
                }

                // 2. All-users Windows system proxy anti-hijack
                if (settings.DisableSystemProxy && settings.TunEnabled)
                {
                    EnforceAllUsersSystemProxyDisabled();
                }

                // 3. Competing proxy core & service instant reclaim
                ReclaimFromCompetingProxies(settings);
            }
            catch (Exception ex)
            {
                Log("SovereigntyGuard tick warn: " + ex.Message);
            }
            finally
            {
                Interlocked.Exchange(ref _sovereigntyTickBusy, 0);
            }
        }

        private void EnsureTunInterfaceMetric(bool forceLog)
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = "netsh.exe",
                    Arguments = "interface ipv4 set interface \"CareyClashTUN\" metric=1",
                    UseShellExecute = false,
                    CreateNoWindow = true
                };
                using (var p = Process.Start(psi))
                {
                    if (p != null)
                    {
                        if (!p.WaitForExit(2000))
                        {
                            try { p.Kill(); } catch { }
                            return;
                        }
                        if (p.ExitCode == 0 && (forceLog || !_tunMetricLockedLogged))
                        {
                            _tunMetricLockedLogged = true;
                            Log("SovereigntyGuard: locked CareyClashTUN IPv4 metric=1");
                        }
                    }
                }
            }
            catch { }
        }

        private void EnforceAllUsersSystemProxyDisabled()
        {
            int clearedCount = 0;
            string lastSid = "";
            try
            {
                string[] subKeys = Registry.Users.GetSubKeyNames();
                foreach (string sid in subKeys)
                {
                    if (string.IsNullOrEmpty(sid)) continue;
                    if (sid.EndsWith("_Classes", StringComparison.OrdinalIgnoreCase)) continue;
                    if (string.Equals(sid, ".DEFAULT", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(sid, "S-1-5-18", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(sid, "S-1-5-19", StringComparison.OrdinalIgnoreCase) ||
                        string.Equals(sid, "S-1-5-20", StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }
                    try
                    {
                        using (var key = Registry.Users.OpenSubKey(sid + @"\Software\Microsoft\Windows\CurrentVersion\Internet Settings", true))
                        {
                            if (key == null) continue;
                            object val = key.GetValue("ProxyEnable", 0);
                            int enabled = 0;
                            if (val != null && int.TryParse(val.ToString(), out enabled) && enabled != 0)
                            {
                                key.SetValue("ProxyEnable", 0, RegistryValueKind.DWord);
                                clearedCount++;
                                lastSid = sid;
                                Log("SovereigntyGuard: cleared hijacked system proxy (ProxyEnable=0) for SID " + sid);
                            }
                        }
                    }
                    catch { }
                }

                if (clearedCount > 0)
                {
                    try
                    {
                        InternetSetOption(IntPtr.Zero, 39, IntPtr.Zero, 0);
                        InternetSetOption(IntPtr.Zero, 37, IntPtr.Zero, 0);
                    }
                    catch { }
                    _lastTakeoverReason = clearedCount == 1
                        ? ("已清除系统代理劫持 (" + lastSid + ")")
                        : ("已清除 " + clearedCount + " 个用户的系统代理劫持");
                    _takeoverCount++;
                }
            }
            catch { }
        }

        private static string NormalizeFullPath(string path)
        {
            if (string.IsNullOrEmpty(path)) return "";
            try { return Path.GetFullPath(path).TrimEnd('\\'); }
            catch { return path.Trim(); }
        }

        private void StopCompetingServices()
        {
            foreach (string svcName in CompetingServiceNames)
            {
                if (string.IsNullOrEmpty(svcName)) continue;
                // Strict whitelist: NEVER touch CareyClash or Tailscale services
                if (svcName.IndexOf("careyclash", StringComparison.OrdinalIgnoreCase) >= 0 ||
                    svcName.IndexOf("tailscale", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    continue;
                }
                try
                {
                    using (var sc = new ServiceController(svcName))
                    {
                        ServiceControllerStatus st = sc.Status;
                        if (st != ServiceControllerStatus.Stopped && st != ServiceControllerStatus.StopPending)
                        {
                            Log("SovereigntyGuard: stopping competing service " + svcName);
                            sc.Stop();
                            try { sc.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(3)); } catch { }
                        }
                    }
                }
                catch { }
            }
        }

        private static bool HasRecentCoreBindOrTunError()
        {
            try
            {
                if (!File.Exists(AppPaths.CoreLogPath)) return false;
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
                    if (ln.IndexOf("bind: Only one usage", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        ln.IndexOf("address already in use", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        ln.IndexOf("Start TUN listening error", StringComparison.OrdinalIgnoreCase) >= 0 ||
                        ln.IndexOf("configure tun interface", StringComparison.OrdinalIgnoreCase) >= 0)
                    {
                        return true;
                    }
                }
            }
            catch { }
            return false;
        }

        private void ReclaimFromCompetingProxies(AppSettings settings)
        {
            int currentPid = Process.GetCurrentProcess().Id;
            int ownCorePid = 0;
            lock (_coreLock)
            {
                try { if (_coreProcess != null && !_coreProcess.HasExited) ownCorePid = _coreProcess.Id; }
                catch { }
            }
            string ownCorePath = NormalizeFullPath(AppPaths.CoreExePath);

            var targets = new List<Process>();
            var targetNames = new List<string>();

            Process[] allProcs;
            try { allProcs = Process.GetProcesses(); }
            catch { return; }

            foreach (var p in allProcs)
            {
                bool keepRef = false;
                try
                {
                    int pid = p.Id;
                    if (pid == currentPid || (ownCorePid > 0 && pid == ownCorePid)) continue;

                    string pn = (p.ProcessName ?? "").Trim();
                    string pl = pn.ToLowerInvariant();
                    if (string.IsNullOrEmpty(pl)) continue;

                    // Strict whitelist: NEVER touch CareyClash or Tailscale
                    if (pl.Contains("careyclash") || pl.Contains("tailscale")) continue;

                    bool isConflict = false;
                    string label = pn;

                    if (pl == "mihomo" || pl.StartsWith("clash-meta", StringComparison.OrdinalIgnoreCase))
                    {
                        string exePath = "";
                        try { exePath = NormalizeFullPath(p.MainModule != null ? p.MainModule.FileName : ""); }
                        catch { }

                        if (!string.IsNullOrEmpty(exePath))
                        {
                            if (string.Equals(exePath, ownCorePath, StringComparison.OrdinalIgnoreCase)) continue;
                            isConflict = true;
                            label = pn + "(外部内核)";
                        }
                        else if (ownCorePid > 0 || pl != "mihomo")
                        {
                            isConflict = true;
                            label = pn + "(外部内核)";
                        }
                    }
                    else
                    {
                        for (int i = 0; i < CompetingProxyProcessNames.Length; i++)
                        {
                            if (pl == CompetingProxyProcessNames[i])
                            {
                                isConflict = true;
                                break;
                            }
                        }
                    }

                    if (isConflict)
                    {
                        targets.Add(p);
                        if (!targetNames.Contains(label)) targetNames.Add(label);
                        keepRef = true;
                    }
                }
                catch { }
                finally
                {
                    if (!keepRef) { try { p.Dispose(); } catch { } }
                }
            }

            if (targets.Count == 0) return;

            try
            {
                Log("SovereigntyGuard: detected competing proxy process(es): " + string.Join(", ", targetNames.ToArray()));
                StopCompetingServices();

                foreach (var tp in targets)
                {
                    try
                    {
                        if (!tp.HasExited)
                        {
                            tp.Kill();
                            tp.WaitForExit(1500);
                        }
                    }
                    catch { }
                    finally { try { tp.Dispose(); } catch { } }
                }

                Thread.Sleep(350);

                if (_stopping || !_shouldRunCore) return;

                if (!IsCoreProcessAlive() || HasRecentCoreBindOrTunError())
                {
                    Log("SovereigntyGuard: own core down or bind/TUN error detected, restarting CareyClash Mihomo core...");
                    StartCoreInternal(settings);
                    WaitForControllerReady(settings, 8000);
                    EnsureDefaultTaiwanNodeSelected(settings);
                    EnsureDefaultAiNodeSelected(settings);
                }

                if (settings.TunEnabled) EnsureTunInterfaceMetric(true);

                _lastTakeoverReason = "已抢回主权：清理冲突核心 (" + string.Join(", ", targetNames.ToArray()) + ")";
                _takeoverCount++;
                Log("SovereigntyGuard: " + _lastTakeoverReason + " (count=" + _takeoverCount + ")");
            }
            catch (Exception ex)
            {
                Log("SovereigntyGuard reclaim error: " + ex.Message);
            }
        }

        private void StopCoreInternal() { lock (_coreLock) { StopCoreUnlocked(); } }

        private void StopCoreUnlocked()
        {
            try
            {
                if (_coreProcess != null)
                {
                    if (!_coreProcess.HasExited) { _coreProcess.Kill(); _coreProcess.WaitForExit(3000); }
                    _coreProcess.Dispose();
                    _coreProcess = null;
                }
            }
            catch (Exception ex) { Log("StopCore error: " + ex.Message); }
        }

        private static Uri BuildLoopbackUri(int port, string pathAndQuery)
        {
            var ub = new UriBuilder("http", IPAddress.Loopback.ToString(), port);
            int qIdx = pathAndQuery.IndexOf('?');
            if (qIdx >= 0) { ub.Path = pathAndQuery.Substring(0, qIdx); ub.Query = pathAndQuery.Substring(qIdx + 1); }
            else ub.Path = pathAndQuery;
            return ub.Uri;
        }

        private static string LoopbackHttp(string method, int port, string pathAndQuery, string jsonBody, string secret, int timeoutMs)
        {
            var req = (HttpWebRequest)WebRequest.Create(BuildLoopbackUri(port, pathAndQuery));
            req.Method = method;
            req.Timeout = timeoutMs;
            req.ReadWriteTimeout = timeoutMs;
            req.Proxy = null;
            if (!string.IsNullOrEmpty(secret)) req.Headers["Authorization"] = "Bearer " + secret;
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

        private bool ProbeController(AppSettings settings)
        {
            try { LoopbackHttp("GET", settings.ControllerPort, "/version", null, settings.ControllerSecret, 3000); return true; }
            catch { return false; }
        }

        private bool WaitForControllerReady(AppSettings settings, int maxWaitMs)
        {
            int waited = 0;
            while (waited < maxWaitMs && !_stopping)
            {
                if (ProbeController(settings)) return true;
                Thread.Sleep(350);
                waited += 350;
            }
            return ProbeController(settings);
        }

        private void FlushMihomoConnections(AppSettings settings)
        {
            try { LoopbackHttp("DELETE", settings.ControllerPort, "/connections", null, settings.ControllerSecret, 3000); }
            catch { }
        }

        private bool ProbeInternetViaProxy(AppSettings settings)
        {
            if (ProbeSingle204ViaProxy("cp.cloudflare.com", "/generate_204", settings.MixedPort)) return true;
            if (ProbeSingle204ViaProxy("www.gstatic.com", "/generate_204", settings.MixedPort)) return true;
            return false;
        }

        private static bool ProbeSingle204ViaProxy(string host, string path, int mixedPort)
        {
            try
            {
                var ub = new UriBuilder("http", host, 80, path);
                var req = (HttpWebRequest)WebRequest.Create(ub.Uri);
                req.Method = "GET";
                req.Timeout = 4500;
                req.ReadWriteTimeout = 4500;
                req.Proxy = new WebProxy(IPAddress.Loopback.ToString(), mixedPort);
                using (var resp = (HttpWebResponse)req.GetResponse())
                {
                    return (int)resp.StatusCode == 204 || (int)resp.StatusCode == 200;
                }
            }
            catch { return false; }
        }

        private static string ProbeClaudeTraceIpViaProxy(int mixedPort)
        {
            try
            {
                ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
                var ub = new UriBuilder("https", "claude.ai", 443, "/cdn-cgi/trace");
                var req = (HttpWebRequest)WebRequest.Create(ub.Uri);
                req.Method = "GET";
                req.Timeout = 6000;
                req.ReadWriteTimeout = 6000;
                req.Proxy = new WebProxy(IPAddress.Loopback.ToString(), mixedPort);
                req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36";
                using (var resp = (HttpWebResponse)req.GetResponse())
                using (var reader = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                {
                    string txt = reader.ReadToEnd();
                    foreach (string line in txt.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        if (line.StartsWith("ip="))
                        {
                            string ip = line.Substring(3).Trim();
                            if (!string.IsNullOrEmpty(ip)) return ip;
                        }
                    }
                }
            }
            catch { }
            return "";
        }

        private void ProbeAiChannelAndGuard(AppSettings settings)
        {
            try
            {
                if (!settings.AiIpGuardEnabled)
                {
                    _aiIpDriftDetected = false;
                    _aiIpDriftMessage = "";
                }
                if (_aiIpDriftDetected) return;

                string ip = ProbeClaudeTraceIpViaProxy(settings.MixedPort);
                if (!string.IsNullOrEmpty(ip))
                {
                    _aiHealthy = true;
                    _aiExitIp = ip;
                    if (settings.AiIpGuardEnabled && !string.IsNullOrWhiteSpace(settings.LockedAiExitIp))
                    {
                        string expected = settings.LockedAiExitIp.Trim();
                        if (!string.Equals(ip, expected, StringComparison.OrdinalIgnoreCase))
                        {
                            string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                            try { SelectProxyInMihomo(settings, aiGroup, "REJECT"); } catch { }
                            FlushMihomoConnections(settings);
                            _aiIpDriftDetected = true;
                            _aiIpDriftMessage = string.Format("检测到 AI 出口 IP 漂移（锁定 {0} → 当前 {1}），已自动熔断 {2} 为 REJECT 防风控！", expected, ip, aiGroup);
                            Log("AI IP Guard TRIPPED: " + _aiIpDriftMessage);
                        }
                    }
                }
                else
                {
                    _aiHealthy = false;
                }
            }
            catch (Exception ex) { Log("ProbeAiChannelAndGuard warn: " + ex.Message); }
        }

        private void CheckNightlyIdleCleanup(AppSettings settings)
        {
            try
            {
                DateTime now = DateTime.Now;
                if (now.Hour != 4 || now.Minute > 15) return;
                string today = now.ToString("yyyy-MM-dd");
                if (string.Equals(_lastNightlyCleanupDate, today, StringComparison.Ordinal)) return;

                string json = LoopbackHttp("GET", settings.ControllerPort, "/connections", null, settings.ControllerSecret, 2500);
                var ser = new JavaScriptSerializer();
                ser.MaxJsonLength = 8 * 1024 * 1024;
                var root = ser.Deserialize<Dictionary<string, object>>(json);
                var conns = (root != null && root.ContainsKey("connections")) ? root["connections"] as System.Collections.ArrayList : null;

                string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                bool hasActiveAiConn = false;
                if (conns != null)
                {
                    foreach (object cObj in conns)
                    {
                        var cd = cObj as Dictionary<string, object>;
                        if (cd == null) continue;
                        var chains = cd.ContainsKey("chains") ? cd["chains"] as System.Collections.ArrayList : null;
                        if (chains == null) continue;
                        foreach (object ch in chains)
                        {
                            if (ch != null && string.Equals(ch.ToString(), aiGroup, StringComparison.OrdinalIgnoreCase))
                            {
                                hasActiveAiConn = true;
                                break;
                            }
                        }
                        if (hasActiveAiConn) break;
                    }
                }

                if (!hasActiveAiConn)
                {
                    FlushMihomoConnections(settings);
                    _lastNightlyCleanupDate = today;
                    Log("Daily 04:00 idle connection cleanup completed (no active CareyAI connections).");
                }
            }
            catch { }
        }

        private bool HotReloadCoreInternal(AppSettings settings)
        {
            try
            {
                ConfigBuilder.RebuildFromSaved(settings);
                if (!IsCoreProcessAlive()) return false;
                string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "path", AppPaths.RuntimeConfigPath } });
                LoopbackHttp("PUT", settings.ControllerPort, "/configs?force=true", body, settings.ControllerSecret, 6000);
                Log("Mihomo hot-reloaded runtime_config.yaml with 0ms TUN vacuum.");
                return true;
            }
            catch (Exception ex)
            {
                Log("HotReload fallback to full restart: " + ex.Message);
                return false;
            }
        }

        private void StartHttpServer()
        {
            var settings = SettingsStore.Load();
            _httpListener = new HttpListener();
            _httpListener.Prefixes.Add(string.Format("http://{0}:{1}/", IPAddress.Loopback.ToString(), settings.ServicePort));
            _httpListener.Start();
            _httpThread = new Thread(HttpLoop);
            _httpThread.IsBackground = true;
            _httpThread.Start();
            Log("Control API listening on port " + settings.ServicePort);
        }

        private void StopHttpServer()
        {
            try { if (_httpListener != null) { _httpListener.Stop(); _httpListener.Close(); _httpListener = null; } }
            catch { }
        }

        private void HttpLoop()
        {
            while (!_stopping && _httpListener != null && _httpListener.IsListening)
            {
                try
                {
                    var ctx = _httpListener.GetContext();
                    ThreadPool.QueueUserWorkItem(HandleHttpContext, ctx);
                }
                catch { if (_stopping) break; }
            }
        }

        private void HandleHttpContext(object state)
        {
            var ctx = (HttpListenerContext)state;
            var ser = new JavaScriptSerializer();
            try
            {
                string path = (ctx.Request.Url.AbsolutePath ?? "/").TrimEnd('/').ToLowerInvariant();
                var settings = SettingsStore.Load();

                if (path == "" || path == "/status")
                {
                    var st = new DaemonStatus();
                    st.ServiceReachable = true;
                    st.CoreRunning = IsCoreProcessAlive();
                    lock (_coreLock) { st.CorePid = (_coreProcess != null && !_coreProcess.HasExited) ? _coreProcess.Id : 0; }
                    st.TunEnabled = settings.TunEnabled;
                    st.AutoHealEnabled = settings.AutoHealEnabled;
                    st.Mode = settings.Mode;
                    st.PrimaryGroup = settings.PrimaryGroupName;
                    st.AiGroup = settings.AiGroupName;
                    st.ActiveAiNode = _activeAiNode;
                    st.ActiveWifiSsid = _activeWifiSsid;
                    st.WifiBypassActive = _wifiBypassActive;
                    st.LastHealTime = _lastHealTime;
                    st.LastHealReason = _lastHealReason;
                    st.HealCount = _healCount;
                    st.HealthState = st.CoreRunning ? _healthState : "stopped";
                    st.LastError = _lastError;
                    st.DefaultTaiwanNode = settings.DefaultTaiwanNode;
                    st.DefaultTaiwanDelay = _defaultTaiwanDelay;
                    st.AiHealthy = _aiHealthy;
                    st.AiExitIp = _aiExitIp;
                    st.AiIpDriftDetected = _aiIpDriftDetected;
                    st.AiIpDriftMessage = _aiIpDriftMessage;
                    st.KillSwitchActive = File.Exists(AppPaths.KillSwitchMarkerPath);
                    st.LastTakeoverReason = _lastTakeoverReason;
                    st.TakeoverCount = _takeoverCount;
                    lock (_alertLock)
                    {
                        st.IsUnstable = _isUnstable;
                        st.UnstableMessage = _unstableMessage;
                        st.AlertId = _alertId;
                        st.RecommendedNodes = new List<RecommendedNode>(_recommendedNodes);
                    }
                    WriteJson(ctx.Response, 200, ser.Serialize(st));
                    return;
                }

                if (path == "/dismiss_alert")
                {
                    ClearUnstableAlert();
                    _consecutiveFailures = 0;
                    _healthState = "ok";
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }

                if (path == "/start")
                {
                    _shouldRunCore = true;
                    ConfigBuilder.EnsureBuiltInSubscription(settings);
                    StartCoreInternal(settings);
                    var bgSettings = settings;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            WaitForControllerReady(bgSettings, 8000);
                            if (bgSettings.SovereigntyGuardEnabled && bgSettings.TunEnabled) EnsureTunInterfaceMetric(true);
                            EnsureDefaultTaiwanNodeSelected(bgSettings);
                            EnsureDefaultAiNodeSelected(bgSettings);
                            CheckWifiOnDemand(bgSettings);
                        }
                        catch { }
                    });
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }

                if (path == "/stop")
                {
                    _shouldRunCore = false;
                    StopCoreInternal();
                    ClearUnstableAlert();
                    _healthState = "stopped";
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }

                if (path == "/reload")
                {
                    _shouldRunCore = true;
                    if (HotReloadCoreInternal(settings))
                    {
                        WriteJson(ctx.Response, 200, "{\"ok\":true,\"mode\":\"hot\"}");
                        return;
                    }
                    StopCoreInternal();
                    Thread.Sleep(250);
                    StartCoreInternal(settings);
                    var bgSettings = settings;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            WaitForControllerReady(bgSettings, 8000);
                            if (bgSettings.SovereigntyGuardEnabled && bgSettings.TunEnabled) EnsureTunInterfaceMetric(true);
                            EnsureDefaultTaiwanNodeSelected(bgSettings);
                            EnsureDefaultAiNodeSelected(bgSettings);
                            CheckWifiOnDemand(bgSettings);
                        }
                        catch { }
                    });
                    WriteJson(ctx.Response, 200, "{\"ok\":true,\"mode\":\"restart\"}");
                    return;
                }

                if (path == "/ai_guard_reset")
                {
                    bool updateLocked = string.Equals(ctx.Request.QueryString["update"], "1", StringComparison.OrdinalIgnoreCase);
                    _aiIpDriftDetected = false;
                    _aiIpDriftMessage = "";
                    string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                    string target = settings.AiSelectedNode ?? "";
                    if (!string.IsNullOrEmpty(target) && !string.Equals(target, "REJECT", StringComparison.OrdinalIgnoreCase))
                    {
                        try { SelectProxyInMihomo(settings, aiGroup, target); _activeAiNode = target; } catch { }
                    }
                    else
                    {
                        EnsureDefaultAiNodeSelected(settings);
                        target = _activeAiNode;
                    }
                    FlushMihomoConnections(settings);

                    if (updateLocked)
                    {
                        Thread.Sleep(500);
                        string freshIp = ProbeClaudeTraceIpViaProxy(settings.MixedPort);
                        if (string.IsNullOrEmpty(freshIp) && !string.IsNullOrEmpty(_aiExitIp) && _aiExitIp != "--")
                            freshIp = _aiExitIp;
                        if (!string.IsNullOrEmpty(freshIp))
                        {
                            settings.LockedAiExitIp = freshIp;
                            settings.AiIpGuardEnabled = true;
                            SettingsStore.Save(settings);
                            _aiExitIp = freshIp;
                            _aiHealthy = true;
                            Log("AI IP Guard updated locked IP -> " + freshIp);
                        }
                    }
                    else
                    {
                        Log("AI IP Guard reset: restored node -> " + target);
                    }
                    _lastAiProbeUtc = DateTime.UtcNow;
                    WriteJson(ctx.Response, 200, ser.Serialize(new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "node", target ?? "" },
                        { "lockedIp", settings.LockedAiExitIp ?? "" }
                    }));
                    return;
                }

                if (path == "/restart")
                {
                    _shouldRunCore = true;
                    ConfigBuilder.RebuildFromSaved(settings);
                    StopCoreInternal();
                    Thread.Sleep(250);
                    StartCoreInternal(settings);
                    var bgSettings = settings;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            WaitForControllerReady(bgSettings, 8000);
                            if (bgSettings.SovereigntyGuardEnabled && bgSettings.TunEnabled) EnsureTunInterfaceMetric(true);
                            EnsureDefaultTaiwanNodeSelected(bgSettings);
                            EnsureDefaultAiNodeSelected(bgSettings);
                            CheckWifiOnDemand(bgSettings);
                        }
                        catch { }
                    });
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }

                if (path == "/heal")
                {
                    if (_shouldRunCore) TriggerHealAsync("主动触发网络巡检", 100);
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }

                WriteJson(ctx.Response, 404, "{\"error\":\"not_found\"}");
            }
            catch (Exception ex)
            {
                _lastError = ex.Message;
                Log("API error: " + ex.Message);
                try { WriteJson(ctx.Response, 500, ser.Serialize(new Dictionary<string, string> { { "error", ex.Message } })); }
                catch { }
            }
        }

        private static void WriteJson(HttpListenerResponse resp, int statusCode, string json)
        {
            resp.StatusCode = statusCode;
            resp.ContentType = "application/json; charset=utf-8";
            byte[] buf = Encoding.UTF8.GetBytes(json);
            resp.ContentLength64 = buf.Length;
            using (var s = resp.OutputStream) { s.Write(buf, 0, buf.Length); }
        }

        private static readonly object LogLock = new object();
        private const long MaxRuntimeLogBytes = 2 * 1024 * 1024;

        private static void RotateLogIfNeeded(string path)
        {
            try
            {
                if (!File.Exists(path)) return;
                if (new FileInfo(path).Length <= MaxRuntimeLogBytes) return;
                string bak = path + ".1";
                if (File.Exists(bak)) File.Delete(bak);
                File.Move(path, bak);
            }
            catch { }
        }

        private static void Log(string msg)
        {
            try
            {
                lock (LogLock)
                {
                    if (++_serviceLogWrites >= 150)
                    {
                        _serviceLogWrites = 0;
                        RotateLogIfNeeded(AppPaths.ServiceLogPath);
                    }
                    File.AppendAllText(AppPaths.ServiceLogPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " [SVC] " + msg + Environment.NewLine, Encoding.UTF8);
                }
            }
            catch { }
        }

        private static void AppendCoreLog(string msg)
        {
            try
            {
                lock (LogLock)
                {
                    if (++_coreLogWrites >= 150)
                    {
                        _coreLogWrites = 0;
                        RotateLogIfNeeded(AppPaths.CoreLogPath);
                    }
                    File.AppendAllText(AppPaths.CoreLogPath, msg + Environment.NewLine, Encoding.UTF8);
                }
            }
            catch { }
        }
    }
}
