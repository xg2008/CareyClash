using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;

namespace CareyClash.Shared
{
    public static class ConfigBuilder
    {
        private static readonly object RuntimeConfigLock = new object();
        public static string DownloadSubscription(string url)
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | SecurityProtocolType.Tls11 | SecurityProtocolType.Tls;
            var req = (HttpWebRequest)WebRequest.Create(url);
            req.Method = "GET";
            req.Timeout = 20000;
            req.ReadWriteTimeout = 20000;
            req.UserAgent = "clash-verge/v1.7.7 mihomo/1.19.0";
            req.AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate;

            using (var resp = (HttpWebResponse)req.GetResponse())
            using (var stream = resp.GetResponseStream())
            using (var reader = new StreamReader(stream, Encoding.UTF8))
            {
                return reader.ReadToEnd();
            }
        }

        public static bool SyncGoogleLandingSubscription(AppSettings settings, out string err)
        {
            err = "";
            if (settings == null || string.IsNullOrEmpty(settings.GoogleLandingSubUrl)) return false;
            try
            {
                string raw = DownloadSubscription(settings.GoogleLandingSubUrl.Trim());
                if (!string.IsNullOrWhiteSpace(raw))
                {
                    File.WriteAllText(AppPaths.GoogleSubPath, raw, Encoding.UTF8);
                    return true;
                }
                err = "AI 通道订阅返回为空";
            }
            catch (Exception ex) { err = ex.Message; }
            return false;
        }

        public static void SyncGoogleLandingSubscription(AppSettings settings)
        {
            string err;
            SyncGoogleLandingSubscription(settings, out err);
        }

        public static bool HasDedicatedGoogleLandingSubscription(AppSettings settings)
        {
            if (settings == null || string.IsNullOrWhiteSpace(settings.GoogleLandingSubUrl)) return false;
            try
            {
                return File.Exists(AppPaths.GoogleSubPath) && new FileInfo(AppPaths.GoogleSubPath).Length > 20;
            }
            catch { return false; }
        }

        public static bool IsSingleSubscriptionReuseMode(AppSettings settings)
        {
            return !HasDedicatedGoogleLandingSubscription(settings);
        }

