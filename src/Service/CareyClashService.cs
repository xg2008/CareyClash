using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.ServiceProcess;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32;
using CareyClash.Shared;

namespace CareyClash.Service
{
    internal sealed class DownloadRecovery
    {
        internal enum Action { Wait, FindBackup, Restore }
        internal string Origin = "", Temporary = "";
        private string observed = "", preferred = "";
        private int failed, passed;
        private double started, nextCheck;

        internal bool MatchesPin(string pin) { return preferred == pin; }

        internal void Switched(string from, string to, string pin, double now)
        {
            if (Origin.Length == 0) Origin = from;
            observed = Temporary = to;
            preferred = pin;
            failed = passed = 0;
            started = now;
            nextCheck = now + 60;
        }

        internal Action Tick(string current, string pin, double now, bool manual, Func<string, bool> healthy)
        {
            if (current != observed || pin != preferred)
            {
                Origin = Temporary = "";
                observed = current;
                preferred = pin;
                failed = passed = 0;
            }
            if (Temporary.Length > 0 && (manual || now >= nextCheck))
            {
                bool ok = healthy(Origin);
                if (manual && ok) return Action.Restore;
                if (!ok) passed = 0;
                if (now >= nextCheck)
                {
                    nextCheck = Math.Max(nextCheck + 60, now + 59);
                    if (ok) passed++;
                    if (passed >= 3 && now - started >= 180) return Action.Restore;
                }
            }
            if (manual || (Temporary.Length > 0 && now - started < 180)) return Action.Wait;
            failed = healthy(current) ? 0 : failed + 1;
            return failed >= 3 ? Action.FindBackup : Action.Wait;
        }
    }

    public partial class CareyClashDaemon : ServiceBase
    {
        private readonly object _coreLock = new object();
        private Process _coreProcess;
        private HttpListener _httpListener;
        private Thread _httpThread;
        private readonly object _emergencyLock = new object();
        private HttpListener _emergencyListener;
        private Thread _emergencyThread;
        private string _emergencyBoundIp = "";
        private int _emergencyBoundPort;
        private string _emergencyToken = "";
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
        private DateTime _lastHealUtc = DateTime.MinValue;
        private string _lastHealTime = "--:--";
        private string _lastHealReason = "待命";
        private int _healCount = 0;
        private string _healthState = "idle";
        private string _lastError = "";

        private string _activeAiNode = "";
        private string _activeWifiSsid = "";
        private bool _wifiBypassActive = false;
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
            System.Net.ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
            ResumePending();MobileShare.Cleanup();
            try{warp.Sync(SettingsStore.Load());}catch{Log("MASQUE unavailable");}
            try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.High; } catch { }
            Log("CareyClashService starting (boot-first dual-channel protection + sovereignty guard)...");

            NetworkChange.NetworkAddressChanged += OnNetworkChanged;
            NetworkChange.NetworkAvailabilityChanged += OnNetworkAvailabilityChanged;

            agentTimer=new Timer(delegate{
                try{SyncAgent();}catch{Log("Agent listener configuration failed");}
            },null,0,5000);
            StartHttpServer();
            EnsureEmergencyListenerBound();

            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    var settings = SettingsStore.Load();
                    var handoff=UpgradeHandoff.Read(AppPaths.DataDir);
                    if(Adopt(settings,handoff) || _stopping)return;
                    string previousGroup = settings.PrimaryGroupName, previousAi = settings.AiSelectedNode;
                    if(handoff==null || !File.Exists(AppPaths.RuntimeConfigPath))ConfigBuilder.EnsureBuiltInSubscription(settings);
                    if (previousGroup != settings.PrimaryGroupName || previousAi != settings.AiSelectedNode) SettingsStore.Save(settings);
                    if (File.Exists(AppPaths.CoreExePath))
                    {
                        _shouldRunCore = true;
                        StartCoreInternal(settings);
                        WaitForControllerReady(settings, 8000);
                        if(handoff!=null){
                            RestoreSelections(settings,handoff.activeAiNode,handoff.activeDownloadNode,handoff.activeRelayNode);
                            File.Delete(Path.Combine(AppPaths.DataDir,"upgrade_handoff.json"));
                            return;
                        }
                        if (settings.SovereigntyGuardEnabled && settings.TunEnabled) EnsureTunInterfaceMetric(true);
                        EnsureDefaultDownloadNodeSelected(settings);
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

            _watchdogTimer = new Timer(OnWatchdogTick, null, 20000, 20000);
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

            if(agentTimer!=null)agentTimer.Dispose();
            CloseRemote();
            StopEmergencyHttpServer();
            StopHttpServer();
            mobile.Dispose();warp.Dispose();
            if(confirmTimer!=null)confirmTimer.Dispose();
            if(!Preserve())StopCoreInternal();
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
                try { Thread.Sleep(1200); CheckWifiOnDemand(settings); EnsureEmergencyListenerBound(); } catch { }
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
                    EnsureDefaultDownloadNodeSelected(settings);
                    EnsureDefaultAiNodeSelected(settings);
                    RecordHeal("内核异常自动拉起");
                    return;
                }

