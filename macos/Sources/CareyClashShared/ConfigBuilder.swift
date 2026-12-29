import Foundation

public enum ConfigBuilderError: LocalizedError {
    case emptyInput
    case invalidResponse(String)
    case noValidNodes

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "输入内容不能为空。"
        case .invalidResponse(let msg):
            return msg
        case .noValidNodes:
            return "未能识别有效节点。请确认输入的是 Clash YAML 配置、通用订阅链接或节点链接。"
        }
    }
}

public enum ConfigBuilder {
    public static let downloadHosts = [
        "dl.google.com", "dl-ssl.google.com", "gvt1.com", "gvt2.com", "redirector.gvt1.com",
        "release-assets.githubusercontent.com", "objects.githubusercontent.com", "codeload.github.com", "raw.githubusercontent.com",
        "github-releases.githubusercontent.com", "pkg-containers.githubusercontent.com",
        "registry.npmjs.org", "files.pythonhosted.org", "pypi.org", "ghcr.io",
        "docker.io", "registry-1.docker.io", "production.cloudflare.docker.com",
        "static.crates.io", "api.nuget.org", "globalcdn.nuget.org",
        "download.visualstudio.microsoft.com", "download.microsoft.com", "packages.microsoft.com",
        "cdn-lfs.hf.co", "cdn-lfs-us-1.hf.co", "cas-bridge.xethub.hf.co",
        "steamcontent.com", "steamstatic.com", "akamaihd.net"
    ]

    public static let aiPlatformDomains = [
        // Claude / Anthropic + Anti-Fraud / Verification / Billing (prevent IP split!)
        "claude.ai", "anthropic.com", "claude.com", "claudeusercontent.com", "clau.de",
        "anthropic.zendesk.com",
        "statsig.anthropic.com", "statsigapi.net", "featuregates.org",
        "a-cdn.anthropic.com", "servd-anthropic-website.b-cdn.net",
        "challenges.cloudflare.com", "turnstile.cloudflare.com",
        "stripe.com", "stripe.network", "js.stripe.com",
        "intercom.io", "intercomcdn.com", "sentry.io", "segment.io", "segment.com",
        "auth0.com", "gravatar.com",
        // Google / Gemini / Antigravity / AI Studio / Cloud Code / Colab
        "gemini.google.com", "aistudio.google.com", "generativelanguage.googleapis.com",
        "alkalimakersuite-pa.clients6.google.com", "deepmind.com", "deepmind.google",
        "notebooklm.google.com", "labs.google", "colab.google", "colab.research.google.com",
        "antigravity.google", "antigravity.dev",
        "codeassist.google.com", "cloudcode-pa.googleapis.com", "googleapis.com",
        "google.com", "gstatic.com", "googleusercontent.com", "usercontent.google.com", "accounts.google.com", "g.co",
        // OpenAI / ChatGPT / Codex / Sora
        "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com", "sora.com",
        // Cursor / Copilot / Perplexity / xAI / Grok / HuggingFace
        "cursor.sh", "cursor.com", "api.githubcopilot.com", "copilot-proxy.githubusercontent.com",
        "perplexity.ai", "poe.com", "x.ai", "grok.com", "groq.com",
        "mistral.ai", "cohere.ai", "huggingface.co", "midjourney.com", "replicate.com"
    ]

    public static let chinaDirectDomains = [
        "cn", "baidu.com", "bdstatic.com", "qq.com", "weixin.qq.com", "wechat.com",
        "taobao.com", "tmall.com", "alicdn.com", "aliyun.com", "aliyuncs.com",
        "jd.com", "360buyimg.com", "bilibili.com", "hdslb.com", "zhihu.com",
        "douyin.com", "bytedance.com", "feishu.cn", "dingtalk.com",
        "163.com", "126.com", "mi.com", "xiaomi.com", "huawei.com", "wps.cn", "meituan.com"
    ]

    public static func downloadSubscription(_ urlStr: String) throws -> String {
        guard let url = URL(string: urlStr.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw ConfigBuilderError.invalidResponse("订阅链接格式无效：\(urlStr)")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 22)
        req.httpMethod = "GET"
        req.setValue("clash-verge/v1.7.7 mihomo/1.19.0", forHTTPHeaderField: "User-Agent")

        let sem = DispatchSemaphore(value: 0)
        var outData: Data?
        var outResp: HTTPURLResponse?
        var outErr: Error?

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 22
        cfg.timeoutIntervalForResource = 28
        let session = URLSession(configuration: cfg)
        let task = session.dataTask(with: req) { data, resp, err in
            outData = data
            outResp = resp as? HTTPURLResponse
            outErr = err
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + 25)
        session.invalidateAndCancel()

        if let err = outErr {
            throw ConfigBuilderError.invalidResponse("拉取订阅失败：\(err.localizedDescription)")
        }
        if let code = outResp?.statusCode, !(200...299).contains(code) {
            throw ConfigBuilderError.invalidResponse("订阅服务器返回 HTTP \(code)")
        }
        guard let data = outData, let text = String(data: data, encoding: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConfigBuilderError.invalidResponse("订阅返回内容为空")
        }
        return text
    }

    @discardableResult
    public static func syncGoogleLandingSubscription(_ settings: AppSettings) -> (ok: Bool, error: String) {
        let url = settings.googleLandingSubUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return (false, "") }
        do {
            let raw = try downloadSubscription(url)
            try raw.write(toFile: AppPaths.googleSubPath, atomically: true, encoding: .utf8)
            return (true, "")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    public static func hasDedicatedGoogleLandingSubscription(_ settings: AppSettings) -> Bool {
        guard !settings.googleLandingSubUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let path = AppPaths.googleSubPath
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let sz = attrs[.size] as? NSNumber else { return false }
        return sz.intValue > 20
    }

    public static func isSingleSubscriptionReuseMode(_ settings: AppSettings) -> Bool {
        !hasDedicatedGoogleLandingSubscription(settings)
    }

    public static func importFromTextOrUrl(_ input: String, settings: inout AppSettings) throws -> (nodeCount: Int, summary: String) {
        let beforeImport = SettingsStore.load()
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ConfigBuilderError.emptyInput }

        var rawContent = trimmed
        if trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://") {
            settings.subscriptionUrl = trimmed
            settings.subscriptionName = "下载代理通道 + AI双通道"
            rawContent = try downloadSubscription(trimmed)
        } else if FileManager.default.fileExists(atPath: trimmed) {
            settings.subscriptionName = URL(fileURLWithPath: trimmed).lastPathComponent
            rawContent = try String(contentsOfFile: trimmed, encoding: .utf8)
        } else if isSingleNodeUri(trimmed) {
            if !settings.customSingleNodes.contains(trimmed) {
                settings.customSingleNodes.append(trimmed)
            }
            settings.subscriptionName = "自定义节点 (\(settings.customSingleNodes.count))"
            rawContent = settings.customSingleNodes.joined(separator: "\n")
        }

        let oldRawSub = try? String(contentsOfFile: AppPaths.rawSubscriptionPath, encoding: .utf8)
        let oldGoogleSub = try? String(contentsOfFile: AppPaths.googleSubPath, encoding: .utf8)

        try rawContent.write(toFile: AppPaths.rawSubscriptionPath, atomically: true, encoding: .utf8)
        settings.rawConfigPath = AppPaths.rawSubscriptionPath
        settings.lastUpdatedUtc = DateFormatting.nowUtcString()