        public static int ImportFromTextOrUrl(string input, AppSettings settings, out string summary)
        {
            string trimmed = (input ?? "").Trim();
            if (string.IsNullOrEmpty(trimmed)) throw new Exception("输入内容不能为空。");

            string prevSubUrl = settings.SubscriptionUrl;
            string prevSubName = settings.SubscriptionName;
            string prevRawConfigPath = settings.RawConfigPath;
            string prevLastUpdatedUtc = settings.LastUpdatedUtc;
            var prevCustomNodes = settings.CustomSingleNodes != null
                ? new List<string>(settings.CustomSingleNodes)
                : new List<string>();

            string nextSubUrl = prevSubUrl;
            string nextSubName = prevSubName;
            var nextCustomNodes = new List<string>(prevCustomNodes);

            string rawContent = trimmed;
            if (trimmed.StartsWith("http://", StringComparison.OrdinalIgnoreCase) ||
                trimmed.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            {
                rawContent = DownloadSubscription(trimmed);
                nextSubUrl = trimmed;
                nextSubName = "下载代理通道 + AI双通道";
            }
            else if (File.Exists(trimmed))
            {
                rawContent = File.ReadAllText(trimmed, Encoding.UTF8);
                nextSubName = Path.GetFileName(trimmed);
            }
            else if (IsSingleNodeUri(trimmed))
            {
                if (!nextCustomNodes.Contains(trimmed)) nextCustomNodes.Add(trimmed);
                nextSubName = "自定义节点 (" + nextCustomNodes.Count + ")";
                rawContent = string.Join("\n", nextCustomNodes.ToArray());
            }

            bool hadOldRaw = File.Exists(AppPaths.RawSubscriptionPath);
            string oldRawContent = hadOldRaw ? File.ReadAllText(AppPaths.RawSubscriptionPath, Encoding.UTF8) : null;
            bool hadOldGoogle = File.Exists(AppPaths.GoogleSubPath);
            string oldGoogleContent = hadOldGoogle ? File.ReadAllText(AppPaths.GoogleSubPath, Encoding.UTF8) : null;

            try
            {
                settings.SubscriptionUrl = nextSubUrl;
                settings.SubscriptionName = nextSubName;
                settings.CustomSingleNodes = nextCustomNodes;

                File.WriteAllText(AppPaths.RawSubscriptionPath, rawContent, Encoding.UTF8);
                settings.RawConfigPath = AppPaths.RawSubscriptionPath;
                settings.LastUpdatedUtc = DateTime.UtcNow.ToString("yyyy-MM-dd HH:mm:ss");

                bool hasSecondSubUrl = !string.IsNullOrWhiteSpace(settings.GoogleLandingSubUrl);
                string gErr = "";
                bool gOk = false;
                if (hasSecondSubUrl)
                {
                    gOk = SyncGoogleLandingSubscription(settings, out gErr);
                }
                else
                {
                    // Single-subscription mode: remove stale secondary subscription file so AI channel cleanly reuses main nodes
                    try { if (File.Exists(AppPaths.GoogleSubPath)) File.Delete(AppPaths.GoogleSubPath); } catch { }
                }
                bool hasGoogleFile = hasSecondSubUrl && File.Exists(AppPaths.GoogleSubPath) && new FileInfo(AppPaths.GoogleSubPath).Length > 20;
                string aiGroupName = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;

                int nodeCount = BuildRuntimeConfig(rawContent, settings);
                SettingsStore.Save(settings);
                if (gOk || hasGoogleFile)
                    summary = string.Format("双通道配置已更新：下载通道 {0} 节点 + AI 代理通道 ({1})。", nodeCount, aiGroupName);
                else if (!hasSecondSubUrl)
                    summary = string.Format("单订阅双通道已启用：共 {0} 个节点，AI 代理组 ({1}) 已自动复用全部节点并关闭链式代理防自环，可与下载通道分别锁定不同节点。", nodeCount, aiGroupName);
                else
                    summary = string.Format("下载通道已更新 ({0} 节点)，AI 通道订阅拉取失败（{1}），已自动降级为单订阅双通道复用（防自环）。", nodeCount, string.IsNullOrEmpty(gErr) ? "网络超时" : gErr);
                return nodeCount;
            }
            catch
            {
                try
                {
                    if (hadOldRaw)
                        File.WriteAllText(AppPaths.RawSubscriptionPath, oldRawContent ?? "", Encoding.UTF8);
                    else
                        SafeDeleteFile(AppPaths.RawSubscriptionPath);
                }
                catch { }

                try
                {
                    if (hadOldGoogle)
                        File.WriteAllText(AppPaths.GoogleSubPath, oldGoogleContent ?? "", Encoding.UTF8);
                    else
                        SafeDeleteFile(AppPaths.GoogleSubPath);
                }
                catch { }

                settings.SubscriptionUrl = prevSubUrl;
                settings.SubscriptionName = prevSubName;
                settings.RawConfigPath = prevRawConfigPath;
                settings.LastUpdatedUtc = prevLastUpdatedUtc;
                settings.CustomSingleNodes = prevCustomNodes;
                throw;
            }
        }

        public static void WriteAndValidateRuntimeConfig(string yamlContent)
        {
            lock (RuntimeConfigLock)
            {
                string runtimePath = AppPaths.RuntimeConfigPath;
                string dataDir = AppPaths.DataDir.TrimEnd('\\', '/');
                string candidatePath = runtimePath + ".candidate";
                string lastGoodPath = runtimePath + ".last_good";
                string coreExe = AppPaths.CoreExePath;

                File.WriteAllText(candidatePath, yamlContent ?? "", Encoding.UTF8);

                if (!File.Exists(coreExe))
                {
                    PromoteCandidateToTarget(candidatePath, runtimePath);
                    return;
                }

                int exitCode = -1;
                bool timedOut = false;
                var outputBuf = new StringBuilder();
                var outputLock = new object();

                try
                {
                    var psi = new ProcessStartInfo
                    {
                        FileName = coreExe,
                        Arguments = string.Format("-t -d \"{0}\" -f \"{1}\"", dataDir, candidatePath),
                        WorkingDirectory = dataDir,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        WindowStyle = ProcessWindowStyle.Hidden,
                        RedirectStandardOutput = true,
                        RedirectStandardError = true,
                        StandardOutputEncoding = Encoding.UTF8,
                        StandardErrorEncoding = Encoding.UTF8
                    };

                    using (var proc = new Process())
                    {
                        proc.StartInfo = psi;
                        proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs e)
                        {
                            if (!string.IsNullOrEmpty(e.Data))
                            {
                                lock (outputLock) { outputBuf.AppendLine(e.Data); }
                            }
                        };
                        proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e)
                        {
                            if (!string.IsNullOrEmpty(e.Data))
                            {
                                lock (outputLock) { outputBuf.AppendLine(e.Data); }
                            }
                        };

                        if (!proc.Start())
                        {
                            throw new Exception("无法启动 mihomo 内核进程");
                        }
                        proc.BeginOutputReadLine();
                        proc.BeginErrorReadLine();

                        if (proc.WaitForExit(6000))
                        {
                            proc.WaitForExit();
                            exitCode = proc.ExitCode;
                        }
                        else
                        {
                            timedOut = true;
                            try { proc.Kill(); } catch { }
                            try { proc.WaitForExit(1000); } catch { }
                        }
                    }
                }
                catch (Exception ex)
                {
                    SafeDeleteFile(candidatePath);
                    RestoreLastGoodIfRuntimeMissing(runtimePath, lastGoodPath);
                    throw new Exception("新订阅/配置预检未通过（已自动保留上一份可用配置，未影响当前稳连）：" + ex.Message, ex);
                }

                if (!timedOut && exitCode == 0)
                {
                    PromoteCandidateToTarget(candidatePath, runtimePath);
                    try { File.Copy(runtimePath, lastGoodPath, true); } catch { }
                    SafeDeleteFile(candidatePath);
                    return;
                }

                SafeDeleteFile(candidatePath);
                RestoreLastGoodIfRuntimeMissing(runtimePath, lastGoodPath);

                string rawOut;
                lock (outputLock) { rawOut = outputBuf.ToString(); }
                string concise = timedOut
                    ? "内核预检超时（>6秒）" + (string.IsNullOrWhiteSpace(rawOut) ? "" : "；" + ExtractConciseMihomoError(rawOut, exitCode))
                    : ExtractConciseMihomoError(rawOut, exitCode);
                throw new Exception("新订阅/配置预检未通过（已自动保留上一份可用配置，未影响当前稳连）：" + concise);
            }
        }

        private static void PromoteCandidateToTarget(string candidatePath, string targetPath)
        {
            try
            {
                if (File.Exists(targetPath))
                {
                    File.Replace(candidatePath, targetPath, null, true);
                }
                else
                {
                    File.Move(candidatePath, targetPath);
                }
            }
            catch
            {
                File.Copy(candidatePath, targetPath, true);
                SafeDeleteFile(candidatePath);
            }
        }

        private static void RestoreLastGoodIfRuntimeMissing(string runtimePath, string lastGoodPath)
        {
            try
            {
                if (!File.Exists(runtimePath) && File.Exists(lastGoodPath))
                {
                    File.Copy(lastGoodPath, runtimePath, true);
                }
            }
            catch { }
        }

        private static void SafeDeleteFile(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }

        private static string ExtractConciseMihomoError(string rawOutput, int exitCode)
        {
            if (string.IsNullOrWhiteSpace(rawOutput))
            {
                return string.Format("mihomo 校验退出码 {0}", exitCode);
            }

            string cleaned = Regex.Replace(rawOutput, @"\x1B\[[0-9;]*[A-Za-z]", "");
            string[] lines = cleaned.Replace("\r\n", "\n").Split('\n');
            var primaryErrors = new List<string>();
            var fallbackErrors = new List<string>();
            string lastNonEmpty = "";

            for (int i = 0; i < lines.Length; i++)
            {
                string line = lines[i].Trim();
                if (string.IsNullOrEmpty(line)) continue;
                lastNonEmpty = line;

                bool isLogError = line.IndexOf("level=error", StringComparison.OrdinalIgnoreCase) >= 0
                    || line.IndexOf("level=fatal", StringComparison.OrdinalIgnoreCase) >= 0;

                if (isLogError)
                {
                    var m = Regex.Match(line, @"msg=""((?:[^""\\]|\\.)+)""");
                    string extracted = m.Success
                        ? m.Groups[1].Value.Replace("\\\"", "\"").Replace("\\\\", "\\").Trim()
                        : line;
                    if (!string.IsNullOrEmpty(extracted) && !primaryErrors.Contains(extracted))
                    {
                        primaryErrors.Add(extracted);
                    }
                }
                else if (line.IndexOf("error", StringComparison.OrdinalIgnoreCase) >= 0
                    || line.IndexOf("failed", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    if (!fallbackErrors.Contains(line)) fallbackErrors.Add(line);
                }
            }

            string summary;
            if (primaryErrors.Count > 0) summary = string.Join(" | ", primaryErrors.ToArray());
            else if (fallbackErrors.Count > 0) summary = string.Join(" | ", fallbackErrors.ToArray());
            else summary = lastNonEmpty;

            if (string.IsNullOrWhiteSpace(summary)) summary = string.Format("mihomo 校验退出码 {0}", exitCode);
            if (summary.Length > 260) summary = summary.Substring(0, 257) + "...";
            return summary;
        }

        public static int EnsureBuiltInSubscription(AppSettings settings)
        {
            if (!File.Exists(AppPaths.GoogleSubPath) && !string.IsNullOrEmpty(settings.GoogleLandingSubUrl))
            {
                SyncGoogleLandingSubscription(settings);
            }

            if (File.Exists(AppPaths.RawSubscriptionPath))
            {
                string existing = File.ReadAllText(AppPaths.RawSubscriptionPath, Encoding.UTF8);
                if (!string.IsNullOrWhiteSpace(existing)) return BuildRuntimeConfig(existing, settings);
            }
            if (!string.IsNullOrEmpty(settings.SubscriptionUrl))
            {
                try
                {
                    string summary;
                    return ImportFromTextOrUrl(settings.SubscriptionUrl, settings, out summary);
                }
                catch { }
            }
            return RebuildFromSaved(settings);
        }

        public static int RebuildFromSaved(AppSettings settings)
        {
            if (!File.Exists(AppPaths.GoogleSubPath) && !string.IsNullOrEmpty(settings.GoogleLandingSubUrl))
            {
                SyncGoogleLandingSubscription(settings);
            }
            if (File.Exists(AppPaths.RawSubscriptionPath))
            {
                string raw = File.ReadAllText(AppPaths.RawSubscriptionPath, Encoding.UTF8);
                return BuildRuntimeConfig(raw, settings);
            }
            if (settings.CustomSingleNodes != null && settings.CustomSingleNodes.Count > 0)
            {
                string raw = string.Join("\n", settings.CustomSingleNodes.ToArray());
                return BuildRuntimeConfig(raw, settings);
            }
            string minimal = BuildHeaderYaml(settings) +
                "proxies: []\nproxy-groups:\n  - name: CareyProxy\n    type: select\n    proxies:\n      - DIRECT\nrules:\n  - MATCH,DIRECT\n";
            File.WriteAllText(AppPaths.RuntimeConfigPath, minimal, Encoding.UTF8);
            settings.RuntimeConfigPath = AppPaths.RuntimeConfigPath;
            settings.PrimaryGroupName = "CareyProxy";
            return 0;
        }

        public static int BuildRuntimeConfig(string rawContent, AppSettings settings)
        {
            string content = (rawContent ?? "").Trim();
            if (LooksLikeClashYaml(content)) return BuildFromClashYaml(content, settings);

            string decoded = TryDecodeBase64(content);
            if (!string.IsNullOrEmpty(decoded))
            {
                if (LooksLikeClashYaml(decoded)) return BuildFromClashYaml(decoded, settings);
                content = decoded;
            }

            var yamlProxies = new List<string>();
            var nodeNames = new List<string>();
            string[] lines = content.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
            int idx = 1;
            foreach (string rawLine in lines)
            {
                string line = rawLine.Trim();
                if (string.IsNullOrEmpty(line) || line.StartsWith("#")) continue;
                string nodeName;
                string yamlItem = ConvertUriToClashProxyYaml(line, idx, out nodeName);
                if (!string.IsNullOrEmpty(yamlItem))
                {
                    string uniqueName = nodeName;
                    int dup = 2;
                    while (nodeNames.Contains(uniqueName)) { uniqueName = nodeName + " #" + dup; dup++; }
                    if (uniqueName != nodeName) yamlItem = yamlItem.Replace("name: " + YamlQuote(nodeName), "name: " + YamlQuote(uniqueName));
                    nodeNames.Add(uniqueName);
                    yamlProxies.Add(yamlItem);
                    idx++;
                }
            }

            if (yamlProxies.Count == 0)
            {
                throw new Exception("未能识别有效节点。请确认输入的是 Clash YAML 配置、通用订阅链接或节点链接。");
            }

            string primaryGroup = "CareyProxy";
            var relayCandidates = BuildRelayCandidates(settings, nodeNames);
            bool useHighAvailRelay = settings.EnableAiChainRelay && settings.EnableHighAvailRelay
                && HasDedicatedGoogleLandingSubscription(settings) && relayCandidates.Count > 0;
            string relayTarget = useHighAvailRelay ? "CareyRelay" : primaryGroup;

            List<string> googleProxyBlocks;
            List<string> googleNodeNames;
            ExtractGoogleLandingProxies(settings, relayTarget, new HashSet<string>(nodeNames, StringComparer.Ordinal), out googleProxyBlocks, out googleNodeNames);
            bool emitCareyRelay = useHighAvailRelay && googleNodeNames.Count > 0;

            var sb = new StringBuilder();
            sb.Append(BuildHeaderYaml(settings));
            sb.AppendLine("proxies:");
            foreach (string p in yamlProxies) sb.AppendLine(p);
            foreach (string gp in googleProxyBlocks) sb.AppendLine(gp);

            string aiGroupName = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
            bool hasAiGroup = googleNodeNames.Count > 0 || nodeNames.Count > 0;

            sb.AppendLine("proxy-groups:");
            if (emitCareyRelay) AppendCareyRelayGroup(sb, relayCandidates);
            AppendAiProxyGroup(sb, settings, primaryGroup, googleNodeNames, nodeNames);
            sb.AppendLine("  - name: CareyProxy");
            sb.AppendLine("    type: select");
            sb.AppendLine("    proxies:");
            PromoteNode(nodeNames, settings.DefaultDownloadNode);
            foreach (string n in nodeNames) sb.AppendLine("      - " + YamlQuote(n));
            sb.AppendLine("      - DIRECT");

            sb.AppendLine("rules:");
            AppendInjectedRules(sb, settings, primaryGroup, hasAiGroup ? aiGroupName : primaryGroup);
            sb.AppendLine("  - DOMAIN-SUFFIX,local,DIRECT");
            sb.AppendLine("  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve");
            sb.AppendLine("  - GEOIP,LAN,DIRECT,no-resolve");
            sb.AppendLine("  - GEOIP,CN,DIRECT");
            sb.AppendLine("  - MATCH,CareyProxy");

            WriteAndValidateRuntimeConfig(sb.ToString());
            settings.RuntimeConfigPath = AppPaths.RuntimeConfigPath;
            settings.PrimaryGroupName = primaryGroup;
            return nodeNames.Count;
        }

        private static void ExtractGoogleLandingProxies(
            AppSettings settings,
            string relayGroup,
            HashSet<string> existingNames,
            out List<string> proxyBlocks,
            out List<string> nodeNames)
        {
            proxyBlocks = new List<string>();
            nodeNames = new List<string>();

            if (settings == null || string.IsNullOrWhiteSpace(settings.GoogleLandingSubUrl)) return;
            if (!File.Exists(AppPaths.GoogleSubPath)) return;
            string raw = File.ReadAllText(AppPaths.GoogleSubPath, Encoding.UTF8);
            if (string.IsNullOrWhiteSpace(raw)) return;

            string[] lines = raw.Replace("\r\n", "\n").Split('\n');
            bool inProxies = false;
            var currentBlock = new List<string>();

            for (int i = 0; i < lines.Length; i++)
            {
                string line = lines[i].TrimEnd();
                if (line.Length > 0 && !char.IsWhiteSpace(line[0]) && !line.StartsWith("#"))
                {
                    int cIdx = line.IndexOf(':');
                    if (cIdx > 0)
                    {
                        string topKey = line.Substring(0, cIdx).Trim();
                        if (inProxies)
                        {
                            FlushGoogleProxyBlock(currentBlock, settings, relayGroup, existingNames, proxyBlocks, nodeNames);
                            currentBlock.Clear();
                        }
                        inProxies = string.Equals(topKey, "proxies", StringComparison.OrdinalIgnoreCase);
                        continue;
                    }
                }
                if (!inProxies) continue;

                string trimmed = line.Trim();
                if (string.IsNullOrEmpty(trimmed) || trimmed.StartsWith("#")) continue;

                if (trimmed.StartsWith("- "))
                {
                    if (currentBlock.Count > 0)
                    {
                        FlushGoogleProxyBlock(currentBlock, settings, relayGroup, existingNames, proxyBlocks, nodeNames);
                        currentBlock.Clear();
                    }
                    currentBlock.Add(line);
                }
                else if (currentBlock.Count > 0)
                {
                    currentBlock.Add(line);
                }
            }
            if (currentBlock.Count > 0)
            {
                FlushGoogleProxyBlock(currentBlock, settings, relayGroup, existingNames, proxyBlocks, nodeNames);
            }
        }

        private static void FlushGoogleProxyBlock(
            List<string> blockLines,
            AppSettings settings,
            string relayGroup,
            HashSet<string> existingNames,
            List<string> proxyBlocks,
            List<string> nodeNames)
        {
            if (blockLines == null || blockLines.Count == 0) return;
            string firstTrim = blockLines[0].Trim();

            // Flow style: - {name: ..., server: ...}
            if (firstTrim.StartsWith("- {") && firstTrim.EndsWith("}"))
            {
                var m = Regex.Match(firstTrim, @"name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                if (!m.Success) return;
                string origName = !string.IsNullOrEmpty(m.Groups[1].Value) ? m.Groups[1].Value
                    : (!string.IsNullOrEmpty(m.Groups[2].Value) ? m.Groups[2].Value : m.Groups[3].Value.Trim());
                string finalName = EnsureUniqueGoogleName(origName, existingNames);

                string line = "  " + firstTrim;
                if (finalName != origName)
                {
                    line = Regex.Replace(line, @"name\s*:\s*(?:""[^""]+""|'[^']+'|[^,}]+)", "name: " + YamlQuote(finalName), RegexOptions.None);
                }
                if (settings.EnableAiChainRelay && !string.IsNullOrEmpty(relayGroup) &&
                    line.IndexOf("dialer-proxy", StringComparison.OrdinalIgnoreCase) < 0)
                {
                    int closeIdx = line.LastIndexOf('}');
                    if (closeIdx > 0)
                    {
                        line = line.Substring(0, closeIdx) + ", dialer-proxy: " + YamlQuote(relayGroup) + "}";
                    }
                }
                existingNames.Add(finalName);
                nodeNames.Add(finalName);
                proxyBlocks.Add(line);
                return;
            }

            // Block style:
            //   - name: xxx
            //     type: ...
            string extractedName = "";
            int nameLineIdx = -1;
            bool hasDialerProxy = false;
            for (int i = 0; i < blockLines.Count; i++)
            {
                string t = blockLines[i].Trim();
                if (t.StartsWith("- name:"))
                {
                    extractedName = UnquoteYaml(t.Substring(7).Trim());
                    nameLineIdx = i;
                }
                else if (t.StartsWith("name:") && string.IsNullOrEmpty(extractedName))
                {
                    extractedName = UnquoteYaml(t.Substring(5).Trim());
                    nameLineIdx = i;
                }
                if (t.StartsWith("dialer-proxy:", StringComparison.OrdinalIgnoreCase)) hasDialerProxy = true;
            }
            if (string.IsNullOrEmpty(extractedName)) return;

            string uniqueName = EnsureUniqueGoogleName(extractedName, existingNames);
            var sb = new StringBuilder();
            for (int i = 0; i < blockLines.Count; i++)
            {
                string l = blockLines[i];
                if (i == nameLineIdx && uniqueName != extractedName)
                {
                    int colon = l.IndexOf(':');
                    if (colon > 0) l = l.Substring(0, colon + 1) + " " + YamlQuote(uniqueName);
                }
                sb.AppendLine(l);
            }
            if (settings.EnableAiChainRelay && !string.IsNullOrEmpty(relayGroup) && !hasDialerProxy)
            {
                // Detect property indentation from line 1 or default 4 spaces
                string propIndent = "    ";
                if (blockLines.Count > 1)
                {
                    int spCount = 0;
                    while (spCount < blockLines[1].Length && blockLines[1][spCount] == ' ') spCount++;
                    if (spCount >= 2) propIndent = new string(' ', spCount);
                }
                sb.AppendLine(propIndent + "dialer-proxy: " + YamlQuote(relayGroup));
            }
            existingNames.Add(uniqueName);
            nodeNames.Add(uniqueName);
            proxyBlocks.Add(sb.ToString().TrimEnd());
        }

        private static string EnsureUniqueGoogleName(string name, HashSet<string> existing)
        {
            string candidate = name;
            if (existing.Contains(candidate)) candidate = "[AI通道] " + name;
            int idx = 2;
            while (existing.Contains(candidate)) { candidate = "[AI通道] " + name + " #" + idx; idx++; }
            return candidate;
        }

        private static List<string> BuildRelayCandidates(AppSettings settings, List<string> mainNodeNames)
        {
            var candidates = new List<string>();
            if (mainNodeNames == null || mainNodeNames.Count == 0) return candidates;
            var seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (string n in mainNodeNames)
            {
                if (string.IsNullOrWhiteSpace(n) || n == "DIRECT" || n == "REJECT" || NodeScorer.IsInfoNode(n)) continue;
                if (seen.Add(n)) candidates.Add(n);
            }
            string pinnedTw = settings != null ? (settings.DefaultDownloadNode ?? "") : "";
            candidates.Sort(delegate(string a, string b)
            {
                int ra = GetRelayOrderRank(a, pinnedTw);
                int rb = GetRelayOrderRank(b, pinnedTw);
                if (ra != rb) return ra.CompareTo(rb);
                return string.Compare(a, b, StringComparison.Ordinal);
            });
            if (candidates.Count > 12) candidates = candidates.GetRange(0, 12);
            return candidates;
        }

        private static int GetRelayOrderRank(string name, string pinnedTw)
        {
            if (!string.IsNullOrEmpty(pinnedTw) && string.Equals(name, pinnedTw, StringComparison.Ordinal)) return -1;
            if (NodeScorer.IsTaiwanNode(name)) return 0;
            if (NodeScorer.IsJapanNode(name)) return 1;
            if (NodeScorer.IsSingaporeNode(name)) return 2;
            return 3;
        }

        private static void AppendCareyRelayGroup(StringBuilder sb, List<string> relayCandidates)
        {
            if (relayCandidates == null || relayCandidates.Count == 0) return;
            sb.AppendLine("  - name: \"CareyRelay\"");
            sb.AppendLine("    type: fallback");
            sb.AppendLine("    url: \"http://cp.cloudflare.com/generate_204\"");
            sb.AppendLine("    interval: 120");
            sb.AppendLine("    proxies:");
            foreach (string n in relayCandidates) sb.AppendLine("      - " + YamlQuote(n));
        }

        private static void AppendAiProxyGroup(StringBuilder sb, AppSettings settings, string primaryGroup, List<string> googleNodeNames, List<string> fallbackMainNodes)
        {
            bool hasDedicatedAi = googleNodeNames != null && googleNodeNames.Count > 0;
            var sourceNodes = new List<string>();
            if (hasDedicatedAi)
            {
                sourceNodes.AddRange(googleNodeNames);
            }
            else if (fallbackMainNodes != null && fallbackMainNodes.Count > 0)
            {
                // Single-Subscription Auto-Reuse Dual-Channel:
                // Reuse all valid nodes from the single subscription directly (no dialer-proxy -> zero self-loop)
                foreach (string n in fallbackMainNodes)
                {
                    if (!string.IsNullOrWhiteSpace(n) && !NodeScorer.IsInfoNode(n) && !sourceNodes.Contains(n))
                        sourceNodes.Add(n);
                }
            }
            if (sourceNodes.Count == 0) return;

            string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;

            var ordered = new List<string>(sourceNodes);
            PromoteNode(ordered, settings.DefaultAiNode);

            sb.AppendLine("  - name: " + YamlQuote(aiGroup));
            sb.AppendLine("    type: select");
            sb.AppendLine("    proxies:");
            foreach (string gn in ordered) sb.AppendLine("      - " + YamlQuote(gn));
            if (hasDedicatedAi)
                sb.AppendLine("      - " + YamlQuote(primaryGroup));
            else
                sb.AppendLine("      - DIRECT");
            sb.AppendLine("      - REJECT");
        }

        private static void PromoteNode(List<string> nodes, string preferred)
        {
            if (!NodeScorer.IsRealNode(preferred, null)) return;
            int index = nodes.IndexOf(preferred);
            if (index <= 0) return;
            nodes.RemoveAt(index);
            nodes.Insert(0, preferred);
        }

        // Only reorder members of the selected download group, never a nested group's members.
        private static void PromoteBlockNode(string[] lines, int start, string preferred)
        {
            if (!NodeScorer.IsRealNode(preferred, null)) return;
            int indent = lines[start].Length - lines[start].TrimStart().Length;
            for (int i = start + 1; i < lines.Length; i++)
            {
                string part = lines[i].Trim();
                if (part.Length == 0 || part.StartsWith("#")) continue;
                if (lines[i].Length - lines[i].TrimStart().Length <= indent) break;
                if (!part.StartsWith("proxies:")) continue;
                if (part.Contains("["))
                {
                    lines[i] = PromoteInlineNode(lines[i], preferred);
                    return;
                }
                int first = -1;
                for (int j = i + 1; j < lines.Length; j++)
                {
                    string item = lines[j].Trim();
                    if (item.Length == 0 || item.StartsWith("#")) continue;
                    if (!item.StartsWith("- ") || lines[j].Length - lines[j].TrimStart().Length <= indent) break;
                    if (first < 0) first = j;
                    if (UnquoteYaml(item.Substring(2).Trim()) != preferred) continue;
                    string match = lines[j];
                    Array.Copy(lines, first, lines, first + 1, j - first);
                    lines[first] = match;
                    break;
                }
                return;
            }
        }

        private static string PromoteInlineNode(string line, string preferred)
        {
            int left = line.IndexOf('['), right = line.LastIndexOf(']');
            if (left < 0 || right <= left) return line;
            var items = SplitFlowYamlItems(line.Substring(left + 1, right - left - 1));
            int index = items.FindIndex(delegate(string item) { return UnquoteYaml(item.Trim()) == preferred; });
            if (index <= 0) return line;
            string target = items[index];
            items.RemoveAt(index);
            items.Insert(0, target);
            return line.Substring(0, left + 1) + string.Join(", ", items.ToArray()) + line.Substring(right);
        }

        private static void AppendInjectedRules(StringBuilder sb, AppSettings settings, string primaryGroup, string aiGroup)
        {
            // 0. Block QUIC UDP 443 to prevent airport UDP blackhole
            if (settings.BlockQuic) sb.AppendLine("  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT");

            // 1. User's explicit custom rules always take highest priority
            if (settings.CustomRules != null)
            {
                foreach (string r in settings.CustomRules)
                {
                    string rule = (r ?? "").Trim();
                    if (string.IsNullOrEmpty(rule) || rule.StartsWith("#")) continue;
                    string resolved = rule.Replace("{PROXY}", primaryGroup).Replace("{AI}", aiGroup);
                    sb.AppendLine("  - " + resolved);
                }
            }

            // 2. Module: Privacy & Telemetry Block (Shadowrocket Module #5)
            if (settings.ModulePrivacyBlock)
            {
                string[] blockDomains = new[]
                {
                    "adservice.google.com", "doubleclick.net", "googlesyndication.com",
                    "telemetry.microsoft.com", "vortex.data.microsoft.com", "settings-win.data.microsoft.com"
                };
                foreach (string d in blockDomains) sb.AppendLine("  - DOMAIN-SUFFIX," + d + ",REJECT");
            }

            // 3. Module: route media and heavy downloads through the download group.
            // Placed BEFORE Google AI rules so YouTube / Chrome downloads stay on Airport!
            if (settings.ModuleVideoAirport)
            {
                string[] videoDownloadDomains = new[]
                {
                    "youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "ggpht.com", "youtubei.googleapis.com",
                    "dl.google.com", "gvt1.com", "gvt2.com", "redirector.gvt1.com",
                    "storage.googleapis.com",
                    "netflix.com", "nflxvideo.net", "nflximg.net", "nflxso.net",
                    "tiktok.com", "tiktokv.com", "tiktokcdn.com",
                    "twitch.tv", "ttvnw.net", "vimeo.com", "disneyplus.com", "spotify.com", "scdn.co",
                    "objects.githubusercontent.com", "release-assets.githubusercontent.com", "githubassets.com",
                    "docker.io", "registry-1.docker.io", "production.cloudflare.docker.com",
                    "steamcontent.com", "steamstatic.com", "akamaihd.net"
                };
                foreach (string d in videoDownloadDomains) sb.AppendLine("  - DOMAIN-SUFFIX," + d + "," + primaryGroup);
            }

            // 4. Module: All AI Platforms -> Google Pure Landing (CareyAI)
            if (settings.ModuleAiGoogle)
            {
                string[] aiDomains = new[]
                {
                    // Claude / Anthropic & Risk-Control / Turnstile / Billing / Telemetry Domains
                    "claude.ai", "anthropic.com", "claude.com", "claudeusercontent.com",
                    "challenges.cloudflare.com", "turnstile.cloudflare.com",
                    "statsig.anthropic.com", "statsigapi.net", "featuregates.org",
                    "a-cdn.anthropic.com", "servd-anthropic-website.b-cdn.net",
                    "stripe.com", "stripe.network", "js.stripe.com",
                    "intercom.io", "intercomcdn.com", "sentry.io",
                    "segment.io", "segment.com", "auth0.com", "gravatar.com",
                    // Google / Gemini / Antigravity / AI Studio / Cloud Code
                    "gemini.google.com", "aistudio.google.com", "generativelanguage.googleapis.com",
                    "alkalimakersuite-pa.clients6.google.com", "deepmind.com", "deepmind.google",
                    "notebooklm.google.com", "labs.google", "antigravity.google", "antigravity.dev",
                    "codeassist.google.com", "cloudcode-pa.googleapis.com", "googleapis.com",
                    "google.com", "gstatic.com", "googleusercontent.com", "usercontent.google.com", "accounts.google.com", "g.co",
                    // OpenAI / ChatGPT / Codex / Sora
                    "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
                    // Cursor / Copilot / Perplexity / xAI / Grok / HuggingFace
                    "cursor.sh", "cursor.com", "api.githubcopilot.com", "copilot-proxy.githubusercontent.com",
                    "perplexity.ai", "poe.com", "x.ai", "grok.com", "groq.com",
                    "mistral.ai", "cohere.ai", "huggingface.co", "midjourney.com", "replicate.com"
                };
                foreach (string d in aiDomains) sb.AppendLine("  - DOMAIN-SUFFIX," + d + "," + aiGroup);
            }

            // 5. Module: China Direct (Fast local direct, zero proxy traffic)
            if (settings.ModuleCnDirect)
            {
                string[] cnDomains = new[]
                {
                    "cn", "baidu.com", "bdstatic.com", "qq.com", "weixin.qq.com", "wechat.com",
                    "taobao.com", "tmall.com", "alicdn.com", "aliyun.com", "aliyuncs.com",
                    "jd.com", "360buyimg.com", "bilibili.com", "hdslb.com", "zhihu.com",
                    "douyin.com", "bytedance.com", "feishu.cn", "dingtalk.com",
                    "163.com", "126.com", "mi.com", "xiaomi.com", "huawei.com", "wps.cn", "meituan.com"
                };
                foreach (string d in cnDomains) sb.AppendLine("  - DOMAIN-SUFFIX," + d + ",DIRECT");
            }
        }

        private static int BuildFromClashYaml(string yaml, AppSettings settings)
        {
            var managedTopKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
            {
                "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
                "allow-lan", "bind-address", "mode", "log-level", "ipv6",
                "external-controller", "secret", "unified-delay", "tcp-concurrent",
                "keep-alive-interval", "find-process-mode", "dns", "tun", "profile"
            };

            string[] lines = yaml.Replace("\r\n", "\n").Split('\n');
            int proxyCount = 0;
            string detectedSelectGroup = "";
            bool inProxies = false;
            bool inProxyGroups = false;
            string currentGroupName = "";
            var existingProxyNames = new HashSet<string>(StringComparer.Ordinal);
            var mainNodeNames = new List<string>();

            for (int i = 0; i < lines.Length; i++)
            {
                string trimEnd = lines[i].TrimEnd();
                if (trimEnd.Length > 0 && !char.IsWhiteSpace(trimEnd[0]) && !trimEnd.StartsWith("#"))
                {
                    int colonIdx = trimEnd.IndexOf(':');
                    if (colonIdx > 0)
                    {
                        string topKey = trimEnd.Substring(0, colonIdx).Trim();
                        inProxies = string.Equals(topKey, "proxies", StringComparison.OrdinalIgnoreCase);
                        inProxyGroups = string.Equals(topKey, "proxy-groups", StringComparison.OrdinalIgnoreCase);
                    }
                }
                if (inProxies)
                {
                    string t = trimEnd.Trim();
                    if (t.StartsWith("- {"))
                    {
                        proxyCount++;
                        var m = Regex.Match(t, @"name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                        if (m.Success)
                        {
                            string nm = !string.IsNullOrEmpty(m.Groups[1].Value) ? m.Groups[1].Value
                                : (!string.IsNullOrEmpty(m.Groups[2].Value) ? m.Groups[2].Value : m.Groups[3].Value.Trim());
                            if (!string.IsNullOrEmpty(nm))
                            {
                                existingProxyNames.Add(nm);
                                if (!NodeScorer.IsInfoNode(nm) && !mainNodeNames.Contains(nm)) mainNodeNames.Add(nm);
                            }
                        }
                    }
                    else if (t.StartsWith("- name:"))
                    {
                        proxyCount++;
                        string nm = UnquoteYaml(t.Substring(7).Trim());
                        if (!string.IsNullOrEmpty(nm))
                        {
                            existingProxyNames.Add(nm);
                            if (!NodeScorer.IsInfoNode(nm) && !mainNodeNames.Contains(nm)) mainNodeNames.Add(nm);
                        }
                    }
                }
                else if (inProxyGroups)
                {
                    string t = trimEnd.Trim();
                    if (t.StartsWith("- {") && string.IsNullOrEmpty(detectedSelectGroup))
                    {
                        var tm = Regex.Match(t, @"type\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                        string gtype = tm.Success
                            ? (!string.IsNullOrEmpty(tm.Groups[1].Value) ? tm.Groups[1].Value : (!string.IsNullOrEmpty(tm.Groups[2].Value) ? tm.Groups[2].Value : tm.Groups[3].Value.Trim()))
                            : "";
                        if (string.Equals(gtype, "select", StringComparison.OrdinalIgnoreCase))
                        {
                            var nm = Regex.Match(t, @"name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                            if (nm.Success)
                            {
                                string gname = !string.IsNullOrEmpty(nm.Groups[1].Value) ? nm.Groups[1].Value
                                    : (!string.IsNullOrEmpty(nm.Groups[2].Value) ? nm.Groups[2].Value : nm.Groups[3].Value.Trim());
                                if (!string.IsNullOrEmpty(gname)) detectedSelectGroup = gname;
                            }
                        }
                    }
                    else if (t.StartsWith("- name:")) currentGroupName = UnquoteYaml(t.Substring(7).Trim());
                    else if (t.StartsWith("name:") && string.IsNullOrEmpty(currentGroupName)) currentGroupName = UnquoteYaml(t.Substring(5).Trim());
                    else if (t.StartsWith("type:") && string.IsNullOrEmpty(detectedSelectGroup))
                    {
                        string gtype = UnquoteYaml(t.Substring(5).Trim());
                        if (string.Equals(gtype, "select", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrEmpty(currentGroupName))
                        {
                            detectedSelectGroup = currentGroupName;
                        }
                    }
                }
            }

            string primaryGroup = string.IsNullOrEmpty(detectedSelectGroup) ? "GLOBAL" : detectedSelectGroup;

            // Extract Google AI landing proxies and wrap with dialer-proxy -> CareyRelay (or primaryGroup)
            var relayCandidates = BuildRelayCandidates(settings, mainNodeNames);
            bool useHighAvailRelay = settings.EnableAiChainRelay && settings.EnableHighAvailRelay
                && HasDedicatedGoogleLandingSubscription(settings) && relayCandidates.Count > 0;
            string relayTarget = useHighAvailRelay ? "CareyRelay" : primaryGroup;

            List<string> googleProxyBlocks;
            List<string> googleNodeNames;
            ExtractGoogleLandingProxies(settings, relayTarget, existingProxyNames, out googleProxyBlocks, out googleNodeNames);
            bool emitCareyRelay = useHighAvailRelay && googleNodeNames.Count > 0;
            string aiGroupName = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;
            bool hasAiGroup = googleNodeNames.Count > 0 || mainNodeNames.Count > 0;
            string aiGroup = hasAiGroup ? aiGroupName : primaryGroup;

            var keptBody = new StringBuilder();
            bool skippingSection = false;
            bool injectedGoogleProxies = false;
            bool injectedAiGroup = false;
            string activeListSection = "";
            int rawListDelta = 0;
            bool detectedSectionIndent = false;

            for (int i = 0; i < lines.Length; i++)
            {
                string trimEnd = lines[i].TrimEnd();
                if (trimEnd.Length > 0 && !char.IsWhiteSpace(trimEnd[0]) && !trimEnd.StartsWith("#"))
                {
                    int colonIdx = trimEnd.IndexOf(':');
                    if (colonIdx > 0)
                    {
                        string topKey = trimEnd.Substring(0, colonIdx).Trim();
                        skippingSection = managedTopKeys.Contains(topKey);
                        if (topKey.Equals("proxies", StringComparison.OrdinalIgnoreCase) ||
                            topKey.Equals("proxy-groups", StringComparison.OrdinalIgnoreCase) ||
                            topKey.Equals("rules", StringComparison.OrdinalIgnoreCase))
                        {
                            activeListSection = topKey.ToLowerInvariant();
                            detectedSectionIndent = false;
                            rawListDelta = 0;
                        }
                        else
                        {
                            activeListSection = "";
                        }
                    }
                }
                if (skippingSection) continue;

                string outLine = trimEnd;
                string t = trimEnd.Trim();

                if (!string.IsNullOrEmpty(activeListSection) &&
                    !t.Equals("proxies:", StringComparison.OrdinalIgnoreCase) &&
                    !t.Equals("proxy-groups:", StringComparison.OrdinalIgnoreCase) &&
                    !t.Equals("rules:", StringComparison.OrdinalIgnoreCase) &&
                    t.Length > 0 && !t.StartsWith("#"))
                {
                    int leadSpaces = 0;
                    while (leadSpaces < outLine.Length && outLine[leadSpaces] == ' ') leadSpaces++;
                    if (!detectedSectionIndent && t.StartsWith("-"))
                    {
                        rawListDelta = 2 - leadSpaces;
                        detectedSectionIndent = true;
                    }
                    if (detectedSectionIndent && rawListDelta != 0)
                    {
                        if (rawListDelta < 0)
                        {
                            int removeCount = Math.Min(-rawListDelta, leadSpaces);
                            outLine = outLine.Substring(removeCount);
                        }
                        else
                        {
                            outLine = new string(' ', rawListDelta) + outLine;
                        }
                    }
                }

                // Sanitize proxy-groups (both flow-style '- { ... proxies: [...] }' and block-style):
                // 1) Strip fake airport info entries (e.g. '剩余流量：946.6 GB', '套餐到期')
                // 2) Prefer an explicit download default regardless of region or legacy lock.
                if (activeListSection == "proxy-groups")
                {
                    if (t.StartsWith("- {"))
                    {
                        outLine = SanitizeFlowProxyGroupLine(outLine, primaryGroup, settings);
                    }
                    else if (t.StartsWith("- name:") && UnquoteYaml(t.Substring(7).Trim()) == primaryGroup &&
                             mainNodeNames.Contains(settings.DefaultDownloadNode))
                    {
                        PromoteBlockNode(lines, i, settings.DefaultDownloadNode);
                    }
                    else if (t.StartsWith("- ") && !t.StartsWith("- name:", StringComparison.OrdinalIgnoreCase))
                    {
                        string itemName = UnquoteYaml(t.Substring(2).Trim());
                        if (NodeScorer.IsInfoNode(itemName)) continue;
                    }
                }

                keptBody.AppendLine(outLine);

                if (!injectedGoogleProxies && t.Equals("proxies:", StringComparison.OrdinalIgnoreCase) && googleProxyBlocks.Count > 0)
                {
                    foreach (string gp in googleProxyBlocks) keptBody.AppendLine(gp);
                    injectedGoogleProxies = true;
                }
                else if (!injectedAiGroup && t.Equals("proxy-groups:", StringComparison.OrdinalIgnoreCase) && hasAiGroup)
                {
                    if (emitCareyRelay) AppendCareyRelayGroup(keptBody, relayCandidates);
                    AppendAiProxyGroup(keptBody, settings, primaryGroup, googleNodeNames, mainNodeNames);
                    injectedAiGroup = true;
                }
                else if (t.Equals("rules:", StringComparison.OrdinalIgnoreCase))
                {
                    AppendInjectedRules(keptBody, settings, primaryGroup, aiGroup);
                }
            }

            string finalYaml = BuildHeaderYaml(settings) + keptBody.ToString();
            WriteAndValidateRuntimeConfig(finalYaml);
            settings.RuntimeConfigPath = AppPaths.RuntimeConfigPath;
            settings.PrimaryGroupName = primaryGroup;
            return proxyCount;
        }

        private static string SanitizeFlowProxyGroupLine(string line, string primaryGroup, AppSettings settings)
        {
            try
            {
                var pm = Regex.Match(line, @"(proxies\s*:\s*\[)(.*)(\])");
                if (!pm.Success) return line;

                string rawList = pm.Groups[2].Value;
                var items = SplitFlowYamlItems(rawList);
                if (items.Count == 0) return line;

                var cleaned = new List<string>();
                foreach (string rawItem in items)
                {
                    string unq = UnquoteYaml(rawItem.Trim());
                    if (string.IsNullOrEmpty(unq) || NodeScorer.IsInfoNode(unq)) continue;
                    cleaned.Add(rawItem.Trim());
                }
                if (cleaned.Count == 0) return line;

                // Check if this group is the primary select group
                var nm = Regex.Match(line, @"name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                string gname = nm.Success
                    ? (!string.IsNullOrEmpty(nm.Groups[1].Value) ? nm.Groups[1].Value : (!string.IsNullOrEmpty(nm.Groups[2].Value) ? nm.Groups[2].Value : nm.Groups[3].Value.Trim()))
                    : "";
                bool isPrimary = !string.IsNullOrEmpty(primaryGroup) && string.Equals(gname, primaryGroup, StringComparison.Ordinal);

                if (isPrimary && NodeScorer.IsRealNode(settings.DefaultDownloadNode, null))
                {
                    string list = PromoteInlineNode("[" + string.Join(", ", cleaned.ToArray()) + "]", settings.DefaultDownloadNode);
                    return line.Substring(0, pm.Groups[2].Index - 1) + list + line.Substring(pm.Index + pm.Length);
                }
                if (isPrimary && settings.LockTaiwanDefault)
                {
                    var twPreferred = new List<string>();
                    var others = new List<string>();
                    foreach (string it in cleaned)
                    {
                        string unq = UnquoteYaml(it);
                        if (NodeScorer.IsTaiwanNode(unq))
                        {
                            twPreferred.Add(it);
                        }
                        else
                        {
                            others.Add(it);
                        }
                    }
                    if (twPreferred.Count > 0)
                    {
                        cleaned = new List<string>();
                        cleaned.AddRange(twPreferred);
                        cleaned.AddRange(others);
                    }
                }

                string rebuilt = pm.Groups[1].Value + string.Join(", ", cleaned.ToArray()) + pm.Groups[3].Value;
                return line.Substring(0, pm.Index) + rebuilt + line.Substring(pm.Index + pm.Length);
            }
            catch { return line; }
        }

        internal static List<string> SplitFlowYamlItems(string raw)
        {
            var list = new List<string>();
            if (string.IsNullOrEmpty(raw)) return list;
            var cur = new StringBuilder();
            bool inSingle = false, inDouble = false;
            for (int i = 0; i < raw.Length; i++)
            {
                char c = raw[i];
                if (c == '\'' && !inDouble) { inSingle = !inSingle; cur.Append(c); }
                else if (c == '"' && !inSingle) { inDouble = !inDouble; cur.Append(c); }
                else if (c == ',' && !inSingle && !inDouble)
                {
                    string s = cur.ToString().Trim();
                    if (s.Length > 0) list.Add(s);
                    cur.Length = 0;
                }
                else cur.Append(c);
            }
            string last = cur.ToString().Trim();
            if (last.Length > 0) list.Add(last);
            return list;
        }

        private static string BuildHeaderYaml(AppSettings settings)
        {
            var sb = new StringBuilder();
            sb.AppendLine("# Generated by CareyClash v1.02 - Zero-Leak Dual-Channel (Airport + CareyRelay + Google AI Landing)");
            sb.AppendLine("mixed-port: " + settings.MixedPort);
            sb.AppendLine("allow-lan: " + (settings.AllowLan ? "true" : "false"));
            sb.AppendLine("bind-address: " + (settings.AllowLan ? "\"*\"" : "127.0.0.1"));
            sb.AppendLine("mode: " + (string.IsNullOrEmpty(settings.Mode) ? "rule" : settings.Mode));
            sb.AppendLine("log-level: info");
            sb.AppendLine("ipv6: false");
            sb.AppendLine("unified-delay: true");
            sb.AppendLine("tcp-concurrent: true");
            sb.AppendLine("keep-alive-interval: 20");
            sb.AppendLine("find-process-mode: strict");
            sb.AppendLine("external-controller: 127.0.0.1:" + settings.ControllerPort);
            sb.AppendLine("secret: " + YamlQuote(settings.ControllerSecret));
            sb.AppendLine("profile:");
            sb.AppendLine("  store-selected: " + (string.IsNullOrEmpty(settings.DefaultAiNode) &&
                string.IsNullOrEmpty(settings.DefaultDownloadNode) ? "true" : "false"));
            sb.AppendLine("  store-fake-ip: true");
            sb.AppendLine("dns:");
            sb.AppendLine("  enable: true");
            sb.AppendLine("  ipv6: false");
            sb.AppendLine("  listen: 127.0.0.1:1053");
            sb.AppendLine("  respect-rules: true");
            sb.AppendLine("  enhanced-mode: fake-ip");
            sb.AppendLine("  fake-ip-range: 198.18.0.1/16");
            sb.AppendLine("  fake-ip-filter:");
            sb.AppendLine("    - \"*.lan\"");
            sb.AppendLine("    - \"*.local\"");
            sb.AppendLine("    - \"localhost.ptlogin2.qq.com\"");
            sb.AppendLine("    - \"+.msftconnecttest.com\"");
            sb.AppendLine("    - \"+.msftncsi.com\"");
            sb.AppendLine("  default-nameserver:");
            sb.AppendLine("    - 223.5.5.5");
            sb.AppendLine("    - 119.29.29.29");
            sb.AppendLine("  proxy-server-nameserver:");
            sb.AppendLine("    - https://doh.pub/dns-query");
            sb.AppendLine("    - https://dns.alidns.com/dns-query");
            sb.AppendLine("  direct-nameserver:");
            sb.AppendLine("    - https://doh.pub/dns-query");
            sb.AppendLine("    - https://dns.alidns.com/dns-query");
            sb.AppendLine("  nameserver:");
            sb.AppendLine("    - https://1.1.1.1/dns-query");
            sb.AppendLine("    - https://dns.google/dns-query");
            sb.AppendLine("  nameserver-policy:");
            string[] cnDnsPolicyDomains = new[]
            {
                "+.cn", "+.baidu.com", "+.qq.com", "+.weixin.qq.com", "+.wechat.com",
                "+.taobao.com", "+.tmall.com", "+.aliyun.com", "+.aliyuncs.com",
                "+.jd.com", "+.bilibili.com", "+.zhihu.com", "+.douyin.com",
                "+.bytedance.com", "+.feishu.cn", "+.dingtalk.com", "+.163.com",
                "+.xiaomi.com", "+.mi.com", "+.huawei.com", "+.meituan.com"
            };
            foreach (string dom in cnDnsPolicyDomains)
            {
                sb.AppendLine("    \"" + dom + "\": [\"https://doh.pub/dns-query\", \"https://dns.alidns.com/dns-query\"]");
            }
            sb.AppendLine("tun:");
            sb.AppendLine("  enable: " + (settings.TunEnabled ? "true" : "false"));
            sb.AppendLine("  device: CareyClashTUN");
            sb.AppendLine("  stack: mixed");
            sb.AppendLine("  auto-route: true");
            sb.AppendLine("  auto-detect-interface: true");
            sb.AppendLine("  strict-route: " + (settings.StrictRoute ? "true" : "false"));
            sb.AppendLine("  dns-hijack:");
            sb.AppendLine("    - any:53");
            sb.AppendLine();
            return sb.ToString();
        }

        private static bool LooksLikeClashYaml(string text)
        {
            if (string.IsNullOrEmpty(text)) return false;
            return Regex.IsMatch(text, @"(?m)^proxies\s*:") ||
                   Regex.IsMatch(text, @"(?m)^proxy-providers\s*:") ||
                   Regex.IsMatch(text, @"(?m)^proxy-groups\s*:");
        }

        private static bool IsSingleNodeUri(string text)
        {
            return text.StartsWith("vless://", StringComparison.OrdinalIgnoreCase) ||
                   text.StartsWith("vmess://", StringComparison.OrdinalIgnoreCase) ||
                   text.StartsWith("ss://", StringComparison.OrdinalIgnoreCase) ||
                   text.StartsWith("trojan://", StringComparison.OrdinalIgnoreCase) ||
                   text.StartsWith("hysteria2://", StringComparison.OrdinalIgnoreCase) ||
                   text.StartsWith("hy2://", StringComparison.OrdinalIgnoreCase);
        }

        private static string TryDecodeBase64(string text)
        {
            try
            {
                string clean = Regex.Replace(text, @"\s+", "").Replace('-', '+').Replace('_', '/');
                int mod = clean.Length % 4;
                if (mod > 0) clean += new string('=', 4 - mod);
                string decoded = Encoding.UTF8.GetString(Convert.FromBase64String(clean));
                if (decoded.Contains("://") || LooksLikeClashYaml(decoded)) return decoded;
            }
            catch { }
            return null;
        }

        private static string ConvertUriToClashProxyYaml(string uri, int index, out string nodeName)
        {
            nodeName = "节点 " + index;
            try
            {
                if (uri.StartsWith("vless://", StringComparison.OrdinalIgnoreCase)) return ParseVless(uri, index, out nodeName);
                if (uri.StartsWith("trojan://", StringComparison.OrdinalIgnoreCase)) return ParseTrojan(uri, index, out nodeName);
                if (uri.StartsWith("ss://", StringComparison.OrdinalIgnoreCase)) return ParseShadowsocks(uri, index, out nodeName);
                if (uri.StartsWith("vmess://", StringComparison.OrdinalIgnoreCase)) return ParseVmess(uri, index, out nodeName);
                if (uri.StartsWith("hysteria2://", StringComparison.OrdinalIgnoreCase) || uri.StartsWith("hy2://", StringComparison.OrdinalIgnoreCase)) return ParseHysteria2(uri, index, out nodeName);
            }
            catch { }
            return null;
        }

        private static string ParseVless(string raw, int index, out string nodeName)
        {
            var u = new Uri(raw);
            var q = ParseQuery(u.Query);
            nodeName = DecodeFragment(u.Fragment, "VLESS-" + index);
            string uuid = Uri.UnescapeDataString(u.UserInfo);
            string security = GetDict(q, "security", "");
            string net = GetDict(q, "type", "tcp");
            string sni = GetDict(q, "sni", u.Host);
            string fp = GetDict(q, "fp", "chrome");
            string flow = GetDict(q, "flow", "");
            string pbk = GetDict(q, "pbk", "");
            string sid = GetDict(q, "sid", "");
            string path = GetDict(q, "path", "/");
            string host = GetDict(q, "host", "");

            var sb = new StringBuilder();
            sb.AppendLine("  - name: " + YamlQuote(nodeName));
            sb.AppendLine("    type: vless");
            sb.AppendLine("    server: " + YamlQuote(u.Host));
            sb.AppendLine("    port: " + u.Port);
            sb.AppendLine("    uuid: " + YamlQuote(uuid));
            sb.AppendLine("    udp: true");
            sb.AppendLine("    network: " + YamlQuote(net));
            if (!string.IsNullOrEmpty(flow)) sb.AppendLine("    flow: " + YamlQuote(flow));
            if (security == "tls" || security == "reality")
            {
                sb.AppendLine("    tls: true");
                sb.AppendLine("    servername: " + YamlQuote(sni));
                sb.AppendLine("    client-fingerprint: " + YamlQuote(fp));
            }
            if (security == "reality" && !string.IsNullOrEmpty(pbk))
            {
                sb.AppendLine("    reality-opts:");
                sb.AppendLine("      public-key: " + YamlQuote(pbk));
                if (!string.IsNullOrEmpty(sid)) sb.AppendLine("      short-id: " + YamlQuote(sid));
            }
            if (net == "ws")
            {
                sb.AppendLine("    ws-opts:");
                sb.AppendLine("      path: " + YamlQuote(path));
                if (!string.IsNullOrEmpty(host)) { sb.AppendLine("      headers:"); sb.AppendLine("        Host: " + YamlQuote(host)); }
            }
            return sb.ToString().TrimEnd();
        }

        private static string ParseTrojan(string raw, int index, out string nodeName)
        {
            var u = new Uri(raw);
            var q = ParseQuery(u.Query);
            nodeName = DecodeFragment(u.Fragment, "Trojan-" + index);
            string pwd = Uri.UnescapeDataString(u.UserInfo);
            string sni = GetDict(q, "sni", u.Host);
            string skipCert = GetDict(q, "allowInsecure", "0");

            var sb = new StringBuilder();
            sb.AppendLine("  - name: " + YamlQuote(nodeName));
            sb.AppendLine("    type: trojan");
            sb.AppendLine("    server: " + YamlQuote(u.Host));
            sb.AppendLine("    port: " + u.Port);
            sb.AppendLine("    password: " + YamlQuote(pwd));
            sb.AppendLine("    sni: " + YamlQuote(sni));
            sb.AppendLine("    udp: true");
            if (skipCert == "1" || skipCert.Equals("true", StringComparison.OrdinalIgnoreCase)) sb.AppendLine("    skip-cert-verify: true");
            return sb.ToString().TrimEnd();
        }

        private static string ParseShadowsocks(string raw, int index, out string nodeName)
        {
            string body = raw.Substring(5);
            string frag = "";
            int hashIdx = body.IndexOf('#');
            if (hashIdx >= 0) { frag = body.Substring(hashIdx); body = body.Substring(0, hashIdx); }
            nodeName = DecodeFragment(frag, "SS-" + index);

            string method = "", password = "", server = "";
            int port = 443;
            if (!body.Contains("@")) { string dec = TryDecodeBase64Raw(body); if (!string.IsNullOrEmpty(dec)) body = dec; }
            int atIdx = body.LastIndexOf('@');
            if (atIdx > 0)
            {
                string userPart = body.Substring(0, atIdx);
                string hostPart = body.Substring(atIdx + 1);
                int qIdx = hostPart.IndexOf('?');
                if (qIdx >= 0) hostPart = hostPart.Substring(0, qIdx);
                if (!userPart.Contains(":")) { string decUser = TryDecodeBase64Raw(userPart); if (!string.IsNullOrEmpty(decUser)) userPart = decUser; }
                int cIdx = userPart.IndexOf(':');
                if (cIdx > 0) { method = Uri.UnescapeDataString(userPart.Substring(0, cIdx)); password = Uri.UnescapeDataString(userPart.Substring(cIdx + 1)); }
                int pIdx = hostPart.LastIndexOf(':');
                if (pIdx > 0) { server = hostPart.Substring(0, pIdx).Trim('[', ']'); int.TryParse(hostPart.Substring(pIdx + 1), out port); }
            }
            if (string.IsNullOrEmpty(server) || string.IsNullOrEmpty(method)) return null;

            var sb = new StringBuilder();
            sb.AppendLine("  - name: " + YamlQuote(nodeName));
            sb.AppendLine("    type: ss");
            sb.AppendLine("    server: " + YamlQuote(server));
            sb.AppendLine("    port: " + port);
            sb.AppendLine("    cipher: " + YamlQuote(method));
            sb.AppendLine("    password: " + YamlQuote(password));
            sb.AppendLine("    udp: true");
            return sb.ToString().TrimEnd();
        }

        private static string ParseVmess(string raw, int index, out string nodeName)
        {
            string json = TryDecodeBase64Raw(raw.Substring(8).Trim());
            var d = new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(json);
            nodeName = GetObjStr(d, "ps", "VMess-" + index);
            string server = GetObjStr(d, "add", "");
            int port = 443; int.TryParse(GetObjStr(d, "port", "443"), out port);
            string uuid = GetObjStr(d, "id", "");
            int aid = 0; int.TryParse(GetObjStr(d, "aid", "0"), out aid);
            string net = GetObjStr(d, "net", "tcp");
            string tls = GetObjStr(d, "tls", "");
            string sni = GetObjStr(d, "sni", GetObjStr(d, "host", server));
            string path = GetObjStr(d, "path", "/");
            string host = GetObjStr(d, "host", "");

            var sb = new StringBuilder();
            sb.AppendLine("  - name: " + YamlQuote(nodeName));
            sb.AppendLine("    type: vmess");
            sb.AppendLine("    server: " + YamlQuote(server));
            sb.AppendLine("    port: " + port);
            sb.AppendLine("    uuid: " + YamlQuote(uuid));
            sb.AppendLine("    alterId: " + aid);
            sb.AppendLine("    cipher: auto");
            sb.AppendLine("    udp: true");
            sb.AppendLine("    network: " + YamlQuote(net));
            if (tls.Equals("tls", StringComparison.OrdinalIgnoreCase)) { sb.AppendLine("    tls: true"); sb.AppendLine("    servername: " + YamlQuote(sni)); }
            if (net == "ws")
            {
                sb.AppendLine("    ws-opts:");
                sb.AppendLine("      path: " + YamlQuote(path));
                if (!string.IsNullOrEmpty(host)) { sb.AppendLine("      headers:"); sb.AppendLine("        Host: " + YamlQuote(host)); }
            }
            return sb.ToString().TrimEnd();
        }

        private static string ParseHysteria2(string raw, int index, out string nodeName)
        {
            string normalized = raw.StartsWith("hy2://", StringComparison.OrdinalIgnoreCase) ? "hysteria2://" + raw.Substring(6) : raw;
            var u = new Uri(normalized);
            var q = ParseQuery(u.Query);
            nodeName = DecodeFragment(u.Fragment, "Hy2-" + index);
            string pwd = Uri.UnescapeDataString(u.UserInfo);
            string sni = GetDict(q, "sni", u.Host);
            string insecure = GetDict(q, "insecure", "0");

            var sb = new StringBuilder();
            sb.AppendLine("  - name: " + YamlQuote(nodeName));
            sb.AppendLine("    type: hysteria2");
            sb.AppendLine("    server: " + YamlQuote(u.Host));
            sb.AppendLine("    port: " + u.Port);
            sb.AppendLine("    password: " + YamlQuote(pwd));
            sb.AppendLine("    sni: " + YamlQuote(sni));
            if (insecure == "1" || insecure.Equals("true", StringComparison.OrdinalIgnoreCase)) sb.AppendLine("    skip-cert-verify: true");
            return sb.ToString().TrimEnd();
        }

        private static string TryDecodeBase64Raw(string text)
        {
            try
            {
                string clean = Regex.Replace(text, @"\s+", "").Replace('-', '+').Replace('_', '/');
                int mod = clean.Length % 4;
                if (mod > 0) clean += new string('=', 4 - mod);
                return Encoding.UTF8.GetString(Convert.FromBase64String(clean));
            }
            catch { return ""; }
        }

        private static Dictionary<string, string> ParseQuery(string query)
        {
            var dict = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            if (string.IsNullOrEmpty(query)) return dict;
            string q = query.StartsWith("?") ? query.Substring(1) : query;
            foreach (string pair in q.Split('&'))
            {
                int eq = pair.IndexOf('=');
                if (eq > 0) dict[Uri.UnescapeDataString(pair.Substring(0, eq))] = Uri.UnescapeDataString(pair.Substring(eq + 1));
            }
            return dict;
        }

        private static string GetDict(Dictionary<string, string> d, string key, string def)
        {
            string val;
            if (d.TryGetValue(key, out val) && !string.IsNullOrEmpty(val)) return val;
            return def;
        }

        private static string GetObjStr(Dictionary<string, object> d, string key, string def)
        {
            object val;
            if (d != null && d.TryGetValue(key, out val) && val != null)
            {
                string s = val.ToString();
                if (!string.IsNullOrEmpty(s)) return s;
            }
            return def;
        }

        private static string DecodeFragment(string frag, string fallback)
        {
            if (string.IsNullOrEmpty(frag)) return fallback;
            string s = frag.StartsWith("#") ? frag.Substring(1) : frag;
            s = Uri.UnescapeDataString(s).Trim();
            return string.IsNullOrEmpty(s) ? fallback : s;
        }

        internal static string UnquoteYaml(string s)
        {
            if (string.IsNullOrEmpty(s)) return "";
            if ((s.StartsWith("\"") && s.EndsWith("\"")) || (s.StartsWith("'") && s.EndsWith("'"))) return s.Substring(1, s.Length - 2);
            return s;
        }

        public static string YamlQuote(string s)
        {
            string safe = (s ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"");
            return "\"" + safe + "\"";
        }
    }
}