                CheckWifiOnDemand(settings);
                EnsureEmergencyListenerBound();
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

                CheckDownloads(settings, false);
            }
            catch (Exception ex) { Log("Watchdog tick error: " + ex.Message); }
        }

        private readonly object _downloadLock = new object();
        private readonly Stopwatch _uptime = Stopwatch.StartNew();
        private DownloadRecovery _recovery = new DownloadRecovery();
        private volatile string _downloadMessage = "";
        private int _candidateOffset;

        private string CurrentDownload(AppSettings s)
        {
            string json = LoopbackHttp("GET", s.ControllerPort, "/proxies/" + Uri.EscapeDataString(s.PrimaryGroupName), null, s.ControllerSecret, 3000);
            var group = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json);
            return group != null && group.ContainsKey("type") && (string)group["type"] == "Selector" && group.ContainsKey("now")
                ? Convert.ToString(group["now"]) : "";
        }

        private static int BackupRank(string node, string origin)
        {
            int rank = NodeScorer.RegionRank(node);
            return rank == NodeScorer.RegionRank(origin) ? 0 : rank + 1;
        }

        private void CheckDownloads(AppSettings s, bool manual)
        {
            if (!Monitor.TryEnter(_downloadLock)) return;
            try
            {
                if(s.WarpEmergencyEnabled||pendingId!=null)return;
                if (!s.ModuleVideoAirport) { _recovery = new DownloadRecovery(); return; }
                string group = s.PrimaryGroupName;
                if (_stopping || !_shouldRunCore || _wifiBypassActive || string.IsNullOrEmpty(group) ||
                    group == "GLOBAL" || group == s.AiGroupName || !string.Equals(s.Mode, "rule", StringComparison.OrdinalIgnoreCase)) return;
                string current = CurrentDownload(s);
                if (string.IsNullOrEmpty(current)) return;
                var nodes = FetchGroupNodes(s, group);
                if (nodes.Count == 0) return;
                if (!nodes.Contains(current)) { _recovery = new DownloadRecovery(); return; }
                Func<string, bool> healthy = delegate(string node) {
                    return TestSingleDelay(s, node, "https://cp.cloudflare.com/generate_204") > 0 ||
                           TestSingleDelay(s, node, "https://www.gstatic.com/generate_204") > 0;
                };
                var action = _recovery.Tick(current, s.DefaultDownloadNode, _uptime.Elapsed.TotalSeconds, manual, healthy);
                if (action == DownloadRecovery.Action.Wait) { _candidateOffset = 0; return; }
                string target = _recovery.Origin;
                if (action == DownloadRecovery.Action.FindBackup)
                {
                    string origin = target.Length == 0 ? current : target;
                    var choices = nodes.FindAll(n => n != current && n != origin);
                    choices.Sort((a, b) => BackupRank(a, origin).CompareTo(BackupRank(b, origin)));
                    target = "";
                    for (int i = 0; i < Math.Min(3, choices.Count); ++i)
                    {
                        string candidate = choices[_candidateOffset++ % choices.Count];
                        if (healthy(candidate)) { target = candidate; break; }
                    }
                }
                var latest = SettingsStore.Load();
                if (!nodes.Contains(target) || latest.PrimaryGroupName != group || latest.AiGroupName == group ||
                    latest.DefaultDownloadNode != s.DefaultDownloadNode || latest.LastSelectedNode != s.LastSelectedNode ||
                    !latest.ModuleVideoAirport || latest.Mode != s.Mode || (!manual && !latest.AutoHealEnabled) || _stopping || !_shouldRunCore ||
                    _wifiBypassActive || CurrentDownload(s) != current) return;
                SelectProxyInMihomo(s, group, target);
                if (CurrentDownload(s) != target) return;
                _candidateOffset = 0;
                if (action == DownloadRecovery.Action.Restore)
                {
                    _recovery = new DownloadRecovery();
                    RecordHeal("下载通道已恢复至 " + target);
                }
                else
                {
                    _recovery.Switched(current, target, s.DefaultDownloadNode, _uptime.Elapsed.TotalSeconds);
                    RecordHeal("下载临时避险至 " + target);
                }
            }
            catch (Exception ex) { Log("Download probe: " + ex.Message); }
            finally
            {
                _downloadMessage = _recovery.Temporary.Length == 0 ? "" : "下载临时避险  " + _recovery.Origin + " → " + _recovery.Temporary;
                Monitor.Exit(_downloadLock);
            }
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
                        WaitForControllerReady(settings, 8000);
                        ApplyConfiguredDefaults(settings);
                    }

                    if (ProbeInternetViaProxy(settings))
                    {
                        RecordHeal(reason);
                        _healthState = "ok";
                        return;
                    }

                    Log("Route probe fluctuated. Background monitoring continues.");
                    RecordHeal("后台静默避险监测中");
                    _healthState = "ok";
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

        private bool ResumeTemporary(AppSettings s)
        {
            lock (_downloadLock)
            {
                string temp = _recovery.Temporary;
                if (!s.ModuleVideoAirport || temp.Length == 0 || !_recovery.MatchesPin(s.DefaultDownloadNode) ||
                    s.PrimaryGroupName == s.AiGroupName || s.PrimaryGroupName == "GLOBAL" ||
                    !FetchGroupNodes(s, s.PrimaryGroupName).Contains(temp)) return false;
                SelectProxyInMihomo(s, s.PrimaryGroupName, temp);
                return true;
            }
        }

        private void ApplyConfiguredDefaults(AppSettings settings)
        {
            // A hot reload can restore cached choices. Reapply only explicitly configured defaults.
            foreach (bool ai in new[] { true, false })
            {
                if (ai && _aiIpDriftDetected)
                {
                    SelectProxyInMihomo(settings, settings.AiGroupName, "REJECT");
                    continue;
                }
                if(!ai&&settings.WarpEmergencyEnabled){SelectProxyInMihomo(settings,settings.PrimaryGroupName,WarpConfig.Name);continue;}
                if (!ai && (settings.PrimaryGroupName == settings.AiGroupName || settings.PrimaryGroupName == "GLOBAL" || ResumeTemporary(settings))) continue;
                string group = ai ? settings.AiGroupName : settings.PrimaryGroupName;
                string target = ai ? settings.DefaultAiNode : settings.DefaultDownloadNode;
                if (string.IsNullOrEmpty(target)) continue;
                try
                {
                    if (!FetchGroupNodes(settings, group).Contains(target)) continue;
                    SelectProxyInMihomo(settings, group, target);
                    if (ai) _activeAiNode = target;
                }
                catch (Exception ex) { Log("Apply default " + group + ": " + ex.Message); }
            }
        }

        private void EnsureDefaultDownloadNodeSelected(AppSettings settings)
        {
            try
            {
                if(settings.WarpEmergencyEnabled){SelectProxyInMihomo(settings,settings.PrimaryGroupName,WarpConfig.Name);return;}
                if (ResumeTemporary(settings)) return;
                var candidates = FetchSelectableNodes(settings);
                if (candidates.Count == 0) return;

                if (settings.PrimaryGroupName == settings.AiGroupName || settings.PrimaryGroupName == "GLOBAL") return;
                string target = candidates.Contains(settings.DefaultDownloadNode) ? settings.DefaultDownloadNode :
                    candidates.Contains(settings.LastSelectedNode) ? settings.LastSelectedNode : candidates[0];
                SelectProxyInMihomo(settings, settings.PrimaryGroupName, target);
                Log("Active download node: " + target);
            }
            catch (Exception ex) { Log("EnsureDefaultDownloadNodeSelected warn: " + ex.Message); }
        }

        private void EnsureDefaultAiNodeSelected(AppSettings settings)
        {
            try
            {
                string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                var aiNodes = FetchGroupNodes(settings, aiGroup);
                if (aiNodes.Count == 0) return;

                if (_aiIpDriftDetected) { SelectProxyInMihomo(settings, aiGroup, "REJECT"); return; }
                string target = NodeScorer.FixedAiNode(settings, aiNodes);
                SelectProxyInMihomo(settings, aiGroup, target);
                _activeAiNode = target;
                Log("CareyAI node active: " + target);
            }
            catch (Exception ex) { Log("EnsureDefaultAiNodeSelected warn: " + ex.Message); }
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
                if (targetGroup == settings.PrimaryGroupName && !NodeScorer.IsDownloadNode(nm)) continue;
                if (!proxies.ContainsKey(nm)) continue;
                var nd = proxies[nm] as Dictionary<string, object>;
                if (nd == null || nd.ContainsKey("all") || !nd.ContainsKey("type") ||
                    !NodeScorer.IsRealNode(nm, Convert.ToString(nd["type"]))) continue;
                list.Add(nm);
            }
            return list;
        }

        private void SelectProxyInMihomo(AppSettings settings, string groupName, string nodeName)
        {
            if(nodeName==WarpConfig.Name&&(!settings.WarpEmergencyEnabled||groupName!="CareyProxy"))throw new InvalidOperationException();
            string enc = Uri.EscapeDataString(groupName);
            string body = new JavaScriptSerializer().Serialize(new Dictionary<string, string> { { "name", nodeName } });
            LoopbackHttp("PUT", settings.ControllerPort, "/proxies/" + enc, body, settings.ControllerSecret, 3000);
        }

        private int TestSingleDelay(AppSettings settings, string nodeName, string url = null)
        {
            try
            {
                string enc = Uri.EscapeDataString(nodeName);
                string probe = Uri.EscapeDataString(url ?? NodeScorer.GetProbeUrl(settings));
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
                string used=WarpConfig.ForCore(AppPaths.RuntimeConfigPath);
                psi.Arguments = string.Format("-d \"{0}\" -f \"{1}\"", AppPaths.DataDir, used);
                psi.WorkingDirectory = AppPaths.DataDir;
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;

                _coreProcess = new Process();
                _coreProcess.StartInfo = psi;
                _coreProcess.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) AppendCoreLog(e.Data); };
                _coreProcess.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (!string.IsNullOrEmpty(e.Data)) AppendCoreLog("[ERR] " + e.Data); };

                try{_coreProcess.Start();}
                catch{WarpConfig.Release(used,AppPaths.RuntimeConfigPath);throw;}
                if(used!=AppPaths.RuntimeConfigPath)ThreadPool.QueueUserWorkItem(delegate{
                    WaitForControllerReady(settings,10000);WarpConfig.Release(used,AppPaths.RuntimeConfigPath);
                });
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
            if (_stopping || !_shouldRunCore || UpgradeHandoff.Read(AppPaths.DataDir)!=null) return;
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
                    EnsureDefaultDownloadNodeSelected(settings);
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
            req.AllowAutoRedirect = false;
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
                ReloadFile(settings);
                ApplyConfiguredDefaults(settings);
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

        private string EnsureEmergencyToken()
        {
            lock (_emergencyLock)
            {
                if (!string.IsNullOrEmpty(_emergencyToken)) return _emergencyToken;
                // The installer grants ordinary users write access to data/. Keep this secret outside it.
                string path = AppPaths.EmergencyTokenPath;
                var acl = new System.Security.AccessControl.FileSecurity();
                acl.SetSecurityDescriptorSddlForm("D:P(A;;FA;;;SY)(A;;FA;;;BA)");
                if (File.Exists(path))
                {
                    if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return "";
                    File.SetAccessControl(path, acl);
                    string existing = File.ReadAllText(path, Encoding.ASCII).Trim();
                    if (!System.Text.RegularExpressions.Regex.IsMatch(existing, "^[a-f0-9]{64}$")) return "";
                    return _emergencyToken = existing;
                }
                byte[] bytes = new byte[32];
                using (var rng = new RNGCryptoServiceProvider()) rng.GetBytes(bytes);
                string token = BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant();
                using (var file = new FileStream(path, FileMode.CreateNew, System.Security.AccessControl.FileSystemRights.Write,
                                                 FileShare.None, 4096, FileOptions.None, acl))
                {
                    byte[] data = Encoding.ASCII.GetBytes(token);
                    file.Write(data, 0, data.Length);
                }
                return _emergencyToken = token;
            }
        }

        private static bool IsTailscaleIpv4(IPAddress addr)
        {
            if (addr == null) return false;
            if (addr.AddressFamily == AddressFamily.InterNetworkV6 && addr.IsIPv4MappedToIPv6)
                addr = addr.MapToIPv4();
            if (addr.AddressFamily != AddressFamily.InterNetwork) return false;
            byte[] b = addr.GetAddressBytes();
            return b.Length == 4 && b[0] == 100 && (b[1] & 0xC0) == 64;
        }

        private static bool IsTailscaleOrLoopback(IPAddress addr)
        {
            if (addr == null) return false;
            if (IPAddress.IsLoopback(addr)) return true;
            return IsTailscaleIpv4(addr);
        }

        private static string FindTailscaleIpv4()
        {
            try
            {
                foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up ||
                        (ni.Name + " " + ni.Description).IndexOf("Tailscale", StringComparison.OrdinalIgnoreCase) < 0) continue;
                    IPInterfaceProperties props = ni.GetIPProperties();
                    foreach (UnicastIPAddressInformation ua in props.UnicastAddresses)
                    {
                        if (IsTailscaleIpv4(ua.Address))
                            return ua.Address.ToString();
                    }
                }
            }
            catch { }
            return "";
        }

        private static bool ConstantTimeEquals(string a, string b)
        {
            if (a == null || b == null || a.Length != b.Length) return false;
            int diff = 0;
            for (int i = 0; i < a.Length; i++) diff |= (a[i] ^ b[i]);
            return diff == 0;
        }

        private void EnsureEmergencyFirewallRule(int port)
        {
            try
            {
                string ruleName = "CareyClash-Tailscale-Emergency-" + port;
                var psi = new ProcessStartInfo();
                psi.FileName = "cmd.exe";
                psi.Arguments = "/c netsh advfirewall firewall show rule name=\"" + ruleName + "\" >nul 2>&1 || netsh advfirewall firewall add rule name=\"" + ruleName + "\" dir=in action=allow protocol=TCP localport=" + port + " remoteip=100.64.0.0/10 profile=any";
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                using (var p = Process.Start(psi))
                {
                    if (p != null) p.WaitForExit(4000);
                }
            }
            catch { }
        }

        private void EnsureEmergencyListenerBound()
        {
            if (_stopping) return;
            lock (_emergencyLock)
            {
                var settings = SettingsStore.Load();
                int port = settings.EmergencyPort > 0 ? settings.EmergencyPort : 29092;
                string tsIp = FindTailscaleIpv4();
                if (_emergencyListener != null && _emergencyListener.IsListening && _emergencyBoundPort == port &&
                    string.Equals(_emergencyBoundIp, tsIp, StringComparison.Ordinal))
                {
                    return;
                }

                StopEmergencyHttpServerUnlocked();
                try { if (string.IsNullOrEmpty(EnsureEmergencyToken())) return; }
                catch { Log("Emergency listener disabled: restricted token unavailable."); return; }
                EnsureEmergencyFirewallRule(port);

                try
                {
                    var listener = new HttpListener();
                    listener.Prefixes.Add(string.Format("http://127.0.0.1:{0}/", port));
                    if (!string.IsNullOrEmpty(tsIp))
                    {
                        listener.Prefixes.Add(string.Format("http://{0}:{1}/", tsIp, port));
                    }
                    listener.Start();
                    _emergencyListener = listener;
                    _emergencyBoundIp = tsIp;
                    _emergencyBoundPort = port;
                    _emergencyThread = new Thread(EmergencyHttpLoop);
                    _emergencyThread.IsBackground = true;
                    _emergencyThread.Start();
                    Log("Emergency Tailscale API listening on 127.0.0.1:" + port + (string.IsNullOrEmpty(tsIp) ? " (Tailscale IP pending)" : (" and " + tsIp + ":" + port)));
                }
                catch (Exception ex)
                {
                    Log("Emergency Tailscale API bind failed: " + ex.Message);
                }
            }
        }

        private void StopEmergencyHttpServer()
        {
            lock (_emergencyLock) { StopEmergencyHttpServerUnlocked(); }
        }

        private void StopEmergencyHttpServerUnlocked()
        {
            try
            {
                if (_emergencyListener != null)
                {
                    _emergencyListener.Stop();
                    _emergencyListener.Close();
                    _emergencyListener = null;
                }
            }
            catch { }
            _emergencyBoundIp = "";
        }

        private void EmergencyHttpLoop()
        {
            while (!_stopping)
            {
                HttpListener listener;
                lock (_emergencyLock) { listener = _emergencyListener; }
                if (listener == null || !listener.IsListening) break;
                try
                {
                    var ctx = listener.GetContext();
                    ThreadPool.QueueUserWorkItem(HandleEmergencyContext, ctx);
                }
                catch { if (_stopping) break; }
            }
        }

        private void HandleEmergencyContext(object state)
        {
            var ctx = (HttpListenerContext)state;
            var ser = new JavaScriptSerializer();
            ser.MaxJsonLength = 10 * 1024 * 1024;
            try
            {
                IPAddress remoteAddr = (ctx.Request.RemoteEndPoint != null) ? ctx.Request.RemoteEndPoint.Address : null;
                IPAddress localAddr = ctx.Request.LocalEndPoint == null ? null : ctx.Request.LocalEndPoint.Address;
                if (!IsTailscaleOrLoopback(remoteAddr) || localAddr == null ||
                    (IPAddress.IsLoopback(remoteAddr) ? !IPAddress.IsLoopback(localAddr) : localAddr.ToString() != FindTailscaleIpv4()))
                {
                    WriteJson(ctx.Response, 403, "{\"error\":\"forbidden_source\"}");
                    return;
                }

                string expected = EnsureEmergencyToken();
                string auth = ctx.Request.Headers["Authorization"] ?? "";
                string provided = auth.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase) ? auth.Substring(7).Trim() : "";
                if (string.IsNullOrEmpty(expected) || !ConstantTimeEquals(provided, expected))
                {
                    WriteJson(ctx.Response, 401, "{\"error\":\"unauthorized\"}");
                    return;
                }

                string method = (ctx.Request.HttpMethod ?? "GET").ToUpperInvariant();
                string path = (ctx.Request.Url.AbsolutePath ?? "/").TrimEnd('/').ToLowerInvariant();
                var settings = SettingsStore.Load();

                if (method == "GET" && path == "/emergency/status")
                {
                    string primaryNow = "";
                    string aiNow = "";
                    try
                    {
                        string json = LoopbackHttp("GET", settings.ControllerPort, "/proxies", null, settings.ControllerSecret, 3000);
                        var root = ser.Deserialize<Dictionary<string, object>>(json);
                        var proxies = (root != null && root.ContainsKey("proxies")) ? root["proxies"] as Dictionary<string, object> : null;
                        if (proxies != null)
                        {
                            if (!string.IsNullOrEmpty(settings.PrimaryGroupName) && proxies.ContainsKey(settings.PrimaryGroupName))
                            {
                                var g = proxies[settings.PrimaryGroupName] as Dictionary<string, object>;
                                if (g != null && g.ContainsKey("now")) primaryNow = Convert.ToString(g["now"]);
                            }
                            string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                            if (proxies.ContainsKey(aiGroup))
                            {
                                var g = proxies[aiGroup] as Dictionary<string, object>;
                                if (g != null && g.ContainsKey("now")) aiNow = Convert.ToString(g["now"]);
                            }
                        }
                    }
                    catch { }

                    WriteJson(ctx.Response, 200, ser.Serialize(new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "coreRunning", IsCoreProcessAlive() },
                        { "mode", settings.Mode ?? "rule" },
                        { "tunEnabled", settings.TunEnabled },
                        { "killSwitchActive", File.Exists(AppPaths.KillSwitchMarkerPath) },
                        { "tailscaleIp", _emergencyBoundIp ?? "" },
                        { "primaryGroup", settings.PrimaryGroupName ?? "" },
                        { "primaryNow", primaryNow },
                        { "aiGroup", string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName },
                        { "aiNow", aiNow },
                        { "healthState", _healthState ?? "" }
                    }));
                    return;
                }

                if (method == "GET" && path == "/emergency/nodes")
                {
                    string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
                    var primaryNodes = FetchGroupNodes(settings, settings.PrimaryGroupName);
                    var aiNodes = FetchGroupNodes(settings, aiGroup);
                    WriteJson(ctx.Response, 200, ser.Serialize(new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "primaryGroup", settings.PrimaryGroupName ?? "" },
                        { "primaryNodes", primaryNodes },
                        { "aiGroup", aiGroup },
                        { "aiNodes", aiNodes }
                    }));
                    return;
                }

                if (method == "POST" && (path == "/emergency/switch" || path == "/emergency/switch-node"))
                {
                    if (ctx.Request.ContentLength64 < 0 || ctx.Request.ContentLength64 > 4096)
                    {
                        WriteJson(ctx.Response, 400, "{}");
                        return;
                    }
                    string rawBody = "";
                    using (var sr = new StreamReader(ctx.Request.InputStream, Encoding.UTF8)) { rawBody = sr.ReadToEnd(); }
                    var req = ser.Deserialize<Dictionary<string, object>>(rawBody);
                    string groupReq = (req != null && req.ContainsKey("group") && req["group"] != null) ? req["group"].ToString().Trim() : "";
                    string nodeReq = (req != null && req.ContainsKey("node") && req["node"] != null) ? req["node"].ToString().Trim() : "";
                    if (string.IsNullOrEmpty(groupReq) || string.IsNullOrEmpty(nodeReq))
                    {
                        WriteJson(ctx.Response, 400, "{\"error\":\"missing_group_or_node\"}");
                        return;
                    }

                    string targetGroup = settings.PrimaryGroupName;
                    if (targetGroup == settings.AiGroupName || targetGroup == "GLOBAL" ||
                        (groupReq != targetGroup && !string.Equals(groupReq, "primary", StringComparison.OrdinalIgnoreCase)))
                    {
                        WriteJson(ctx.Response, 403, "{\"error\":\"download_group_only\"}");
                        return;
                    }
                    var validNodes = FetchGroupNodes(settings, targetGroup);
                    if (!validNodes.Contains(nodeReq))
                    {
                        WriteJson(ctx.Response, 400, "{\"error\":\"node_not_found_in_group\"}");
                        return;
                    }

                    lock (_downloadLock)
                    {
                        var latest = SettingsStore.Load();
                        if (latest.PrimaryGroupName != targetGroup || latest.AiGroupName == targetGroup ||
                            !string.Equals(latest.Mode, "rule", StringComparison.OrdinalIgnoreCase) || _wifiBypassActive ||
                            string.IsNullOrEmpty(CurrentDownload(settings))) { WriteJson(ctx.Response, 409, "{}"); return; }
                        SelectProxyInMihomo(settings, targetGroup, nodeReq);
                        if (CurrentDownload(settings) != nodeReq) { WriteJson(ctx.Response, 409, "{}"); return; }
                        _recovery = new DownloadRecovery();
                        _downloadMessage = "";
                    }
                    Log("Emergency API switched group [" + targetGroup + "] -> " + nodeReq);
                    WriteJson(ctx.Response, 200, ser.Serialize(new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "group", targetGroup },
                        { "node", nodeReq }
                    }));
                    return;
                }

                if (method == "POST" && path == "/emergency/failover")
                {
                    // Strictly switches ONLY the regular PrimaryGroupName; NEVER drifts CareyAI!
                    string targetGroup = settings.PrimaryGroupName;
                    if (targetGroup == settings.AiGroupName || targetGroup == "GLOBAL")
                    {
                        WriteJson(ctx.Response, 403, "{}");
                        return;
                    }
                    var candidates = FetchGroupNodes(settings, targetGroup);
                    string currentNow = "";
                    try
                    {
                        string json = LoopbackHttp("GET", settings.ControllerPort, "/proxies/" + Uri.EscapeDataString(targetGroup), null, settings.ControllerSecret, 3000);
                        var g = ser.Deserialize<Dictionary<string, object>>(json);
                        if (g != null && g.ContainsKey("now")) currentNow = Convert.ToString(g["now"]);
                    }
                    catch { }

                    string bestNode = "";
                    int bestDelay = int.MaxValue;
                    int tested = 0;
                    candidates.Sort((a, b) => BackupRank(a, currentNow).CompareTo(BackupRank(b, currentNow)));
                    foreach (string cand in candidates)
                    {
                        if (string.Equals(cand, currentNow, StringComparison.Ordinal)) continue;
                        if (bestNode.Length > 0 && BackupRank(cand, currentNow) > BackupRank(bestNode, currentNow)) break;
                        if (++tested > 12) break;
                        int d = TestSingleDelay(settings, cand);
                        if (d > 0 && d < bestDelay)
                        {
                            bestDelay = d;
                            bestNode = cand;
                        }
                    }

                    if (string.IsNullOrEmpty(bestNode))
                    {
                        WriteJson(ctx.Response, 503, ser.Serialize(new Dictionary<string, object>
                        {
                            { "ok", false },
                            { "error", "no_healthy_backup_node" },
                            { "group", targetGroup ?? "" },
                            { "previous", currentNow }
                        }));
                        return;
                    }

                    lock (_downloadLock)
                    {
                        var latest = SettingsStore.Load();
                        if (!candidates.Contains(currentNow) || CurrentDownload(settings) != currentNow ||
                            latest.DefaultDownloadNode != settings.DefaultDownloadNode || latest.PrimaryGroupName != targetGroup ||
                            latest.AiGroupName == targetGroup || _wifiBypassActive || !string.Equals(latest.Mode, "rule", StringComparison.OrdinalIgnoreCase))
                        {
                            WriteJson(ctx.Response, 409, "{}");
                            return;
                        }
                        SelectProxyInMihomo(settings, targetGroup, bestNode);
                        if (CurrentDownload(settings) != bestNode) { WriteJson(ctx.Response, 409, "{}"); return; }
                        if (bestNode == _recovery.Origin) { _recovery = new DownloadRecovery(); _downloadMessage = ""; }
                        else
                        {
                            _recovery.Switched(currentNow, bestNode, settings.DefaultDownloadNode, _uptime.Elapsed.TotalSeconds);
                            _downloadMessage = "下载临时避险  " + _recovery.Origin + " → " + bestNode;
                        }
                    }
                    Log("Emergency failover switched [" + targetGroup + "] " + currentNow + " -> " + bestNode + " (" + bestDelay + "ms)");
                    WriteJson(ctx.Response, 200, ser.Serialize(new Dictionary<string, object>
                    {
                        { "ok", true },
                        { "group", targetGroup ?? "" },
                        { "previous", currentNow },
                        { "node", bestNode },
                        { "delayMs", bestDelay }
                    }));
                    return;
                }

                WriteJson(ctx.Response, 404, "{\"error\":\"not_found\"}");
            }
            catch (Exception ex)
            {
                Log("Emergency API error: " + ex.Message);
                try { WriteJson(ctx.Response, 500, ser.Serialize(new Dictionary<string, string> { { "error", ex.Message } })); }
                catch { }
            }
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

                if(FeatureRequest(ctx,path)||LocalAgent(ctx,path))return;
                if(pendingId!=null&&path!=""&&path!="/status"){
                    WriteJson(ctx.Response,409,AgentJson.Encode(AgentJson.Fail("confirmation_pending")));return;
                }
                if (path == "" || path == "/status")
                {
                    var st = new DaemonStatus();
                    st.ServiceReachable = true;
                    st.pendingConfirm=Pending();st.WarpEmergencyEnabled=settings.WarpEmergencyEnabled;st.netwatchAnomalyCount=anomalyCount;
                    st.CoreRunning = IsCoreProcessAlive();
                    lock (_coreLock) { st.CorePid = (_coreProcess != null && !_coreProcess.HasExited) ? _coreProcess.Id : 0; }
                    st.TunEnabled = settings.TunEnabled;
                    st.AutoHealEnabled = settings.AutoHealEnabled;
                    st.Mode = settings.Mode;
                    st.PrimaryGroup = settings.PrimaryGroupName;
                    st.AiGroup = settings.AiGroupName;
                    st.ActiveAiNode = AgentJson.Safe(_activeAiNode);
                    st.ActiveWifiSsid = _activeWifiSsid;
                    st.WifiBypassActive = _wifiBypassActive;
                    st.LastHealTime = _lastHealTime;
                    st.LastHealReason = _lastHealReason;
                    st.HealCount = _healCount;
                    st.DownloadRecovery = _downloadMessage;
                    st.HealthState = st.CoreRunning ? _healthState : "stopped";
                    st.LastError = AgentJson.Safe(_lastError);
                    st.AiHealthy = _aiHealthy;
                    st.AiExitIp = _aiExitIp;
                    st.AiIpDriftDetected = _aiIpDriftDetected;
                    st.AiIpDriftMessage = _aiIpDriftMessage;
                    st.KillSwitchActive = File.Exists(AppPaths.KillSwitchMarkerPath);
                    st.LastTakeoverReason = _lastTakeoverReason;
                    st.TakeoverCount = _takeoverCount;
                    WriteJson(ctx.Response, 200, ser.Serialize(st));
                    return;
                }

                if (path == "/start")
                {
                    _shouldRunCore = true;
                    string previousGroup = settings.PrimaryGroupName, previousAi = settings.AiSelectedNode;
                    ConfigBuilder.EnsureBuiltInSubscription(settings);
                    if (previousGroup != settings.PrimaryGroupName || previousAi != settings.AiSelectedNode) SettingsStore.Save(settings);
                    StartCoreInternal(settings);
                    var bgSettings = settings;
                    ThreadPool.QueueUserWorkItem(delegate
                    {
                        try
                        {
                            WaitForControllerReady(bgSettings, 8000);
                            if (bgSettings.SovereigntyGuardEnabled && bgSettings.TunEnabled) EnsureTunInterfaceMetric(true);
                            EnsureDefaultDownloadNodeSelected(bgSettings);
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
                            EnsureDefaultDownloadNodeSelected(bgSettings);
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
                    EnsureDefaultAiNodeSelected(settings);
                    string target = _activeAiNode;
                    FlushMihomoConnections(settings);

                    if (updateLocked)
                    {
                        Thread.Sleep(500);
                        string freshIp = ProbeClaudeTraceIpViaProxy(settings.MixedPort);
                        if (string.IsNullOrEmpty(freshIp) && !string.IsNullOrEmpty(_aiExitIp) && _aiExitIp != "--")
                            freshIp = _aiExitIp;
                        if (!string.IsNullOrEmpty(freshIp))
                        {
                            settings = SettingsStore.Load();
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
                            EnsureDefaultDownloadNodeSelected(bgSettings);
                            EnsureDefaultAiNodeSelected(bgSettings);
                            CheckWifiOnDemand(bgSettings);
                        }
                        catch { }
                    });
                    WriteJson(ctx.Response, 200, "{\"ok\":true}");
                    return;
                }

                if (path == "/retry_download" && ctx.Request.HttpMethod == "POST")
                {
                    ThreadPool.QueueUserWorkItem(delegate { CheckDownloads(SettingsStore.Load(), true); });
                    WriteJson(ctx.Response, 200, "{}");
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
                    File.AppendAllText(AppPaths.ServiceLogPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " [SVC] " + AgentJson.Safe(msg) + Environment.NewLine, Encoding.UTF8);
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
                    File.AppendAllText(AppPaths.CoreLogPath, AgentJson.Safe(msg) + Environment.NewLine, Encoding.UTF8);
                }
            }
            catch { }
        }
    }
}
