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
        public static readonly string[] DownloadHosts =
        {
            "dl.google.com", "dl-ssl.google.com", "gvt1.com", "gvt2.com", "redirector.gvt1.com",
            "release-assets.githubusercontent.com", "objects.githubusercontent.com", "codeload.github.com", "raw.githubusercontent.com",
            "github-releases.githubusercontent.com", "pkg-containers.githubusercontent.com",
            "registry.npmjs.org", "files.pythonhosted.org", "ghcr.io",
            "registry-1.docker.io", "production.cloudflare.docker.com",
            "static.crates.io", "api.nuget.org", "globalcdn.nuget.org",
            "download.visualstudio.microsoft.com", "download.microsoft.com", "packages.microsoft.com",
            "cdn-lfs.huggingface.co", "cdn-lfs.hf.co", "cdn-lfs-eu-1.hf.co", "cdn-lfs-us-1.hf.co", "cas-bridge.xethub.hf.co",
            "steamcontent.com", "steamstatic.com", "steamcdn-a.akamaihd.net", "steampipe.akamaized.net"
        };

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
                if (hasSecondSubUrl && !gOk && !hasGoogleFile)
                    throw new InvalidOperationException("固定出口订阅暂不可用，保留原配置。");
                string aiGroupName = "CareyAI";

                int nodeCount = BuildRuntimeConfig(rawContent, settings);
                SettingsStore.Save(settings);
                if (gOk)
                    summary = string.Format("双通道配置已更新：下载通道 {0} 节点 + AI 代理通道 ({1})。", nodeCount, aiGroupName);
                else if (!hasSecondSubUrl)
                    summary = string.Format("单订阅双通道已启用：共 {0} 个节点，AI 代理组 ({1}) 已自动复用全部节点并关闭链式代理防自环，可与下载通道分别锁定不同节点。", nodeCount, aiGroupName);
                else
                    summary = string.Format("下载通道已更新 ({0} 节点)，AI 通道订阅拉取失败（{1}），继续使用缓存的固定出口。", nodeCount, string.IsNullOrEmpty(gErr) ? "网络超时" : gErr);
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
                string corePath=candidatePath;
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
                    corePath=WarpConfig.ForCore(candidatePath);
                    var psi = new ProcessStartInfo
                    {
                        FileName = coreExe,
                        Arguments = string.Format("-t -d \"{0}\" -f \"{1}\"", dataDir, corePath),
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

                finally { WarpConfig.Release(corePath,candidatePath); }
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
                throw new Exception("新订阅/配置预检未通过（已自动保留上一份可用配置，未影响当前稳连）：" + AgentJson.Safe(concise));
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
            if(settings.WarpEmergencyEnabled)throw new InvalidOperationException("请先配置固定出口");
            var bootstrap = new StringBuilder(BuildHeaderYaml(settings));
            bootstrap.Append("proxies: []\nproxy-groups:\n  - name: CareyProxy\n    type: select\n    proxies:\n      - REJECT\n");
            bootstrap.Append("  - name: CareyAI\n    type: select\n    proxies:\n      - REJECT\nrules:\n");
            AppendDirectRules(bootstrap);
            AppendCustomRules(bootstrap,settings,"CareyProxy","CareyAI");
            AppendAgentRules(bootstrap,settings,"CareyProxy");
            string minimal = bootstrap.ToString() +
                "  - MATCH,REJECT\n";
            WriteAndValidateRuntimeConfig(minimal);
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

            return BuildChannels(settings, "CareyProxy", nodeNames, yamlProxies);
        }

        private static int BuildChannels(AppSettings settings, string primaryGroup, List<string> nodes, List<string> yamlProxies)
        {
            if (nodes.Count == 0) throw new InvalidOperationException("订阅中没有可用节点，已保留原配置。");
            settings.AiGroupName = "CareyAI";
            var relay = BuildRelayCandidates(nodes);
            bool chain = settings.EnableAiChainRelay && HasDedicatedGoogleLandingSubscription(settings);
            if (settings.EnableAiChainRelay && !string.IsNullOrWhiteSpace(settings.GoogleLandingSubUrl) && !chain)
                throw new InvalidOperationException("固定出口订阅不可用，已保留原配置。");
            if (chain && relay.Count == 0)
                throw new InvalidOperationException("没有可用的中转节点，已保留原配置。");
            bool automatic = chain && settings.EnableHighAvailRelay;
            string dialer = !chain ? "" : automatic ? "CareyRelay" : relay[0];
            List<string> landingBlocks, landingNames;
            ExtractGoogleLandingProxies(settings, dialer, new HashSet<string>(nodes, StringComparer.Ordinal), out landingBlocks, out landingNames);
            if (!string.IsNullOrWhiteSpace(settings.GoogleLandingSubUrl) && landingNames.Count == 0)
                throw new InvalidOperationException("固定出口订阅不可用，已停止更新，未切换至下载节点。");

            bool warp=settings.WarpEmergencyEnabled;
            if(warp){
                if(settings.Mode!="rule")throw new InvalidOperationException("WARP 仅支持规则模式");
                primaryGroup="CareyProxy";
            }
            foreach (string line in yamlProxies)
                if(line.Contains(WarpConfig.Name)||line.Contains(WarpConfig.Marker)||
                   (warp && Regex.IsMatch(line,@"(?i)dialer-proxy")))
                    throw new InvalidDataException("保留出站不能作为节点或中转");
            foreach (string line in landingBlocks)
                if(line.Contains(WarpConfig.Name)||line.Contains(WarpConfig.Marker)||
                    (warp&&Regex.IsMatch(line,@"(?i)dialer-proxy\s*:\s*['""]?(CareyProxy|CareyAutoFailover|GLOBAL)")))
                    throw new InvalidDataException("固定出口中转冲突");
            string dnsGroup = relay.Count == 0 ? "" : automatic ? "CareyRelay" : "CareyAutoFailover";
            var sb = new StringBuilder(BuildHeaderYaml(settings, dnsGroup));
            sb.AppendLine("proxies:");
            foreach (string p in yamlProxies) sb.AppendLine(p);
            foreach (string p in landingBlocks) sb.AppendLine(p);
            if(warp){
                if(!WarpConfig.ValidEndpoint(settings.WarpEndpoint))throw new InvalidDataException();
                sb.AppendLine(settings.WarpMode=="masque"?WarpConfig.Outbound(settings,null):WarpConfig.Marker+" "+settings.WarpEndpoint);
            }
            sb.AppendLine("proxy-groups:");
            if(automatic)AppendCareyRelayGroup(sb,relay,true);
            if(!automatic||warp){
                var failover=new List<string>(relay);
                if(warp)failover.Add(WarpConfig.Name);
                AppendCareyRelayGroup(sb,failover,false);
            }
            AppendAiProxyGroup(sb, settings, landingNames, nodes);

            // The provider's selector may contain DIRECT, nested auto groups or out-of-region nodes.
            // Only actual download endpoints can ever be selected or restored here.
            var downloads = relay.FindAll(NodeScorer.IsDownloadNode);
            PromoteNode(downloads, settings.DefaultDownloadNode);
            sb.AppendLine("  - name: " + YamlQuote(primaryGroup));
            sb.AppendLine("    type: select");
            sb.AppendLine("    proxies:");
            if(warp)sb.AppendLine("      - "+YamlQuote(WarpConfig.Name));
            foreach (string n in downloads) sb.AppendLine("      - " + YamlQuote(n));
            if (downloads.Count == 0) sb.AppendLine("      - REJECT");

            sb.AppendLine("rules:");
            AppendInjectedRules(sb, settings, primaryGroup, settings.AiGroupName);
            if (settings.ModuleCnDirect) sb.AppendLine("  - GEOIP,CN,DIRECT");
            sb.AppendLine("  - MATCH,CareyAI");
            WriteAndValidateRuntimeConfig(sb.ToString());
            settings.RuntimeConfigPath = AppPaths.RuntimeConfigPath;
            // Pin the first successful default. Changes to subscription ordering must not move the exit.
            if (string.IsNullOrEmpty(settings.DefaultAiNode) && string.IsNullOrEmpty(settings.AiSelectedNode))
            {
                string initial = NodeScorer.FixedAiNode(settings, landingNames.Count > 0 ? landingNames : nodes);
                if (initial != "REJECT") settings.AiSelectedNode = initial;
            }
            settings.PrimaryGroupName = primaryGroup;
            return nodes.Count;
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
            int itemIndent = -1;

            for (int i = 0; i < lines.Length; i++)
            {
                string line = lines[i].TrimEnd();
                if (line.Length > 0 && !char.IsWhiteSpace(line[0]) && !line.StartsWith("#") && !line.StartsWith("- "))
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

                int indent = line.Length - line.TrimStart().Length;
                if (itemIndent < 0 && trimmed.StartsWith("- ")) itemIndent = indent;
                if (itemIndent < 0) continue;
                line = "  " + line.Substring(Math.Min(line.Length, itemIndent));
                if (indent == itemIndent && trimmed.StartsWith("- "))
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
            if (settings.EnableAiChainRelay && blockLines.Exists(l => Regex.IsMatch(l, @"(?i)\bdialer-proxy\s*:")))
                throw new InvalidOperationException("落地节点已指定中转，无法保证固定链路，已保留原配置。");

            // Flow style: - {name: ..., server: ...}
            if (firstTrim.StartsWith("- {") && firstTrim.EndsWith("}"))
            {
                var m = Regex.Match(firstTrim, @"(?<![\w-])name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                if (!m.Success) return;
                string origName = !string.IsNullOrEmpty(m.Groups[1].Value) ? m.Groups[1].Value
                    : (!string.IsNullOrEmpty(m.Groups[2].Value) ? m.Groups[2].Value : m.Groups[3].Value.Trim());
                if (!NodeScorer.IsRealNode(origName, null)) return;
                string finalName = EnsureUniqueGoogleName(origName, existingNames);

                string line = "  " + firstTrim;
                if (finalName != origName)
                {
                    line = Regex.Replace(line, @"(?<![\w-])name\s*:\s*(?:""[^""]+""|'[^']+'|[^,}]+)", "name: " + YamlQuote(finalName), RegexOptions.None);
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
            if (!NodeScorer.IsRealNode(extractedName, null)) return;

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

        private static List<string> BuildRelayCandidates(List<string> nodes)
        {
            var candidates = nodes.FindAll(n => NodeScorer.IsRealNode(n, null) && NodeScorer.RegionRank(n) < 4);
            candidates.Sort(delegate(string a, string b)
            {
                int order = NodeScorer.RegionRank(a).CompareTo(NodeScorer.RegionRank(b));
                return order == 0 ? string.CompareOrdinal(a, b) : order;
            });
            return candidates;
        }

        private static void AppendCareyRelayGroup(StringBuilder sb, List<string> relayCandidates, bool relay)
        {
            if (relayCandidates == null || relayCandidates.Count == 0) return;
            sb.AppendLine("  - name: " + YamlQuote(relay ? "CareyRelay" : "CareyAutoFailover"));
            sb.AppendLine("    type: fallback");
            sb.AppendLine("    url: \"http://cp.cloudflare.com/generate_204\"");
            sb.AppendLine("    interval: 20");
            sb.AppendLine("    timeout: 3000");
            sb.AppendLine("    lazy: false");
            sb.AppendLine("    proxies:");
            foreach (string n in relayCandidates) sb.AppendLine("      - " + YamlQuote(n));
        }

        private static void AppendAiProxyGroup(StringBuilder sb, AppSettings settings, List<string> googleNodeNames, List<string> fallbackMainNodes)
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
                    if (NodeScorer.IsRealNode(n, null) && !sourceNodes.Contains(n))
                        sourceNodes.Add(n);
                }
            }
            if (sourceNodes.Count == 0) throw new InvalidOperationException("没有可用的固定出口。");

            string aiGroup = string.IsNullOrEmpty(settings.AiGroupName) ? "CareyAI" : settings.AiGroupName;

            var ordered = new List<string>(sourceNodes);
            string pin = NodeScorer.FixedAiNode(settings, ordered);
            PromoteNode(ordered, pin);
            bool blocked = !string.IsNullOrEmpty(pin) && !ordered.Contains(pin);

            sb.AppendLine("  - name: " + YamlQuote(aiGroup));
            sb.AppendLine("    type: select");
            sb.AppendLine("    proxies:");
            if (blocked) sb.AppendLine("      - REJECT");
            foreach (string gn in ordered) sb.AppendLine("      - " + YamlQuote(gn));
            if (!blocked) sb.AppendLine("      - REJECT");
        }

        private static void PromoteNode(List<string> nodes, string preferred)
        {
            if (!NodeScorer.IsRealNode(preferred, null)) return;
            int index = nodes.IndexOf(preferred);
            if (index <= 0) return;
            nodes.RemoveAt(index);
            nodes.Insert(0, preferred);
        }

        private static void AppendInjectedRules(StringBuilder sb, AppSettings settings, string primaryGroup, string aiGroup)
        {
            AppendDirectRules(sb);
            if(settings.WarpEmergencyEnabled)
                foreach(string host in new[]{"claude.ai","anthropic.com","openai.com","chatgpt.com","gemini.google.com","aistudio.google.com"})
                    sb.AppendLine("  - DOMAIN-SUFFIX,"+host+",CareyAI");
            // 0. Block QUIC UDP 443 to prevent airport UDP blackhole
            if (settings.BlockQuic) sb.AppendLine("  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT");

            AppendCustomRules(sb,settings,primaryGroup,aiGroup);
            AppendAgentRules(sb, settings, primaryGroup);
            sb.AppendLine("  - DOMAIN,speed.cloudflare.com," + primaryGroup); // Download IP diagnostic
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

            // 3. Module: route dedicated downloads through the download group.
            // Only dedicated file hosts may follow automatic download failover.
            if (settings.ModuleVideoAirport)
            {
                foreach (string d in DownloadHosts) sb.AppendLine("  - DOMAIN-SUFFIX," + d + "," + primaryGroup);
            }

            // Keep the page, login and media streams together, even before GEOIP rules.
            foreach (string host in new[] { "youtube.com", "youtu.be", "googlevideo.com", "ytimg.com",
                "ggpht.com", "youtubei.googleapis.com", "youtube-nocookie.com", "github.com", "docker.io",
                "pypi.org", "huggingface.co", "netflix.com", "tiktok.com" })
                sb.AppendLine("  - DOMAIN-SUFFIX," + host + "," + aiGroup);

            // 4. Module: All AI Platforms -> Google Pure Landing (CareyAI)
            if (settings.ModuleAiGoogle)
            {
                string[] aiDomains = new[]
                {
                    // Claude / Anthropic & Risk-Control / Turnstile / Billing / Telemetry Domains
                    "claude.ai", "clau.de", "anthropic.com", "anthropic.zendesk.com", "claude.com", "claudeusercontent.com",
                    "challenges.cloudflare.com", "turnstile.cloudflare.com",
                    "statsig.anthropic.com", "statsigapi.net", "featuregates.org",
                    "a-cdn.anthropic.com", "servd-anthropic-website.b-cdn.net",
                    "stripe.com", "stripe.network", "js.stripe.com",
                    "intercom.io", "intercomcdn.com", "sentry.io",
                    "segment.io", "segment.com", "auth0.com", "gravatar.com",
                    // Google / Gemini / Antigravity / AI Studio / Cloud Code / Colab
                    "gemini.google.com", "aistudio.google.com", "generativelanguage.googleapis.com",
                    "colab.google", "colab.research.google.com",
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

        public static string Policy(AppSettings settings)
        {
            var rules = new StringBuilder();
            AppendInjectedRules(rules, settings, settings.PrimaryGroupName, settings.AiGroupName);
            if (settings.ModuleCnDirect) rules.AppendLine("  - GEOIP,CN,DIRECT");
            return rules.AppendLine("  - MATCH,CareyAI").ToString();
        }

        private static void AppendCustomRules(StringBuilder sb,AppSettings settings,string primaryGroup,string aiGroup)
        {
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
        }

        private static void AppendAgentRules(StringBuilder sb, AppSettings settings, string group)
        {
            foreach (var r in settings.CustomAgentRules)
                if (r != null && r.enabled && r.Validate() == null)
                    sb.AppendLine("  - " + r.matchType + "," + r.value + "," + (r.target == "DOWNLOAD" ? group : r.target));
        }

        private static void AppendDirectRules(StringBuilder sb)
        {
            // -1. Tailscale CGNAT & LAN direct protection (MUST precede QUIC block & proxy rules)
            sb.AppendLine("  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve");
            sb.AppendLine("  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve");
            sb.AppendLine("  - DOMAIN-SUFFIX,local,DIRECT");
            sb.AppendLine("  - DOMAIN-SUFFIX,ts.net,DIRECT");
            sb.AppendLine("  - DOMAIN-SUFFIX,tailscale.com,DIRECT");
            sb.AppendLine("  - DOMAIN-SUFFIX,tailscale.io,DIRECT");
            sb.AppendLine("  - DOMAIN-SUFFIX,t3coderelay.com,DIRECT");

            sb.AppendLine("  - IP-CIDR6,fd7a:115c:a1e0::/48,DIRECT,no-resolve");
            foreach (string process in new[] { "tailscaled.exe", "tailscale.exe", "tailscale-ipn.exe" })
                sb.AppendLine("  - PROCESS-NAME," + process + ",DIRECT");

        }

        private static int BuildFromClashYaml(string yaml, AppSettings settings)
        {
            string[] lines = yaml.Replace("\r\n", "\n").Split('\n');
            string detectedSelectGroup = "";
            bool inProxies = false;
            bool inProxyGroups = false;
            string currentGroupName = "";
            var mainNodeNames = new List<string>();

            for (int i = 0; i < lines.Length; i++)
            {
                string trimEnd = lines[i].TrimEnd();
                if (trimEnd.Length > 0 && !char.IsWhiteSpace(trimEnd[0]) && !trimEnd.StartsWith("#") && !trimEnd.StartsWith("- "))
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
                        var m = Regex.Match(t, @"(?<![\w-])name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
                        if (m.Success)
                        {
                            string nm = !string.IsNullOrEmpty(m.Groups[1].Value) ? m.Groups[1].Value
                                : (!string.IsNullOrEmpty(m.Groups[2].Value) ? m.Groups[2].Value : m.Groups[3].Value.Trim());
                            if (!string.IsNullOrEmpty(nm))
                            {
                                if (NodeScorer.IsRealNode(nm, null) && !mainNodeNames.Contains(nm)) mainNodeNames.Add(nm);
                            }
                        }
                    }
                    else if (t.StartsWith("- name:"))
                    {
                        string nm = UnquoteYaml(t.Substring(7).Trim());
                        if (!string.IsNullOrEmpty(nm))
                        {
                            if (NodeScorer.IsRealNode(nm, null) && !mainNodeNames.Contains(nm)) mainNodeNames.Add(nm);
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
                            var nm = Regex.Match(t, @"(?<![\w-])name\s*:\s*(?:""([^""]+)""|'([^']+)'|([^,}]+))");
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

            // Keep the provider's original selector name for saved choices, never its rules or fallback groups.
            string primaryGroup = detectedSelectGroup;
            if (string.IsNullOrWhiteSpace(primaryGroup) || primaryGroup == "GLOBAL" || primaryGroup == "CareyAI" ||
                primaryGroup == "CareyRelay" || primaryGroup == "CareyAutoFailover" || primaryGroup.Contains(","))
                primaryGroup = "CareyProxy";
            var proxyLines = new List<string>();
            int margin = -1;
            inProxies = false;
            foreach (string raw in lines)
            {
                string line = raw.TrimEnd();
                if (line.Length == 0 || line.TrimStart().StartsWith("#")) continue;
                if (!char.IsWhiteSpace(line[0]) && !line.StartsWith("- "))
                {
                    inProxies = line.Equals("proxies:", StringComparison.OrdinalIgnoreCase);
                    continue;
                }
                if (!inProxies) continue;
                int indent = line.Length - line.TrimStart().Length;
                if (margin < 0) margin = indent;
                if (indent < margin) throw new InvalidOperationException("节点列表缩进不一致。");
                proxyLines.Add("  " + line.Substring(margin));
            }
            return BuildChannels(settings, primaryGroup, mainNodeNames, proxyLines);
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

        private static string BuildHeaderYaml(AppSettings settings, string dnsGroup = "")
        {
            var sb = new StringBuilder();
            sb.AppendLine("# Generated by CareyClash v" + AppSettings.AppVersion + " - Zero-Leak Dual-Channel (Airport + CareyRelay + Google AI Landing)");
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
            sb.AppendLine("  store-selected: false"); // Never persist a temporary selector.
            sb.AppendLine("  store-fake-ip: true");
            sb.AppendLine("dns:");
            sb.AppendLine("  enable: true");
            sb.AppendLine("  ipv6: false");
            sb.AppendLine("  listen: 127.0.0.1:" + (settings.DnsPort>0 ? settings.DnsPort : 1053));
            sb.AppendLine("  respect-rules: true");
            sb.AppendLine("  enhanced-mode: fake-ip");
            sb.AppendLine("  fake-ip-range: 198.18.0.1/16");
            sb.AppendLine("  fake-ip-filter:");
            sb.AppendLine("    - \"100.64.0.0/10\"");
            sb.AppendLine("    - \"fd7a:115c:a1e0::/48\"");
            sb.AppendLine("    - \"*.lan\"");
            sb.AppendLine("    - \"*.local\"");
            sb.AppendLine("    - \"*.ts.net\"");
            sb.AppendLine("    - \"+.ts.net\"");
            sb.AppendLine("    - \"+.tailscale.com\"");
            sb.AppendLine("    - \"+.tailscale.io\"");
            sb.AppendLine("    - \"*.t3coderelay.com\"");
            sb.AppendLine("    - \"+.t3coderelay.com\"");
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
            string dnsSuffix = dnsGroup.Length == 0 ? "" : "#" + dnsGroup;
            sb.AppendLine("  nameserver:");
            sb.AppendLine("    - https://1.1.1.1/dns-query" + dnsSuffix);
            sb.AppendLine("    - https://dns.google/dns-query" + dnsSuffix);
            sb.AppendLine("  nameserver-policy:");
            sb.AppendLine("    \"+.ts.net\": [\"100.100.100.100\"]");
            string[] cnDnsPolicyDomains = new[]
            {
                "+.tailscale.com", "+.tailscale.io", "+.t3coderelay.com", "+.cn", "+.baidu.com", "+.qq.com", "+.weixin.qq.com", "+.wechat.com",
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
            sb.AppendLine("  route-exclude-address:");
            sb.AppendLine("    - 100.64.0.0/10");
            sb.AppendLine("    - fd7a:115c:a1e0::/48");
            sb.AppendLine("    - 127.0.0.0/8");
            sb.AppendLine("    - 10.0.0.0/8");
            sb.AppendLine("    - 172.16.0.0/12");
            sb.AppendLine("    - 192.168.0.0/16");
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