        let hasSecondSubUrl = !settings.googleLandingSubUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var gOk = false
        var gErr = ""
        if hasSecondSubUrl {
            let res = syncGoogleLandingSubscription(settings)
            gOk = res.ok
            gErr = res.error
        } else {
            try? FileManager.default.removeItem(atPath: AppPaths.googleSubPath)
        }

        let hasGoogleFile = hasSecondSubUrl && hasDedicatedGoogleLandingSubscription(settings)
        let aiGroupName = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName

        let nodeCount: Int
        do {
            nodeCount = try buildRuntimeConfig(rawContent, settings: &settings)
        } catch {
            // Roll back raw subscription files so a malformed subscription never breaks future restarts
            if let oldRaw = oldRawSub {
                try? oldRaw.write(toFile: AppPaths.rawSubscriptionPath, atomically: true, encoding: .utf8)
            } else {
                try? FileManager.default.removeItem(atPath: AppPaths.rawSubscriptionPath)
            }
            if let oldG = oldGoogleSub {
                try? oldG.write(toFile: AppPaths.googleSubPath, atomically: true, encoding: .utf8)
            } else {
                try? FileManager.default.removeItem(atPath: AppPaths.googleSubPath)
            }
            throw error
        }
        // Downloading a subscription can outlive a default change made in the node panel.
        let latest = SettingsStore.load()
        if latest.defaultAiNode != beforeImport.defaultAiNode {
            settings.setDefaultNode(latest.defaultAiNode, ai: true)
        }
        if latest.defaultDownloadNode != beforeImport.defaultDownloadNode {
            settings.setDefaultNode(latest.defaultDownloadNode, ai: false)
        }
        SettingsStore.save(settings)

        let summary: String
        if gOk || hasGoogleFile {
            summary = "双通道配置已更新：下载通道 \(nodeCount) 节点 + AI 代理通道 (\(aiGroupName))。"
        } else if !hasSecondSubUrl {
            summary = "单订阅双通道已启用：共 \(nodeCount) 个节点，AI 代理组 (\(aiGroupName)) 已自动复用全部节点并关闭链式代理防自环，可与下载通道分别锁定不同节点。"
        } else {
            summary = "下载通道已更新 (\(nodeCount) 节点)，AI 通道订阅拉取失败（\(gErr.isEmpty ? "网络超时" : gErr)），已自动降级为单订阅双通道复用（防自环）。"
        }
        return (nodeCount, summary)
    }

    @discardableResult
    public static func ensureBuiltInSubscription(_ settings: inout AppSettings) -> Int {
        AppPaths.ensureOfflineGeoAssets()
        if !FileManager.default.fileExists(atPath: AppPaths.googleSubPath),
           !settings.googleLandingSubUrl.isEmpty {
            _ = syncGoogleLandingSubscription(settings)
        }
        if let existing = try? String(contentsOfFile: AppPaths.rawSubscriptionPath, encoding: .utf8),
           !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let cnt = try? buildRuntimeConfig(existing, settings: &settings) {
                return cnt
            }
        }
        if !settings.subscriptionUrl.isEmpty {
            if let res = try? importFromTextOrUrl(settings.subscriptionUrl, settings: &settings) {
                return res.nodeCount
            }
        }
        return rebuildFromSaved(&settings)
    }

    @discardableResult
    public static func rebuildFromSaved(_ settings: inout AppSettings) -> Int {
        AppPaths.ensureOfflineGeoAssets()
        if !FileManager.default.fileExists(atPath: AppPaths.googleSubPath),
           !settings.googleLandingSubUrl.isEmpty {
            _ = syncGoogleLandingSubscription(settings)
        }
        if let raw = try? String(contentsOfFile: AppPaths.rawSubscriptionPath, encoding: .utf8),
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let cnt = try? buildRuntimeConfig(raw, settings: &settings) {
            return cnt
        }
        if !settings.customSingleNodes.isEmpty {
            let raw = settings.customSingleNodes.joined(separator: "\n")
            if let cnt = try? buildRuntimeConfig(raw, settings: &settings) {
                return cnt
            }
        }
        // A failed refresh must not erase an existing protected, validated configuration.
        if let prior = try? String(contentsOfFile: AppPaths.runtimeConfigPath, encoding: .utf8),
           (prior.hasPrefix("# Generated by CareyClash-Mac v1.06 ") || prior.hasPrefix("# Generated by CareyClash-Mac v1.05 ") || prior.hasPrefix("# Generated by CareyClash-Mac v1.04 ") || prior.hasPrefix("# Generated by CareyClash-Mac v1.03 ")), prior.contains("  - MATCH,") {
            return 0
        }
        let minimal = buildHeaderYaml(settings) +
            "proxies: []\nproxy-groups:\n  - name: CareyProxy\n    type: select\n    proxies:\n      - DIRECT\nrules:\n  - MATCH,REJECT\n"
        try? minimal.write(toFile: AppPaths.runtimeConfigPath, atomically: true, encoding: .utf8)
        settings.runtimeConfigPath = AppPaths.runtimeConfigPath
        settings.primaryGroupName = "CareyProxy"
        return 0
    }

    public static func buildRuntimeConfig(_ rawContent: String, settings: inout AppSettings) throws -> Int {
        if !settings.defaultDownloadNode.isEmpty { settings.defaultTaiwanNode = settings.defaultDownloadNode }
        AppPaths.ensureOfflineGeoAssets()
        var content = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)
        if looksLikeClashYaml(content) {
            return try buildFromClashYaml(content, settings: &settings)
        }
        if let decoded = tryDecodeBase64(content) {
            if looksLikeClashYaml(decoded) {
                return try buildFromClashYaml(decoded, settings: &settings)
            }
            content = decoded
        }

        var yamlProxies: [String] = []
        var nodeNames: [String] = []
        let lines = content.components(separatedBy: .newlines)
        var idx = 1
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let (nodeName, yamlItemRaw) = convertUriToClashProxyYaml(line, index: idx) {
                var uniqueName = nodeName
                var dup = 2
                while nodeNames.contains(uniqueName) {
                    uniqueName = "\(nodeName) #\(dup)"
                    dup += 1
                }
                var yamlItem = yamlItemRaw
                if uniqueName != nodeName {
                    yamlItem = yamlItem.replacingOccurrences(of: "name: \(yamlQuote(nodeName))", with: "name: \(yamlQuote(uniqueName))")
                }
                nodeNames.append(uniqueName)
                yamlProxies.append(yamlItem)
                idx += 1
            }
        }

        guard !yamlProxies.isEmpty else { throw ConfigBuilderError.noValidNodes }

        let primaryGroup = "CareyProxy"
        let relayGroup = (settings.enableAiChainRelay && settings.enableHighAvailRelay && !nodeNames.isEmpty) ? "CareyRelay" : primaryGroup
        var existingSet = Set(nodeNames)
        let (googleProxyBlocks, googleNodeNames) = extractGoogleLandingProxies(settings: settings, relayGroup: relayGroup, existingNames: &existingSet)

        if !settings.googleLandingSubUrl.isEmpty && googleNodeNames.isEmpty {
            throw ConfigBuilderError.invalidResponse("固定出口订阅不可用，已停止更新，未切换至下载节点。")
        }
        let dnsGroup = googleNodeNames.isEmpty || relayGroup != "CareyRelay" ? "CareyAutoFailover" : "CareyRelay"
        let warpBlock = WarpCredentialsStore.buildMihomoProxyYaml(settings: settings, creds: WarpCredentialsStore.load())
        let warpActive = (warpBlock != nil)
        var sb = buildHeaderYaml(settings, dnsGroup: dnsGroup)
        sb += "proxies:\n"
        for p in yamlProxies { sb += p + "\n" }
        for gp in googleProxyBlocks { sb += gp + "\n" }
        if let wb = warpBlock { sb += wb + "\n" }

        let aiGroupName = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        let hasAiGroup = !googleNodeNames.isEmpty || !nodeNames.isEmpty

        sb += "proxy-groups:\n"
        // HARD INVARIANT: CareyAI NEVER receives CareyWarpEscape!
        appendAiProxyGroup(&sb, settings: settings, primaryGroup: primaryGroup, googleNodeNames: googleNodeNames, fallbackMainNodes: nodeNames)
        appendHighAvailRelayGroup(&sb, mainNodes: nodeNames, name: dnsGroup, includeWarpEscape: warpActive && dnsGroup == "CareyAutoFailover")
        sb += "  - name: CareyProxy\n"
        sb += "    type: select\n"
        sb += "    proxies:\n"
        if warpActive { sb += "      - \"CareyWarpEscape\"\n" }
        for n in prioritizing(settings.defaultDownloadNode, in: nodeNames) { sb += "      - \(yamlQuote(n))\n" }
        sb += "      - DIRECT\n"

        sb += "rules:\n"
        appendInjectedRules(&sb, settings: settings, primaryGroup: primaryGroup, aiGroup: hasAiGroup ? aiGroupName : primaryGroup)
        sb += "  - DOMAIN-SUFFIX,local,DIRECT\n"
        sb += "  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve\n"
        sb += "  - GEOIP,LAN,DIRECT,no-resolve\n"
        if settings.moduleCnDirect { sb += "  - GEOIP,CN,DIRECT\n" }
        sb += "  - MATCH,\(aiGroupName)\n"

        try writeAndValidateRuntimeConfig(sb)
        settings.runtimeConfigPath = AppPaths.runtimeConfigPath
        settings.primaryGroupName = primaryGroup
        return nodeNames.count
    }

    /// Pre-validates candidate YAML with `mihomo -t` before replacing active config; automatically preserves last known-good config on error.
    public static func writeAndValidateRuntimeConfig(_ yamlContent: String) throws {
        let fm = FileManager.default
        let targetPath = AppPaths.runtimeConfigPath
        let candidatePath = targetPath + ".candidate"
        let lastGoodPath = targetPath + ".last_good"

        try yamlContent.write(toFile: candidatePath, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(atPath: candidatePath) }

        let coreBin = AppPaths.coreBinPath
        if fm.isExecutableFile(atPath: coreBin) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: coreBin)
            p.arguments = ["-t", "-d", AppPaths.dataDir, "-f", candidatePath]
            p.currentDirectoryURL = URL(fileURLWithPath: AppPaths.dataDir)
            let outPipe = Pipe()
            let errPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe

            var exited = false
            do {
                try p.run()
                let deadline = Date().addingTimeInterval(6.0)
                while p.isRunning && Date() < deadline {
                    usleep(50_000)
                }
                if p.isRunning {
                    p.terminate()
                } else {
                    exited = true
                }
            } catch {
                exited = false
            }

            if exited && p.terminationStatus != 0 {
                let outTxt = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let errTxt = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                let combined = (outTxt + "\n" + errTxt)
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                let snippet = combined.last ?? "YAML 语法或节点参数不兼容"

                // Ensure active runtime config remains intact from last_good if missing
                if !fm.fileExists(atPath: targetPath) && fm.fileExists(atPath: lastGoodPath) {
                    try? fm.copyItem(atPath: lastGoodPath, toPath: targetPath)
                }
                throw ConfigBuilderError.invalidResponse("新订阅/配置预检未通过（已自动保留上一份可用配置，未影响当前稳连）：\(snippet)")
            }
        }

        // Validation passed -> atomically commit active config and refresh last_good snapshot
        try yamlContent.write(toFile: targetPath, atomically: true, encoding: .utf8)
        try? yamlContent.write(toFile: lastGoodPath, atomically: true, encoding: .utf8)
    }

    public static func isUsQuotaExhaustedThisMonth(_ settings: AppSettings) -> Bool {
        let m = settings.usQuotaExhaustedMonth.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !m.isEmpty else { return false }
        return DateFormatting.currentYearMonth().caseInsensitiveCompare(m) == .orderedSame
    }

    private static func getAiOrderRank(_ name: String, usExhausted: Bool) -> Int {
        if usExhausted {
            if NodeScorer.isSingaporeNode(name) { return 0 }
            if NodeScorer.isJapanNode(name) { return 1 }
            if NodeScorer.isUsNode(name) { return 2 }
            return 3
        } else {
            if NodeScorer.isUsNode(name) { return 0 }
            if NodeScorer.isSingaporeNode(name) { return 1 }
            if NodeScorer.isJapanNode(name) { return 2 }
            return 3
        }
    }

    private static func extractGoogleLandingProxies(
        settings: AppSettings,
        relayGroup: String,
        existingNames: inout Set<String>
    ) -> (blocks: [String], names: [String]) {
        var blocks: [String] = []
        var names: [String] = []

        guard !settings.googleLandingSubUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let raw = try? String(contentsOfFile: AppPaths.googleSubPath, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (blocks, names)
        }

        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var inProxies = false
        var currentBlock: [String] = []

        for rawLine in lines {
            let line = trimEnd(rawLine)
            if let first = line.first, !first.isWhitespace, first != "#" {
                if let colon = line.firstIndex(of: ":") {
                    let topKey = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
                    if inProxies {
                        flushGoogleProxyBlock(currentBlock, settings: settings, relayGroup: relayGroup, existingNames: &existingNames, blocks: &blocks, names: &names)
                        currentBlock.removeAll()
                    }
                    inProxies = topKey.caseInsensitiveCompare("proxies") == .orderedSame
                    continue
                }
            }
            if !inProxies { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            if trimmed.hasPrefix("- ") {
                if !currentBlock.isEmpty {
                    flushGoogleProxyBlock(currentBlock, settings: settings, relayGroup: relayGroup, existingNames: &existingNames, blocks: &blocks, names: &names)
                    currentBlock.removeAll()
                }
                currentBlock.append(line)
            } else if !currentBlock.isEmpty {
                currentBlock.append(line)
            }
        }
        if !currentBlock.isEmpty {
            flushGoogleProxyBlock(currentBlock, settings: settings, relayGroup: relayGroup, existingNames: &existingNames, blocks: &blocks, names: &names)
        }
        return (blocks, names)
    }

    private static func flushGoogleProxyBlock(
        _ blockLines: [String],
        settings: AppSettings,
        relayGroup: String,
        existingNames: inout Set<String>,
        blocks: inout [String],
        names: inout [String]
    ) {
        guard !blockLines.isEmpty else { return }
        let firstTrim = blockLines[0].trimmingCharacters(in: .whitespaces)

        if firstTrim.hasPrefix("- {") && firstTrim.hasSuffix("}") {
            guard let origName = extractFlowField(firstTrim, field: "name"), !origName.isEmpty else { return }
            let finalName = ensureUniqueGoogleName(origName, existing: existingNames)
            var line = "  " + firstTrim
            if finalName != origName {
                line = replaceFlowName(line, newName: finalName)
            }
            if settings.enableAiChainRelay && !relayGroup.isEmpty && !line.localizedCaseInsensitiveContains("dialer-proxy") {
                if let closeIdx = line.lastIndex(of: "}") {
                    line = String(line[..<closeIdx]) + ", dialer-proxy: \(yamlQuote(relayGroup))}"
                }
            }
            existingNames.insert(finalName)
            names.append(finalName)
            blocks.append(line)
            return
        }

        var extractedName = ""
        var nameLineIdx = -1
        var hasDialerProxy = false
        for (i, bl) in blockLines.enumerated() {
            let t = bl.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("- name:") {
                extractedName = unquoteYaml(String(t.dropFirst(7)).trimmingCharacters(in: .whitespaces))
                nameLineIdx = i
            } else if t.hasPrefix("name:") && extractedName.isEmpty {
                extractedName = unquoteYaml(String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                nameLineIdx = i
            }
            if t.lowercased().hasPrefix("dialer-proxy:") { hasDialerProxy = true }
        }
        guard !extractedName.isEmpty else { return }

        let uniqueName = ensureUniqueGoogleName(extractedName, existing: existingNames)
        var outLines: [String] = []
        // Normalize block indentation so `- ` always starts at 2 spaces
        let baseLead = leadingSpaces(blockLines[0])
        let delta = 2 - baseLead
        for (i, rawL) in blockLines.enumerated() {
            var l = adjustIndent(rawL, delta: delta)
            if i == nameLineIdx && uniqueName != extractedName {
                if let colon = l.firstIndex(of: ":") {
                    l = String(l[...colon]) + " " + yamlQuote(uniqueName)
                }
            }
            outLines.append(l)
        }
        if settings.enableAiChainRelay && !relayGroup.isEmpty && !hasDialerProxy {
            var propIndent = "    "
            if outLines.count > 1 {
                let sp = leadingSpaces(outLines[1])
                if sp >= 2 { propIndent = String(repeating: " ", count: sp) }
            }
            outLines.append("\(propIndent)dialer-proxy: \(yamlQuote(relayGroup))")
        }
        existingNames.insert(uniqueName)
        names.append(uniqueName)
        blocks.append(outLines.joined(separator: "\n"))
    }

    private static func ensureUniqueGoogleName(_ name: String, existing: Set<String>) -> String {
        var cand = existing.contains(name) ? "[AI通道] \(name)" : name
        var idx = 2
        while existing.contains(cand) {
            cand = "[AI通道] \(name) #\(idx)"
            idx += 1
        }
        return cand
    }

    static func prioritizing(_ preferred: String, in names: [String]) -> [String] {
        guard ProxyNodeInfo(name: preferred).isRealNode, names.contains(preferred) else { return names }
        return [preferred] + names.filter { $0 != preferred }
    }

    private static func appendAiProxyGroup(
        _ sb: inout String,
        settings: AppSettings,
        primaryGroup: String,
        googleNodeNames: [String],
        fallbackMainNodes: [String]
    ) {
        let hasDedicatedAi = !googleNodeNames.isEmpty
        var sourceNodes: [String] = []
        if hasDedicatedAi {
            sourceNodes = googleNodeNames
        } else {
            for n in fallbackMainNodes where !n.isEmpty && !NodeScorer.isInfoNode(n) && !sourceNodes.contains(n) {
                sourceNodes.append(n)
            }
        }
        guard !sourceNodes.isEmpty else { return }

        let aiGroup = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        let usExhausted = isUsQuotaExhaustedThisMonth(settings)
        let ordered = sourceNodes.sorted {
            getAiOrderRank($0, usExhausted: usExhausted) < getAiOrderRank($1, usExhausted: usExhausted)
        }

        sb += "  - name: \(yamlQuote(aiGroup))\n"
        sb += "    type: select\n"
        sb += "    proxies:\n"
        let pin = settings.defaultAiNode.isEmpty ? settings.aiSelectedNode : settings.defaultAiNode
        let blocked = settings.aiIpGuardEnabled || (!pin.isEmpty && !ordered.contains(pin))
        if blocked { sb += "      - REJECT\n" }
        for gn in prioritizing(pin, in: ordered) { sb += "      - \(yamlQuote(gn))\n" }
        if !blocked { sb += "      - REJECT\n" }
        // Only the trace endpoint can reach a candidate before its IP has been verified.
        if settings.aiIpGuardEnabled {
            sb += "  - name: CareyGuardProbe\n    type: select\n    proxies:\n      - \(yamlQuote(primaryGroup))\n"
            for node in sourceNodes { sb += "      - \(yamlQuote(node))\n" }
        }
    }

    private static func appendHighAvailRelayGroup(_ sb: inout String, mainNodes: [String], name: String, includeWarpEscape: Bool = false) {
        let transitNodes = mainNodes.filter { !NodeScorer.isInfoNode($0) }
        guard !transitNodes.isEmpty else { return }
        // Order transit relays: HK -> JP -> SG -> TW -> others (high-speed Asian transit into static AI landing)
        let sorted = transitNodes.sorted { a, b in
            func rank(_ s: String) -> Int {
                if NodeScorer.isHongKongNode(s) { return 0 }
                if NodeScorer.isJapanNode(s) { return 1 }
                if NodeScorer.isSingaporeNode(s) { return 2 }
                if NodeScorer.isTaiwanNode(s) { return 3 }
                return 4
            }
            return rank(a) < rank(b)
        }
        sb += "  - name: \(yamlQuote(name))\n"
        sb += "    type: fallback\n"
        sb += "    url: \"http://cp.cloudflare.com/generate_204\"\n"
        sb += "    interval: 20\n    timeout: 3000\n    lazy: false\n"
        sb += "    proxies:\n"
        for n in sorted.prefix(12) {
            sb += "      - \(yamlQuote(n))\n"
        }
        if includeWarpEscape {
            sb += "      - \"CareyWarpEscape\"\n"
        }
    }

    private static func appendInjectedRules(_ sb: inout String, settings: AppSettings, primaryGroup: String, aiGroup: String) {
        // Always keep loopback, LAN, and Tailscale (CareyDock/T3 cross-machine Hub & Funnel) DIRECT
        sb += "  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve\n"
        sb += "  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve\n"
        sb += "  - DOMAIN-SUFFIX,local,DIRECT\n"
        sb += "  - DOMAIN-SUFFIX,ts.net,DIRECT\n"

        sb += "  - IP-CIDR6,fd7a:115c:a1e0::/48,DIRECT,no-resolve\n"
        sb += "  - DOMAIN-SUFFIX,tailscale.com,DIRECT\n  - DOMAIN-SUFFIX,tailscale.io,DIRECT\n"
        sb += "  - DOMAIN-SUFFIX,t3coderelay.com,DIRECT\n"
        sb += "  - PROCESS-NAME,Tailscale,DIRECT\n  - PROCESS-NAME,tailscaled,DIRECT\n"
        if settings.blockQuic {
            sb += "  - AND,((NETWORK,UDP),(DST-PORT,443)),REJECT\n"
        }

        if settings.aiIpGuardEnabled && aiGroup != primaryGroup {
            sb += "  - DOMAIN,speed.cloudflare.com,CareyGuardProbe\n"
        }

        for agentRule in settings.customAgentRules where agentRule.enabled {
            if SovereigntyRuleGuard.validateRule(matchType: agentRule.matchType, value: agentRule.value, target: agentRule.target) == nil {
                sb += "  - \(agentRule.toMihomoRuleLine(primaryGroup: primaryGroup, aiGroup: aiGroup))\n"
            }
        }

        for r in settings.customRules {
            let rule = r.trimmingCharacters(in: .whitespacesAndNewlines)
            if rule.isEmpty || rule.hasPrefix("#") { continue }
            let resolved = rule
                .replacingOccurrences(of: "{PROXY}", with: primaryGroup)
                .replacingOccurrences(of: "{AI}", with: aiGroup)
            sb += "  - \(resolved)\n"
        }

        sb += "  - DOMAIN,www.cloudflare.com,\(primaryGroup)\n" // Download IP diagnostic
        if settings.modulePrivacyBlock {
            let blockDomains = [
                "adservice.google.com", "doubleclick.net", "googlesyndication.com",
                "telemetry.microsoft.com", "vortex.data.microsoft.com", "settings-win.data.microsoft.com"
            ]
            for d in blockDomains { sb += "  - DOMAIN-SUFFIX,\(d),REJECT\n" }
        }

        if settings.moduleVideoAirport {
            for d in downloadHosts { sb += "  - DOMAIN-SUFFIX,\(d),\(primaryGroup)\n" }
        }

        if settings.moduleAiGoogle {
            for d in aiPlatformDomains { sb += "  - DOMAIN-SUFFIX,\(d),\(aiGroup)\n" }
        }

        if settings.moduleCnDirect {
            for d in chinaDirectDomains { sb += "  - DOMAIN-SUFFIX,\(d),DIRECT\n" }
        }
    }

    private static func buildFromClashYaml(_ yaml: String, settings: inout AppSettings) throws -> Int {
        let managedTopKeys: Set<String> = [
            "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
            "allow-lan", "bind-address", "mode", "log-level", "ipv6",
            "external-controller", "secret", "unified-delay", "tcp-concurrent",
            "keep-alive-interval", "find-process-mode", "dns", "tun", "profile"
        ]

        let lines = yaml.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var proxyCount = 0
        var detectedSelectGroup = ""
        var inProxies = false
        var inProxyGroups = false
        var currentGroupName = ""
        var existingProxyNames = Set<String>()
        var mainNodeNames: [String] = []

        for rawLine in lines {
            let te = trimEnd(rawLine)
            if let first = te.first, !first.isWhitespace, first != "#" {
                if let colon = te.firstIndex(of: ":") {
                    let topKey = String(te[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                    inProxies = (topKey == "proxies")
                    inProxyGroups = (topKey == "proxy-groups")
                }
            }
            let t = te.trimmingCharacters(in: .whitespaces)
            if inProxies {
                if t.hasPrefix("- {") {
                    proxyCount += 1
                    if let nm = extractFlowField(t, field: "name"), !nm.isEmpty {
                        existingProxyNames.insert(nm)
                        if !NodeScorer.isInfoNode(nm) && !mainNodeNames.contains(nm) { mainNodeNames.append(nm) }
                    }
                } else if t.hasPrefix("- name:") {
                    proxyCount += 1
                    let nm = unquoteYaml(String(t.dropFirst(7)).trimmingCharacters(in: .whitespaces))
                    if !nm.isEmpty {
                        existingProxyNames.insert(nm)
                        if !NodeScorer.isInfoNode(nm) && !mainNodeNames.contains(nm) { mainNodeNames.append(nm) }
                    }
                }
            } else if inProxyGroups {
                if t.hasPrefix("- {") && detectedSelectGroup.isEmpty {
                    if let gtype = extractFlowField(t, field: "type"), gtype.caseInsensitiveCompare("select") == .orderedSame {
                        if let gname = extractFlowField(t, field: "name"), !gname.isEmpty {
                            detectedSelectGroup = gname
                        }
                    }
                } else if t.hasPrefix("- name:") {
                    currentGroupName = unquoteYaml(String(t.dropFirst(7)).trimmingCharacters(in: .whitespaces))
                } else if t.hasPrefix("name:") && currentGroupName.isEmpty {
                    currentGroupName = unquoteYaml(String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                } else if t.hasPrefix("type:") && detectedSelectGroup.isEmpty {
                    let gtype = unquoteYaml(String(t.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                    if gtype.caseInsensitiveCompare("select") == .orderedSame && !currentGroupName.isEmpty {
                        detectedSelectGroup = currentGroupName
                    }
                }
            }
        }

        let primaryGroup = detectedSelectGroup.isEmpty ? "GLOBAL" : detectedSelectGroup
        let useHaRelay = settings.enableAiChainRelay && settings.enableHighAvailRelay && !mainNodeNames.isEmpty
        let relayGroup = useHaRelay ? "CareyRelay" : primaryGroup
        let (googleProxyBlocks, googleNodeNames) = extractGoogleLandingProxies(settings: settings, relayGroup: relayGroup, existingNames: &existingProxyNames)
        let aiGroupName = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        let hasAiGroup = !googleNodeNames.isEmpty || !mainNodeNames.isEmpty
        let aiGroup = hasAiGroup ? aiGroupName : primaryGroup

        if !settings.googleLandingSubUrl.isEmpty && googleNodeNames.isEmpty {
            throw ConfigBuilderError.invalidResponse("固定出口订阅不可用，已停止更新，未切换至下载节点。")
        }
        let dnsGroup = !googleNodeNames.isEmpty && useHaRelay ? "CareyRelay" : "CareyAutoFailover"
        let warpBlock = WarpCredentialsStore.buildMihomoProxyYaml(settings: settings, creds: WarpCredentialsStore.load())
        let warpActive = (warpBlock != nil)
        var keptBody = ""
        var blockGroup = ""
        var primaryListStart: String.Index?
        var listIndent = 0
        let preferred = mainNodeNames.contains(settings.defaultDownloadNode) ? settings.defaultDownloadNode : ""

        var skippingSection = false
        var injectedGoogleProxies = false
        var injectedAiGroup = false
        var activeListSection = ""
        var rawListDelta = 0
        var detectedSectionIndent = false

        for rawLine in lines {
            let te = trimEnd(rawLine)
            if let first = te.first, !first.isWhitespace, first != "#" {
                if let colon = te.firstIndex(of: ":") {
                    let topKey = String(te[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                    skippingSection = managedTopKeys.contains(topKey) || topKey == "rules"
                    if topKey == "proxies" || topKey == "proxy-groups" || topKey == "rules" {
                        activeListSection = topKey
                        detectedSectionIndent = false
                        rawListDelta = 0
                    } else {
                        activeListSection = ""
                    }
                }
            }
            if skippingSection { continue }

            var outLine = te
            let t = te.trimmingCharacters(in: .whitespaces)

            if !activeListSection.isEmpty &&
                t.lowercased() != "proxies:" &&
                t.lowercased() != "proxy-groups:" &&
                t.lowercased() != "rules:" &&
                !t.isEmpty && !t.hasPrefix("#") {
                let lead = leadingSpaces(outLine)
                if !detectedSectionIndent && t.hasPrefix("-") {
                    rawListDelta = 2 - lead
                    detectedSectionIndent = true
                }
                if detectedSectionIndent && rawListDelta != 0 {
                    outLine = adjustIndent(outLine, delta: rawListDelta)
                }
            }

            if activeListSection == "proxy-groups" {
                let indent = leadingSpaces(outLine)
                if !t.isEmpty && !t.hasPrefix("#") && indent <= listIndent && !t.hasPrefix("- ") {
                    primaryListStart = nil
                }
                if t.hasPrefix("- {") {
                    blockGroup = ""
                    primaryListStart = nil
                    outLine = sanitizeFlowProxyGroupLine(outLine, primaryGroup: primaryGroup, settings: settings, preferred: preferred, includeWarpEscape: warpActive)
                } else if t.hasPrefix("- name:") {
                    blockGroup = unquoteYaml(String(t.dropFirst(7)).trimmingCharacters(in: .whitespaces))
                    primaryListStart = nil
                } else if blockGroup == primaryGroup && t.hasPrefix("proxies:") {
                    if t.contains("[") {
                        outLine = sanitizeFlowProxyGroupLine(outLine, primaryGroup: primaryGroup, settings: settings, preferred: preferred, includeWarpEscape: warpActive)
                    } else {
                        listIndent = indent
                        keptBody += outLine + "\n"
                        if warpActive {
                            let itemIndent = String(repeating: " ", count: indent + 2)
                            keptBody += "\(itemIndent)- \"CareyWarpEscape\"\n"
                        }
                        primaryListStart = keptBody.endIndex
                        continue
                    }
                } else if t.hasPrefix("- ") {
                    let itemName = unquoteYaml(String(t.dropFirst(2)).trimmingCharacters(in: .whitespaces))
                    if NodeScorer.isInfoNode(itemName) { continue }
                    if let start = primaryListStart, !preferred.isEmpty, itemName == preferred {
                        keptBody.insert(contentsOf: outLine + "\n", at: start)
                        primaryListStart = nil
                        continue
                    }
                }
            }

            keptBody += outLine + "\n"

            if !injectedGoogleProxies && t.lowercased() == "proxies:" && (!googleProxyBlocks.isEmpty || warpBlock != nil) {
                for gp in googleProxyBlocks { keptBody += gp + "\n" }
                if let wb = warpBlock { keptBody += wb + "\n" }
                injectedGoogleProxies = true
            } else if !injectedAiGroup && t.lowercased() == "proxy-groups:" && hasAiGroup {
                // HARD INVARIANT: CareyAI NEVER receives CareyWarpEscape!
                appendAiProxyGroup(&keptBody, settings: settings, primaryGroup: primaryGroup, googleNodeNames: googleNodeNames, fallbackMainNodes: mainNodeNames)
                appendHighAvailRelayGroup(&keptBody, mainNodes: mainNodeNames, name: dnsGroup, includeWarpEscape: warpActive && dnsGroup == "CareyAutoFailover")
                injectedAiGroup = true
            }
        }

        guard injectedAiGroup, !mainNodeNames.isEmpty, primaryGroup != aiGroup else { throw ConfigBuilderError.noValidNodes }
        keptBody += "rules:\n"
        appendInjectedRules(&keptBody, settings: settings, primaryGroup: primaryGroup, aiGroup: aiGroup)
        if settings.moduleCnDirect { keptBody += "  - GEOIP,CN,DIRECT\n" }
        keptBody += "  - MATCH,\(aiGroup)\n"
        let finalYaml = buildHeaderYaml(settings, dnsGroup: dnsGroup) + keptBody
        try writeAndValidateRuntimeConfig(finalYaml)
        settings.runtimeConfigPath = AppPaths.runtimeConfigPath
        settings.primaryGroupName = primaryGroup
        return proxyCount
    }

    private static func sanitizeFlowProxyGroupLine(_ line: String, primaryGroup: String, settings: AppSettings, preferred: String, includeWarpEscape: Bool = false) -> String {
        guard let range = line.range(of: #"proxies\s*:\s*\[([^\]]*)\]"#, options: .regularExpression) else { return line }
        let matched = String(line[range])
        guard let lb = matched.firstIndex(of: "["), let rb = matched.lastIndex(of: "]") else { return line }
        let prefix = String(matched[...lb])
        let rawList = String(matched[matched.index(after: lb)..<rb])
        let items = splitFlowYamlItems(rawList)
        guard !items.isEmpty else { return line }

        var cleaned = items.filter { item in
            let unq = unquoteYaml(item.trimmingCharacters(in: .whitespaces))
            return !unq.isEmpty && !NodeScorer.isInfoNode(unq)
        }.map { $0.trimmingCharacters(in: .whitespaces) }
        guard !cleaned.isEmpty else { return line }

        let gname = extractFlowField(line, field: "name") ?? primaryGroup
        if gname == primaryGroup && settings.lockTaiwanDefault {
            var twPreferred: [String] = []
            var others: [String] = []
            for it in cleaned {
                let unq = unquoteYaml(it)
                if NodeScorer.isTaiwanNode(unq) {
                    if !settings.defaultTaiwanNode.isEmpty && unq == settings.defaultTaiwanNode {
                        twPreferred.insert(it, at: 0)
                    } else {
                        twPreferred.append(it)
                    }
                } else {
                    others.append(it)
                }
            }
            if !twPreferred.isEmpty {
                cleaned = twPreferred + others
            }
        }

        if gname == primaryGroup && !preferred.isEmpty,
           let index = cleaned.firstIndex(where: { unquoteYaml($0) == preferred }) {
            let item = cleaned.remove(at: index)
            cleaned.insert(item, at: 0)
        }
        if gname == primaryGroup && includeWarpEscape && !cleaned.contains(where: { unquoteYaml($0) == "CareyWarpEscape" }) {
            cleaned.insert("\"CareyWarpEscape\"", at: 0)
        }
        let rebuilt = prefix + cleaned.joined(separator: ", ") + "]"
        return line.replacingCharacters(in: range, with: rebuilt)
    }

    public static func splitFlowYamlItems(_ raw: String) -> [String] {
        var list: [String] = []
        var cur = ""
        var inSingle = false
        var inDouble = false
        for ch in raw {
            if ch == "'" && !inDouble { inSingle.toggle(); cur.append(ch) }
            else if ch == "\"" && !inSingle { inDouble.toggle(); cur.append(ch) }
            else if ch == "," && !inSingle && !inDouble {
                let s = cur.trimmingCharacters(in: .whitespaces)
                if !s.isEmpty { list.append(s) }
                cur = ""
            } else {
                cur.append(ch)
            }
        }
        let last = cur.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { list.append(last) }
        return list
    }

    public static func buildHeaderYaml(_ settings: AppSettings, dnsGroup: String = "") -> String {
        let suffix = dnsGroup.isEmpty ? "" : "#" + dnsGroup
        var lines: [String] = [
            "# Generated by CareyClash-Mac v\(AppSettings.appVersion) (\(AppSettings.editionTag)) - Zero-Leak Dual-Channel",
            "mixed-port: \(settings.mixedPort)",
            "allow-lan: \(settings.allowLan ? "true" : "false")",
            "bind-address: \(settings.allowLan ? "\"*\"" : "127.0.0.1")",
            "mode: \(settings.mode.isEmpty ? "rule" : settings.mode)",
            "log-level: info",
            "ipv6: false",
            "unified-delay: true",
            "tcp-concurrent: true",
            "keep-alive-interval: 20",
            "find-process-mode: strict",
            "external-controller: 127.0.0.1:\(settings.controllerPort)",
            "secret: \(yamlQuote(settings.controllerSecret))",
            "profile:",
            "  store-selected: false", // Never persist a temporary selector.
            "  store-fake-ip: true",
            "dns:",
            "  enable: true",
            "  ipv6: false",
            "  listen: 127.0.0.1:1053",
            "  enhanced-mode: fake-ip",
            "  fake-ip-range: 198.18.0.1/16",
            "  respect-rules: true",
            "  fake-ip-filter:",
            "    - \"*.lan\"",
            "    - \"*.local\"",
            "    - \"+.ts.net\"",
            "    - \"+.tailscale.com\"",
            "    - \"+.tailscale.io\"",
            "    - \"*.t3coderelay.com\"",
            "    - \"+.t3coderelay.com\"",
            "    - \"localhost.ptlogin2.qq.com\"",
            "    - \"+.msftconnecttest.com\"",
            "    - \"+.msftncsi.com\"",
            "    - \"+.apple.com\"",
            "    - \"+.icloud.com\"",
            "  default-nameserver:",
            "    - 223.5.5.5",
            "    - 119.29.29.29",
            "  proxy-server-nameserver:",
            "    - https://doh.pub/dns-query",
            "    - https://dns.alidns.com/dns-query",
            "  direct-nameserver:",
            "    - https://doh.pub/dns-query",
            "    - https://dns.alidns.com/dns-query",
            "  nameserver:",
            "    - https://1.1.1.1/dns-query\(suffix)",
            "    - https://dns.google/dns-query\(suffix)",
            "  nameserver-policy:",
            "    \"+.ts.net\": [\"100.100.100.100\"]",
            "    \"+.tailscale.com,+.tailscale.io,+.t3coderelay.com\": [\"https://doh.pub/dns-query\"]",
            "    \"+.cn\":",
            "      - https://doh.pub/dns-query",
            "      - https://dns.alidns.com/dns-query",
            "    \"+.baidu.com,+.qq.com,+.weixin.qq.com,+.taobao.com,+.jd.com,+.bilibili.com,+.feishu.cn,+.aliyun.com\":",
            "      - https://doh.pub/dns-query",
            "      - https://dns.alidns.com/dns-query",
            "tun:",
            "  enable: \(settings.tunEnabled ? "true" : "false")",
            "  stack: mixed",
            "  auto-route: true",
            "  auto-detect-interface: true",
            "  strict-route: \(settings.strictRoute ? "true" : "false")",
            "  route-exclude-address:",
            "    - 100.64.0.0/10",
            "    - fd7a:115c:a1e0::/48",
            "    - 127.0.0.0/8",
            "    - 10.0.0.0/8",
            "    - 172.16.0.0/12",
            "    - 192.168.0.0/16",
            "  dns-hijack:",
            "    - any:53",
            ""
        ]
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func looksLikeClashYaml(_ text: String) -> Bool {
        if text.isEmpty { return false }
        let patterns = [
            #"(?m)^proxies\s*:"#,
            #"(?m)^proxy-providers\s*:"#,
            #"(?m)^proxy-groups\s*:"#
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private static func isSingleNodeUri(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("vless://") || lower.hasPrefix("vmess://") ||
            lower.hasPrefix("ss://") || lower.hasPrefix("trojan://") ||
            lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://")
    }

    private static func tryDecodeBase64(_ text: String) -> String? {
        guard let decoded = tryDecodeBase64Raw(text), !decoded.isEmpty else { return nil }
        if decoded.contains("://") || looksLikeClashYaml(decoded) { return decoded }
        return nil
    }

    private static func tryDecodeBase64Raw(_ text: String) -> String? {
        var clean = text.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let mod = clean.count % 4
        if mod > 0 { clean += String(repeating: "=", count: 4 - mod) }
        guard let data = Data(base64Encoded: clean),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return str
    }

    // MARK: - Single Node URI Parsers (VLESS / Trojan / SS / VMess / Hysteria2)

    private static func convertUriToClashProxyYaml(_ uri: String, index: Int) -> (String, String)? {
        let lower = uri.lowercased()
        if lower.hasPrefix("vless://") { return parseVless(uri, index: index) }
        if lower.hasPrefix("trojan://") { return parseTrojan(uri, index: index) }
        if lower.hasPrefix("ss://") { return parseShadowsocks(uri, index: index) }
        if lower.hasPrefix("vmess://") { return parseVmess(uri, index: index) }
        if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") { return parseHysteria2(uri, index: index) }
        return nil
    }

    private static func parseVless(_ raw: String, index: Int) -> (String, String)? {
        guard let comp = URLComponents(string: raw), let host = comp.host else { return nil }
        let q = queryDict(comp)
        let name = decodeFragment(comp.fragment, fallback: "VLESS-\(index)")
        let uuid = (comp.user ?? "").removingPercentEncoding ?? (comp.user ?? "")
        let port = comp.port ?? 443
        let security = q["security"] ?? ""
        let net = q["type"] ?? "tcp"
        let sni = q["sni"] ?? host
        let fp = q["fp"] ?? "chrome"
        let flow = q["flow"] ?? ""
        let pbk = q["pbk"] ?? ""
        let sid = q["sid"] ?? ""
        let path = q["path"] ?? "/"
        let wsHost = q["host"] ?? ""

        var lines = [
            "  - name: \(yamlQuote(name))",
            "    type: vless",
            "    server: \(yamlQuote(host))",
            "    port: \(port)",
            "    uuid: \(yamlQuote(uuid))",
            "    udp: true",
            "    network: \(yamlQuote(net))"
        ]
        if !flow.isEmpty { lines.append("    flow: \(yamlQuote(flow))") }
        if security == "tls" || security == "reality" {
            lines.append("    tls: true")
            lines.append("    servername: \(yamlQuote(sni))")
            lines.append("    client-fingerprint: \(yamlQuote(fp))")
        }
        if security == "reality" && !pbk.isEmpty {
            lines.append("    reality-opts:")
            lines.append("      public-key: \(yamlQuote(pbk))")
            if !sid.isEmpty { lines.append("      short-id: \(yamlQuote(sid))") }
        }
        if net == "ws" {
            lines.append("    ws-opts:")
            lines.append("      path: \(yamlQuote(path))")
            if !wsHost.isEmpty {
                lines.append("      headers:")
                lines.append("        Host: \(yamlQuote(wsHost))")
            }
        }
        return (name, lines.joined(separator: "\n"))
    }

    private static func parseTrojan(_ raw: String, index: Int) -> (String, String)? {
        guard let comp = URLComponents(string: raw), let host = comp.host else { return nil }
        let q = queryDict(comp)
        let name = decodeFragment(comp.fragment, fallback: "Trojan-\(index)")
        let pwd = (comp.user ?? "").removingPercentEncoding ?? (comp.user ?? "")
        let port = comp.port ?? 443
        let sni = q["sni"] ?? host
        let skip = (q["allowInsecure"] ?? "0")

        var lines = [
            "  - name: \(yamlQuote(name))",
            "    type: trojan",
            "    server: \(yamlQuote(host))",
            "    port: \(port)",
            "    password: \(yamlQuote(pwd))",
            "    sni: \(yamlQuote(sni))",
            "    udp: true"
        ]
        if skip == "1" || skip.lowercased() == "true" {
            lines.append("    skip-cert-verify: true")
        }
        return (name, lines.joined(separator: "\n"))
    }

    private static func parseShadowsocks(_ raw: String, index: Int) -> (String, String)? {
        var body = String(raw.dropFirst(5))
        var frag = ""
        if let hash = body.firstIndex(of: "#") {
            frag = String(body[body.index(after: hash)...])
            body = String(body[..<hash])
        }
        let name = decodeFragment(frag, fallback: "SS-\(index)")
        if !body.contains("@"), let dec = tryDecodeBase64Raw(body) { body = dec }
        guard let atIdx = body.lastIndex(of: "@") else { return nil }
        var userPart = String(body[..<atIdx])
        var hostPart = String(body[body.index(after: atIdx)...])
        if let qIdx = hostPart.firstIndex(of: "?") { hostPart = String(hostPart[..<qIdx]) }
        if !userPart.contains(":"), let decU = tryDecodeBase64Raw(userPart) { userPart = decU }
        guard let cIdx = userPart.firstIndex(of: ":"), let pIdx = hostPart.lastIndex(of: ":") else { return nil }
        let method = String(userPart[..<cIdx]).removingPercentEncoding ?? String(userPart[..<cIdx])
        let password = String(userPart[userPart.index(after: cIdx)...]).removingPercentEncoding ?? String(userPart[userPart.index(after: cIdx)...])
        let server = String(hostPart[..<pIdx]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let port = Int(String(hostPart[hostPart.index(after: pIdx)...])) ?? 443
        guard !server.isEmpty, !method.isEmpty else { return nil }

        let lines = [
            "  - name: \(yamlQuote(name))",
            "    type: ss",
            "    server: \(yamlQuote(server))",
            "    port: \(port)",
            "    cipher: \(yamlQuote(method))",
            "    password: \(yamlQuote(password))",
            "    udp: true"
        ]
        return (name, lines.joined(separator: "\n"))
    }

    private static func parseVmess(_ raw: String, index: Int) -> (String, String)? {
        guard let jsonStr = tryDecodeBase64Raw(String(raw.dropFirst(8)).trimmingCharacters(in: .whitespaces)),
              let data = jsonStr.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }

        func str(_ k: String, _ def: String = "") -> String {
            if let v = dict[k] {
                let s = "\(v)"
                if !s.isEmpty { return s }
            }
            return def
        }
        let name = str("ps", "VMess-\(index)")
        let server = str("add")
        let port = Int(str("port", "443")) ?? 443
        let uuid = str("id")
        let aid = Int(str("aid", "0")) ?? 0
        let net = str("net", "tcp")
        let tls = str("tls")
        let host = str("host")
        let sni = str("sni", host.isEmpty ? server : host)
        let path = str("path", "/")
        guard !server.isEmpty, !uuid.isEmpty else { return nil }

        var lines = [
            "  - name: \(yamlQuote(name))",
            "    type: vmess",
            "    server: \(yamlQuote(server))",
            "    port: \(port)",
            "    uuid: \(yamlQuote(uuid))",
            "    alterId: \(aid)",
            "    cipher: auto",
            "    udp: true",
            "    network: \(yamlQuote(net))"
        ]
        if tls.caseInsensitiveCompare("tls") == .orderedSame {
            lines.append("    tls: true")
            lines.append("    servername: \(yamlQuote(sni))")
        }
        if net == "ws" {
            lines.append("    ws-opts:")
            lines.append("      path: \(yamlQuote(path))")
            if !host.isEmpty {
                lines.append("      headers:")
                lines.append("        Host: \(yamlQuote(host))")
            }
        }
        return (name, lines.joined(separator: "\n"))
    }

    private static func parseHysteria2(_ raw: String, index: Int) -> (String, String)? {
        let normalized = raw.lowercased().hasPrefix("hy2://") ? "hysteria2://" + raw.dropFirst(6) : raw
        guard let comp = URLComponents(string: normalized), let host = comp.host else { return nil }
        let q = queryDict(comp)
        let name = decodeFragment(comp.fragment, fallback: "Hy2-\(index)")
        let pwd = (comp.user ?? "").removingPercentEncoding ?? (comp.user ?? "")
        let port = comp.port ?? 443
        let sni = q["sni"] ?? host
        let insecure = q["insecure"] ?? "0"

        var lines = [
            "  - name: \(yamlQuote(name))",
            "    type: hysteria2",
            "    server: \(yamlQuote(host))",
            "    port: \(port)",
            "    password: \(yamlQuote(pwd))",
            "    sni: \(yamlQuote(sni))"
        ]
        if insecure == "1" || insecure.lowercased() == "true" {
            lines.append("    skip-cert-verify: true")
        }
        return (name, lines.joined(separator: "\n"))
    }

    // MARK: - Helpers

    private static func queryDict(_ comp: URLComponents) -> [String: String] {
        var res: [String: String] = [:]
        for item in comp.queryItems ?? [] {
            if let v = item.value, !v.isEmpty { res[item.name] = v }
        }
        return res
    }

    private static func decodeFragment(_ frag: String?, fallback: String) -> String {
        guard let f = frag, !f.isEmpty else { return fallback }
        let s = (f.removingPercentEncoding ?? f).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? fallback : s
    }

    public static func yamlQuote(_ s: String) -> String {
        let safe = s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(safe)\""
    }

    public static func unquoteYaml(_ s: String) -> String {
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            if s.count >= 2 { return String(s.dropFirst().dropLast()) }
        }
        return s
    }

    private static func trimEnd(_ s: String) -> String {
        var res = s
        while let last = res.last, last == " " || last == "\t" || last == "\r" {
            res.removeLast()
        }
        return res
    }

    private static func leadingSpaces(_ s: String) -> Int {
        var count = 0
        for ch in s {
            if ch == " " { count += 1 } else { break }
        }
        return count
    }

    private static func adjustIndent(_ s: String, delta: Int) -> String {
        if delta == 0 { return s }
        if delta > 0 { return String(repeating: " ", count: delta) + s }
        let lead = leadingSpaces(s)
        let rem = min(-delta, lead)
        return String(s.dropFirst(rem))
    }

    private static func extractFlowField(_ line: String, field: String) -> String? {
        let pattern = #"(?:^|[\s{,])"# + NSRegularExpression.escapedPattern(for: field) + #"\s*:\s*(?:"([^"]+)"|'([^']+)'|([^,}]+))"#
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = line as NSString
        guard let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for g in 1...3 {
            let r = m.range(at: g)
            if r.location != NSNotFound {
                return ns.substring(with: r).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func replaceFlowName(_ line: String, newName: String) -> String {
        let pattern = #"name\s*:\s*(?:"[^"]+"|'[^']+'|[^,}]+)"#
        guard let rx = try? NSRegularExpression(pattern: pattern, options: []) else { return line }
        let ns = line as NSString
        guard let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return line }
        return ns.replacingCharacters(in: m.range, with: "name: \(yamlQuote(newName))")
    }
}
