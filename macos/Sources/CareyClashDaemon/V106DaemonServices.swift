import Foundation
import Darwin
import CareyClashShared

// MARK: - Module A: NetWatch & Deep Diagnostics Service

final class NetWatchService {
    unowned let engine: DaemonEngine
    private let lock = NSLock()
    private var history: [TrafficRateSample] = []
    private var prevConnBytes: [String: (up: Int64, down: Int64, ts: TimeInterval)] = [:]
    private var lastTotalUp: Int64 = 0
    private var lastTotalDown: Int64 = 0
    private var lastSampleTs: TimeInterval = 0
    private var lastAnomalyCount: Int = 0

    init(engine: DaemonEngine) {
        self.engine = engine
    }

    var cachedAnomalyCount: Int {
        lock.lock(); defer { lock.unlock() }
        return lastAnomalyCount
    }

    func snapshot() -> NetWatchSnapshot {
        let s = SettingsStore.load()
        let st = engine.getStatus()
        var snap = NetWatchSnapshot()
        snap.sampledAt = AgentPermission.formatIsoDate(Date())

        let nowTs = Date().timeIntervalSince1970
        let rawJson = mihomoHttp(method: "GET", port: s.controllerPort, path: "/connections", secret: s.controllerSecret, timeout: 3.0)

        var activeConns: [ActiveConnectionInfo] = []
        var totalUp: Int64 = 0
        var totalDown: Int64 = 0

        if let txt = rawJson,
           let data = txt.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            totalUp = (root["uploadTotal"] as? NSNumber)?.int64Value ?? 0
            totalDown = (root["downloadTotal"] as? NSNumber)?.int64Value ?? 0
            let list = root["connections"] as? [[String: Any]] ?? []
            let aiGroup = s.aiGroupName.isEmpty ? "CareyAI" : s.aiGroupName
            let primaryGroup = s.primaryGroupName.isEmpty ? "CareyProxy" : s.primaryGroupName

            for item in list {
                let id = item["id"] as? String ?? ""
                let up = (item["upload"] as? NSNumber)?.int64Value ?? 0
                let down = (item["download"] as? NSNumber)?.int64Value ?? 0
                let meta = item["metadata"] as? [String: Any] ?? [:]
                let rawProc = (meta["process"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawPath = (meta["processPath"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let proc = !rawProc.isEmpty ? rawProc : (!rawPath.isEmpty ? (rawPath as NSString).lastPathComponent : "unknown")
                let host = (meta["host"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let dstIp = (meta["destinationIP"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let dstPort = (meta["destinationPort"] as? String) ?? String((meta["destinationPort"] as? Int) ?? 0)
                let network = (meta["network"] as? String ?? "tcp").lowercased()
                let rule = (item["rule"] as? String ?? "") + ((item["rulePayload"] as? String).map { $0.isEmpty ? "" : "(\($0))" } ?? "")
                let chains = item["chains"] as? [String] ?? []
                let channel: String
                if chains.contains(where: { $0.caseInsensitiveCompare("DIRECT") == .orderedSame }) {
                    channel = "DIRECT"
                } else if chains.contains(where: { $0.caseInsensitiveCompare("REJECT") == .orderedSame }) {
                    channel = "REJECT"
                } else if chains.contains(aiGroup) {
                    channel = aiGroup
                } else if chains.contains(primaryGroup) {
                    channel = primaryGroup
                } else {
                    channel = chains.last ?? "DIRECT"
                }

                var dur = 0
                if let startStr = item["start"] as? String, let startDate = AgentPermission.parseIsoDate(startStr) {
                    dur = max(0, Int(Date().timeIntervalSince(startDate)))
                }

                activeConns.append(ActiveConnectionInfo(
                    id: id,
                    process: proc,
                    host: host.isEmpty ? dstIp : host,
                    dstIp: dstIp,
                    dstPort: dstPort,
                    network: network,
                    rule: rule,
                    channel: channel,
                    upBytes: up,
                    downBytes: down,
                    durationSec: dur
                ))
            }
        }

        // Compute global bandwidth rates & update rolling 60-sample ring buffer
        lock.lock()
        var upBps: Int64 = 0
        var downBps: Int64 = 0
        if lastSampleTs > 0 && nowTs > lastSampleTs {
            let dt = max(0.5, nowTs - lastSampleTs)
            if totalUp >= lastTotalUp { upBps = Int64(Double(totalUp - lastTotalUp) / dt) }
            if totalDown >= lastTotalDown { downBps = Int64(Double(totalDown - lastTotalDown) / dt) }
        }
        lastTotalUp = totalUp
        lastTotalDown = totalDown
        lastSampleTs = nowTs

        // Per-connection rate deltas
        var procRates: [String: (up: Int64, down: Int64)] = [:]
        var nextConnMap: [String: (up: Int64, down: Int64, ts: TimeInterval)] = [:]
        for c in activeConns {
            nextConnMap[c.id] = (c.upBytes, c.downBytes, nowTs)
            if let prev = prevConnBytes[c.id], nowTs > prev.ts {
                let dt = max(0.5, nowTs - prev.ts)
                let du = c.upBytes >= prev.up ? Int64(Double(c.upBytes - prev.up) / dt) : 0
                let dd = c.downBytes >= prev.down ? Int64(Double(c.downBytes - prev.down) / dt) : 0
                let cur = procRates[c.process] ?? (0, 0)
                procRates[c.process] = (cur.up + du, cur.down + dd)
            }
        }
        prevConnBytes = nextConnMap

        history.append(TrafficRateSample(ts: nowTs, upBps: upBps, downBps: downBps))
        if history.count > 60 { history.removeFirst(history.count - 60) }
        let histCopy = history
        lock.unlock()

        let agg = NetWatchAnalyzer.aggregate(
            connections: activeConns,
            aiGroup: s.aiGroupName,
            aiIpGuardEnabled: s.aiIpGuardEnabled,
            aiIpDriftDetected: st.aiIpDriftDetected,
            lockedAiExitIp: s.lockedAiExitIp
        )

        var procs = agg.processes
        for i in 0..<procs.count {
            if let rate = procRates[procs[i].process] {
                procs[i].upBps = rate.up
                procs[i].downBps = rate.down
            }
        }

        lock.lock()
        lastAnomalyCount = agg.anomalies.count
        lock.unlock()

        snap.upBps = upBps
        snap.downBps = downBps
        snap.history = histCopy
        snap.processes = procs
        snap.connections = Array(activeConns.sorted { ($0.upBytes + $0.downBytes) > ($1.upBytes + $1.downBytes) }.prefix(120))
        snap.anomalies = agg.anomalies
        return snap
    }

    func closeConnection(id: String) -> Bool {
        let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.range(of: #"^[A-Za-z0-9\-_]+$"#, options: .regularExpression) != nil else {
            return false
        }
        let s = SettingsStore.load()
        return mihomoHttp(method: "DELETE", port: s.controllerPort, path: "/connections/\(clean)", secret: s.controllerSecret, timeout: 3.0) != nil
    }

    func runAiHealthCheck() -> [AiPlatformProbeResult] {
        let s = SettingsStore.load()
        let targets: [(id: String, name: String, url: String, channel: String, trace: Bool)] = [
            ("claude", "Claude", "https://claude.ai/cdn-cgi/trace", s.aiGroupName, true),
            ("gemini", "Gemini", "https://gemini.google.com/robots.txt", s.aiGroupName, false),
            ("openai", "OpenAI", "https://chatgpt.com/cdn-cgi/trace", s.aiGroupName, true),
            ("github", "GitHub", "https://api.github.com/zen", s.aiGroupName, false)
        ]

        let group = DispatchGroup()
        let resultLock = NSLock()
        var results = [String: AiPlatformProbeResult]()

        for t in targets {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let res = self.probePlatform(id: t.id, name: t.name, urlStr: t.url, channel: t.channel, mixedPort: s.mixedPort, isCfTrace: t.trace)
                resultLock.lock()
                results[t.id] = res
                resultLock.unlock()
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 8.0)

        return targets.map { t in
            results[t.id] ?? AiPlatformProbeResult(
                id: t.id, name: t.name, status: "timeout", httpStatus: 0, ttfbMs: 0,
                exitIp: "--", exitCountry: "--", channel: t.channel, summary: "探测超时"
            )
        }
    }

    func runTraceroute(host rawHost: String) -> (ok: Bool, host: String, hops: [TracerouteHop], error: String?) {
        guard let host = NetWatchAnalyzer.validateTracerouteHost(rawHost) else {
            return (false, rawHost, [], "无效的主机名或 IP（仅支持字母、数字、点、冒号和连字符）")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/traceroute")
        p.arguments = ["-n", "-m", "12", "-q", "1", "-w", "1", host]
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            return (false, host, [], "无法启动 traceroute：\(error.localizedDescription)")
        }
        let deadline = Date().addingTimeInterval(8.0)
        while p.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if p.isRunning { p.terminate() }
        let outTxt = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let hops = NetWatchAnalyzer.parseTracerouteOutput(outTxt)
        return (true, host, hops, nil)
    }

    func runFullDiagnose(includeTraceroute: Bool = false) -> FullDiagnoseReport {
        let s = SettingsStore.load()
        var report = FullDiagnoseReport()
        report.checkedAt = AgentPermission.formatIsoDate(Date())

        // 1. AI 4-platform check
        report.aiHealth = runAiHealthCheck()

        // 2. DNS health checks via Mihomo /dns/query
        let dnsTargets = [
            ("baidu.com", false),
            ("claude.ai", true),
            ("t3coderelay.com", false)
        ]
        var dnsItems: [DnsCheckItem] = []
        for (domain, expectProxy) in dnsTargets {
            let t0 = Date()
            let enc = domain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? domain
            let txt = mihomoHttp(method: "GET", port: s.controllerPort, path: "/dns/query?name=\(enc)&type=A", secret: s.controllerSecret, timeout: 3.0)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            var answers: [String] = []
            if let data = txt?.data(using: .utf8),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let arr = obj["Answer"] as? [[String: Any]] {
                for a in arr {
                    if let ip = a["data"] as? String { answers.append(ip) }
                }
            }
            let isFake = answers.contains(where: { $0.hasPrefix("198.18.") })
            let ok = !answers.isEmpty
            let note: String
            if !ok {
                note = "DNS 未返回解析结果"
            } else if domain == "t3coderelay.com" && isFake {
                note = "警告：t3coderelay.com 命中 Fake-IP，建议检查直连过滤"
            } else if expectProxy {
                note = isFake ? "Fake-IP 代理分流正常" : "真实海外解析正常"
            } else {
                note = "国内/主权直连解析正常"
            }
            dnsItems.append(DnsCheckItem(domain: domain, ok: ok, latencyMs: ms, answers: answers, fakeIp: isFake, note: note))
        }
        report.dnsChecks = dnsItems

        // 3. Sovereignty direct check
        let explainT3 = RouteExplainer.explain(host: "prod.t3coderelay.com", ip: "", port: 443, process: "", settings: s, activeRules: [], activeAiNode: "", activeDownloadNode: "")
        let explainTs = RouteExplainer.explain(host: "peer.ts.net", ip: "100.64.0.1", port: 443, process: "", settings: s, activeRules: [], activeAiNode: "", activeDownloadNode: "")
        let t3Direct = (explainT3["outbound"] as? String) == "DIRECT"
        let tsDirect = (explainTs["outbound"] as? String) == "DIRECT"
        let tsTunnel = EmergencyEndpoint.tunnel()
        report.sovereigntyOk = t3Direct && tsDirect
        report.sovereigntyDetail = "T3中继=\(t3Direct ? "DIRECT✓" : "异常") · Tailscale规则=\(tsDirect ? "DIRECT✓" : "异常") · Tailscale网卡=\(tsTunnel?.ip ?? "未检测到")"

        // 4. Direct vs Proxy 5-sample jitter & loss check
        var directSamples: [Int?] = []
        var proxySamples: [Int?] = []
        for _ in 0..<5 {
            directSamples.append(simpleHttpPing(urlStr: "http://connect.rom.miui.com/generate_204", viaProxyPort: nil, timeout: 2.5))
            proxySamples.append(simpleHttpPing(urlStr: "http://cp.cloudflare.com/generate_204", viaProxyPort: s.mixedPort, timeout: 3.5))
        }
        report.directJitter = NetWatchAnalyzer.computeJitter(target: "国内直连基线", samples: directSamples)
        report.proxyJitter = NetWatchAnalyzer.computeJitter(target: "代理出口基线", samples: proxySamples)

        // 5. Optional traceroute
        if includeTraceroute {
            let tr = runTraceroute(host: "1.1.1.1")
            report.tracerouteHops = tr.hops
        }

        // Plain-Chinese verdict & suggestions
        let aiOkCount = report.aiHealth.filter { $0.status == "ok" }.count
        let dLoss = report.directJitter?.lossPct ?? 0
        let pLoss = report.proxyJitter?.lossPct ?? 0
        let pJitter = report.proxyJitter?.jitterMs ?? 0
        var sug: [String] = []

        if dLoss >= 40 {
            report.verdict = "本地宽带/Wi-Fi 存在明显丢包（直连丢包 \(dLoss)%），卡顿根源在本地网络"
            sug.append("检查路由器/Wi-Fi 信号或切换有线网")
        } else if pLoss >= 40 || aiOkCount == 0 {
            report.verdict = "本地网络正常，但代理链路丢包 \(pLoss)%（AI 四站通过 \(aiOkCount)/4），请检查中转或落地节点"
            sug.append("在节点页测速切换良心云 HK/JP/SG 中转，或紧急时开启 WARP 应急逃生")
        } else if pJitter > 120 {
            report.verdict = "连通正常但代理抖动偏高（Jitter \(pJitter)ms），AI 四站通过 \(aiOkCount)/4"
            sug.append("可尝试切换延迟更稳的香港或日本良心云节点")
        } else if aiOkCount < 4 {
            let bad = report.aiHealth.filter { $0.status != "ok" }.map { "\($0.name)(\($0.status))" }.joined(separator: "、")
            report.verdict = "整体网络畅通，个别平台需关注：\(bad)"
            sug.append("检查异常平台是否触发风控验证或地区限制")
        } else {
            report.verdict = "全链路健康：本地直连稳（丢包 \(dLoss)%）、代理稳（抖动 \(pJitter)ms）、AI 四大平台 4/4 全部畅通"
        }

        if !report.sovereigntyOk {
            sug.append("主权直连规则异常，请重新重载 CareyClash 配置以保护 Tailscale 与 T3")
        }
        report.suggestions = sug
        return report
    }

    // MARK: - Helpers

    private func probePlatform(id: String, name: String, urlStr: String, channel: String, mixedPort: Int, isCfTrace: Bool) -> AiPlatformProbeResult {
        guard let url = URL(string: urlStr) else {
            return AiPlatformProbeResult(id: id, name: name, status: "error", httpStatus: 0, ttfbMs: 0, exitIp: "--", exitCountry: "--", channel: channel, summary: "URL无效")
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 7
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: mixedPort,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: mixedPort
        ]
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.setValue("CareyClash/\(AppSettings.appVersion)", forHTTPHeaderField: "User-Agent")

        let t0 = Date()
        let sem = DispatchSemaphore(value: 0)
        var httpCode = 0
        var bodyTxt = ""
        var errMsg: String?
        URLSession(configuration: cfg).dataTask(with: req) { data, resp, err in
            if let err = err { errMsg = err.localizedDescription }
            httpCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if let d = data { bodyTxt = String(decoding: d.prefix(4096), as: UTF8.self) }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 7)
        let ms = Int(Date().timeIntervalSince(t0) * 1000)

        if let errMsg = errMsg, httpCode == 0 {
            let isTimeout = errMsg.lowercased().contains("timed out")
            return AiPlatformProbeResult(id: id, name: name, status: isTimeout ? "timeout" : "error", httpStatus: 0, ttfbMs: ms, exitIp: "--", exitCountry: "--", channel: channel, summary: isTimeout ? "连接超时" : "连接失败")
        }

        var ip = "--"
        var loc = "--"
        if isCfTrace {
            for line in bodyTxt.components(separatedBy: .newlines) {
                if line.hasPrefix("ip=") { ip = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("loc=") { loc = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
            }
        }

        let lowBody = bodyTxt.lowercased()
        if httpCode == 403 && (lowBody.contains("cf-challenge") || lowBody.contains("turnstile") || lowBody.contains("just a moment")) {
            return AiPlatformProbeResult(id: id, name: name, status: "captcha", httpStatus: httpCode, ttfbMs: ms, exitIp: ip, exitCountry: loc, channel: channel, summary: "触发 CF 验证 (HTTP 403)")
        }
        if httpCode == 403 || httpCode == 451 {
            return AiPlatformProbeResult(id: id, name: name, status: "blocked", httpStatus: httpCode, ttfbMs: ms, exitIp: ip, exitCountry: loc, channel: channel, summary: "地区受限或拦截 (HTTP \(httpCode))")
        }
        if httpCode >= 200 && httpCode < 400 {
            let locNote = loc != "--" ? " · \(loc)" : ""
            return AiPlatformProbeResult(id: id, name: name, status: "ok", httpStatus: httpCode, ttfbMs: ms, exitIp: ip, exitCountry: loc, channel: channel, summary: "正常 \(ms)ms\(locNote)")
        }
        return AiPlatformProbeResult(id: id, name: name, status: "error", httpStatus: httpCode, ttfbMs: ms, exitIp: ip, exitCountry: loc, channel: channel, summary: "HTTP \(httpCode)")
    }

    private func simpleHttpPing(urlStr: String, viaProxyPort: Int?, timeout: TimeInterval) -> Int? {
        guard let url = URL(string: urlStr) else { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout + 0.5
        if let port = viaProxyPort {
            cfg.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: true,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: port,
                kCFNetworkProxiesHTTPSEnable as String: true,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: port
            ]
        } else {
            cfg.connectionProxyDictionary = [:]
        }
        let t0 = Date()
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        URLSession(configuration: cfg).dataTask(with: url) { _, resp, err in
            if err == nil, let code = (resp as? HTTPURLResponse)?.statusCode, code >= 200 && code < 500 {
                ok = true
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 1.0)
        return ok ? Int(Date().timeIntervalSince(t0) * 1000) : nil
    }

    private func mihomoHttp(method: String, port: Int, path: String, secret: String, timeout: TimeInterval) -> String? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = timeout
        let sem = DispatchSemaphore(value: 0)
        var out: String?
        URLSession(configuration: cfg).dataTask(with: req) { data, resp, err in
            if err == nil, let code = (resp as? HTTPURLResponse)?.statusCode, (200...299).contains(code) {
                out = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.5)
        return out
    }
}

// MARK: - Module B: Ephemeral Read-Only Mobile QR Share Server

final class MobileQrShareServer {
    private let lock = NSLock()
    private var serverFd: Int32 = -1
    private var port: UInt16 = 0
    private var token: String = ""
    private var filename: String = ""
    private var format: String = "shadowrocket"
    private var payload: Data = Data()
    private var expiresAt: Date = .distantPast
    private var expiryTimer: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.careyclash.mobile.share", attributes: .concurrent)

    func start(settings: AppSettings, format: String, ttlSec: TimeInterval = 600) throws -> [String: Any] {
        stop()
        let exported = MobileSyncExporter.export(settings: settings, format: format)
        var bytes = [UInt8](repeating: 0, count: 16)
        arc4random_buf(&bytes, bytes.count)
        let tok = bytes.map { String(format: "%02x", $0) }.joined()

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "CareyMobileShare", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to open share socket"])
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // ephemeral OS-assigned port
        addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw NSError(domain: "CareyMobileShare", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to bind ephemeral mobile share port"])
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &boundLen)
            }
        }
        let assignedPort = UInt16(bigEndian: boundAddr.sin_port)
        let exp = Date().addingTimeInterval(ttlSec)

        lock.lock()
        serverFd = fd
        port = assignedPort
        token = tok
        filename = exported.filename
        self.format = format.lowercased() == "stash" ? "stash" : "shadowrocket"
        payload = Data(exported.content.utf8)
        expiresAt = exp
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        expiryTimer = work
        lock.unlock()

        DispatchQueue.global().asyncAfter(deadline: .now() + ttlSec, execute: work)
        queue.async { [weak self] in self?.acceptLoop(fd: fd) }

        let lanIp = Self.detectLanIpv4() ?? "127.0.0.1"
        let tsIp = EmergencyEndpoint.tunnel()?.ip ?? ""
        let path = "/\(tok)/\(exported.filename)"
        return [
            "ok": true,
            "format": self.format,
            "filename": exported.filename,
            "port": Int(assignedPort),
            "lanIp": lanIp,
            "tailscaleIp": tsIp,
            "lanUrl": "http://\(lanIp):\(assignedPort)\(path)",
            "tailscaleUrl": tsIp.isEmpty ? "" : "http://\(tsIp):\(assignedPort)\(path)",
            "localUrl": "http://127.0.0.1:\(assignedPort)\(path)",
            "expiresAt": AgentPermission.formatIsoDate(exp),
            "ttlSec": Int(ttlSec)
        ]
    }

    func stop() {
        lock.lock()
        let fd = serverFd
        serverFd = -1
        port = 0
        token = ""
        payload = Data()
        expiresAt = .distantPast
        expiryTimer?.cancel()
        expiryTimer = nil
        lock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private func acceptLoop(fd: Int32) {
        while true {
            var caddr = sockaddr_in()
            var clen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &caddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(fd, $0, &clen)
                }
            }
            if cfd < 0 { break }
            let src = String(cString: inet_ntoa(caddr.sin_addr))
            queue.async { [weak self] in self?.handlePeer(cfd, source: src) }
        }
    }

    private func handlePeer(_ cfd: Int32, source: String) {
        defer { close(cfd) }
        var tv = timeval(tv_sec: 4, tv_usec: 0)
        setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard Self.isPrivateOrTailscale(source) else {
            sendText(cfd, status: 403, body: Data("Forbidden: private LAN / Tailscale only\n".utf8))
            return
        }
        var buf = [UInt8](repeating: 0, count: 2048)
        let n = recv(cfd, &buf, buf.count, 0)
        guard n > 0 else { return }
        let head = String(decoding: buf.prefix(n), as: UTF8.self)
        let firstLine = head.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { sendText(cfd, status: 400, body: Data("Bad Request".utf8)); return }
        let method = String(parts[0]).uppercased()
        let reqPath = String(parts[1]).split(separator: "?").first.map(String.init) ?? ""
        guard method == "GET" || method == "HEAD" else {
            sendText(cfd, status: 405, body: Data("Method Not Allowed".utf8))
            return
        }

        lock.lock()
        let validPath = "/\(token)/\(filename)"
        let data = payload
        let expired = Date() > expiresAt
        lock.unlock()

        guard !expired, !token.isEmpty, reqPath == validPath else {
            sendText(cfd, status: 404, body: Data("Not Found or Expired".utf8))
            return
        }
        sendText(cfd, status: 200, body: method == "HEAD" ? Data() : data, contentLengthOverride: data.count)
    }

    private func sendText(_ fd: Int32, status: Int, body: Data, contentLengthOverride: Int? = nil) {
        let txt = status == 200 ? "OK" : (status == 403 ? "Forbidden" : (status == 404 ? "Not Found" : "Error"))
        let len = contentLengthOverride ?? body.count
        let hdr = "HTTP/1.1 \(status) \(txt)\r\nContent-Type: text/plain; charset=utf-8\r\nX-Content-Type-Options: nosniff\r\nContent-Length: \(len)\r\nConnection: close\r\n\r\n"
        var out = Data(hdr.utf8)
        out.append(body)
        out.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            var sent = 0
            while sent < out.count {
                let r = send(fd, base.advanced(by: sent), out.count - sent, 0)
                if r <= 0 { break }
                sent += r
            }
        }
    }

    static func isPrivateOrTailscale(_ ip: String) -> Bool {
        var addr = in_addr()
        guard inet_pton(AF_INET, ip, &addr) == 1 else { return false }
        let v = UInt32(bigEndian: addr.s_addr)
        let a = (v >> 24) & 0xFF
        let b = (v >> 16) & 0xFF
        if a == 127 { return true }
        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 100 && (64...127).contains(b) { return true } // Tailscale CGNAT 100.64.0.0/10
        return false
    }

    static func detectLanIpv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cur {
            let name = String(cString: ptr.pointee.ifa_name)
            if let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                let sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                let ip = String(cString: inet_ntoa(sin.sin_addr))
                if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.") {
                    if name == "en0" || name == "en1" { return ip }
                    if fallback == nil { fallback = ip }
                }
            }
            cur = ptr.pointee.ifa_next
        }
        return fallback
    }
}

// MARK: - Module C: 60-Second Guarded Manual Config Transaction Manager

final class GuardedConfigManager {
    unowned let engine: DaemonEngine
    private let lock = NSLock()
    private var activeSnapshotId: String = ""
    private var startedAt: Date?
    private var expiresAt: Date?
    private var reason: String = ""
    private var timer: DispatchWorkItem?
    private var healthTimer: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.careyclash.guarded.confirm")

    init(engine: DaemonEngine) {
        self.engine = engine
    }

    func currentStatus() -> PendingConfigConfirm? {
        lock.lock(); defer { lock.unlock() }
        guard !activeSnapshotId.isEmpty, let start = startedAt, let exp = expiresAt else {
            return nil
        }
        let rem = max(0, Int(ceil(exp.timeIntervalSinceNow)))
        return PendingConfigConfirm(
            active: true,
            snapshotId: activeSnapshotId,
            startedAt: AgentPermission.formatIsoDate(start),
            expiresAt: AgentPermission.formatIsoDate(exp),
            remainingSec: rem,
            reason: reason
        )
    }

    /// Applies updated settings with pre-snapshot, mihomo -t dry-run, hot-reload, and guarded auto-rollback timer.
    func applyGuarded(newSettings: AppSettings, reason: String, timeoutSec: Int = 60) -> (ok: Bool, status: PendingConfigConfirm?, error: String?) {
        let clampedTimeout = min(max(timeoutSec, 3), 120)
        let prevSettings = SettingsStore.load()

        // 1. Save pre-change snapshot BEFORE touching active config
        guard let snap = SnapshotStore.create(settings: prevSettings, reason: "guarded_manual:\(reason)") else {
            return (false, nil, "无法保存变更前快照，已取消本次应用")
        }

        // 2. Write new settings, rebuild runtime YAML, validate via mihomo -t (if installed), then reload
        var candidate = newSettings
        SettingsStore.save(candidate)
        _ = ConfigBuilder.rebuildFromSaved(&candidate)
        SettingsStore.save(candidate)

        if let validationErr = validateRuntimeConfigWithMihomo() {
            SettingsStore.save(prevSettings)
            var revert = prevSettings
            _ = ConfigBuilder.rebuildFromSaved(&revert)
            return (false, nil, "配置语法校验未通过，已保持原配置：\(validationErr)")
        }

        do {
            try engine.apiReload()
        } catch {
            SettingsStore.save(prevSettings)
            var revert = prevSettings
            _ = ConfigBuilder.rebuildFromSaved(&revert)
            try? engine.apiReload()
            return (false, nil, "配置重载未通过，已自动保持原配置：\(error.localizedDescription)")
        }

        // 3. Arm countdown + 5s health check
        let now = Date()
        let exp = now.addingTimeInterval(TimeInterval(clampedTimeout))
        let snapId = snap.id

        lock.lock()
        timer?.cancel()
        healthTimer?.cancel()
        activeSnapshotId = snapId
        startedAt = now
        expiresAt = exp
        self.reason = reason

        let rollbackItem = DispatchWorkItem { [weak self] in
            self?.performAutoRollback(expectedSnapId: snapId, auditAction: "manual_auto_rollback", note: "超过 \(clampedTimeout) 秒未确认，已自动回滚")
        }
        timer = rollbackItem

        let healthDelay = min(5.0, Double(clampedTimeout) * 0.6)
        let healthItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let st = self.engine.getStatus()
            if !st.coreRunning && FileManager.default.isExecutableFile(atPath: AppPaths.coreBinPath) {
                self.performAutoRollback(expectedSnapId: snapId, auditAction: "manual_auto_rollback", note: "应用后内核未存活，已提前自动回滚")
            }
        }
        healthTimer = healthItem
        lock.unlock()

        queue.asyncAfter(deadline: .now() + TimeInterval(clampedTimeout), execute: rollbackItem)
        queue.asyncAfter(deadline: .now() + healthDelay, execute: healthItem)

        return (true, currentStatus(), nil)
    }

    func confirm() -> (ok: Bool, message: String) {
        lock.lock()
        guard !activeSnapshotId.isEmpty else {
            lock.unlock()
            return (false, "当前没有待确认的配置改动")
        }
        let sid = activeSnapshotId
        activeSnapshotId = ""
        startedAt = nil
        expiresAt = nil
        reason = ""
        timer?.cancel(); timer = nil
        healthTimer?.cancel(); healthTimer = nil
        lock.unlock()

        AuditStore.append(AgentAuditEntry(
            channel: "desktop",
            tool: "careyclash_control",
            action: "manual_confirm",
            dryRun: false,
            ok: true,
            summary: "用户已确认保留配置改动（释放快照 \(sid)）",
            snapshotId: sid
        ))
        return (true, "已确认保留当前配置")
    }

    func rollbackPending() -> (ok: Bool, message: String) {
        lock.lock()
        let sid = activeSnapshotId
        lock.unlock()
        guard !sid.isEmpty else {
            return (false, "当前没有待回滚的配置事务")
        }
        let ok = performAutoRollback(expectedSnapId: sid, auditAction: "manual_rollback", note: "用户主动回滚配置至快照 \(sid)")
        return (ok, ok ? "已立即回滚到修改前配置" : "回滚失败，请从快照列表手动恢复")
    }

    @discardableResult
    private func performAutoRollback(expectedSnapId: String, auditAction: String, note: String) -> Bool {
        lock.lock()
        guard activeSnapshotId == expectedSnapId else {
            lock.unlock()
            return false
        }
        activeSnapshotId = ""
        startedAt = nil
        expiresAt = nil
        reason = ""
        timer?.cancel(); timer = nil
        healthTimer?.cancel(); healthTimer = nil
        lock.unlock()

        guard let snap = SnapshotStore.load(id: expectedSnapId),
              let data = snap.settingsJson.data(using: .utf8),
              var restored = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return false
        }
        SettingsStore.save(restored)
        _ = ConfigBuilder.rebuildFromSaved(&restored)
        try? engine.apiReload()
        engine.log("GuardedConfig rollback applied (\(auditAction)): \(note)")
        AuditStore.append(AgentAuditEntry(
            channel: "desktop",
            tool: "careyclash_control",
            action: auditAction,
            dryRun: false,
            ok: true,
            summary: note,
            snapshotId: expectedSnapId
        ))
        return true
    }

    private func validateRuntimeConfigWithMihomo() -> String? {
        guard FileManager.default.isExecutableFile(atPath: AppPaths.coreBinPath),
              FileManager.default.fileExists(atPath: AppPaths.runtimeConfigPath) else {
            return nil
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: AppPaths.coreBinPath)
        p.arguments = ["-t", "-d", AppPaths.dataDir, "-f", AppPaths.runtimeConfigPath]
        let out = Pipe()
        let err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do {
            try p.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(4.0)
        while p.isRunning && Date() < deadline {
            usleep(30_000)
        }
        if p.isRunning { p.terminate(); return nil }
        if p.terminationStatus == 0 { return nil }
        let msg = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let errMsg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let combined = (msg + " " + errMsg).trimmingCharacters(in: .whitespacesAndNewlines)
        return combined.isEmpty ? "mihomo -t exit \(p.terminationStatus)" : String(combined.prefix(240))
    }
}

// MARK: - Module D: WARP Emergency Escape Runtime Controller

final class WarpRuntimeController {
    unowned let engine: DaemonEngine
    private let lock = NSLock()
    private var usqueProcess: Process?

    init(engine: DaemonEngine) {
        self.engine = engine
    }

    func status() -> [String: Any] {
        let s = SettingsStore.load()
        let creds = WarpCredentialsStore.load()
        let masqueBin = FileManager.default.isExecutableFile(atPath: AppPaths.usqueBinPath)
        lock.lock()
        let masqueRunning = usqueProcess?.isRunning == true
        lock.unlock()
        return [
            "ok": true,
            "enabled": s.warpEmergencyEnabled,
            "mode": s.warpMode,
            "endpoint": s.warpEndpoint,
            "registered": creds?.isValid == true,
            "credentials": creds?.redactedSummary() ?? ["registered": false],
            "masqueBinaryPresent": masqueBin,
            "masqueBinaryPath": AppPaths.usqueBinPath,
            "masqueRunning": masqueRunning,
            "aiProtected": true,
            "policyNote": "WARP 应急逃生仅接管下载/应急通道（CareyProxy / CareyAutoFailover），绝不触碰 CareyAI 谷歌新加坡固定出口。"
        ]
    }

    func register(endpointOverride: String = "") -> [String: Any] {
        do {
            let creds = try WarpCrypto.registerFreeDevice(endpointOverride: endpointOverride)
            guard WarpCredentialsStore.save(creds) else {
                return ["ok": false, "error": ["code": "storage_error", "message": "无法写入受限 WARP 凭据文件"]]
            }
            engine.log("WARP free device registered cleanly (credentials stored 0600, redacted).")
            return ["ok": true, "credentials": creds.redactedSummary(), "message": "Cloudflare WARP 免费设备凭据已注册并安全保存（0600）"]
        } catch {
            return ["ok": false, "error": ["code": "warp_register_failed", "message": "WARP 免费注册失败：\(error.localizedDescription)"]]
        }
    }

    func toggle(enabled: Bool, mode: String?, endpoint: String?) -> [String: Any] {
        var s = SettingsStore.load()
        if let m = mode?.lowercased(), (m == "wireguard" || m == "masque") {
            s.warpMode = m
        }
        if let ep = endpoint?.trimmingCharacters(in: .whitespacesAndNewlines), !ep.isEmpty {
            s.warpEndpoint = ep
        }
        if enabled {
            if s.warpMode == "wireguard" {
                if WarpCredentialsStore.load() == nil {
                    return ["ok": false, "error": ["code": "warp_not_registered", "message": "尚未注册 WARP 免费凭据，请先点击「一键注册免费凭据」"]]
                }
                stopUsque()
            } else {
                guard FileManager.default.isExecutableFile(atPath: AppPaths.usqueBinPath) else {
                    return ["ok": false, "error": ["code": "masque_binary_missing", "message": "未检测到 MASQUE 引擎 \(AppPaths.usqueBinPath)，可先使用内置零依赖 WireGuard 模式"]]
                }
                startUsqueIfNeeded()
            }
        } else {
            stopUsque()
        }

        s.warpEmergencyEnabled = enabled
        SettingsStore.save(s)
        do {
            try engine.apiReload()
        } catch {
            return ["ok": false, "error": ["code": "reload_failed", "message": "切换 WARP 重载失败：\(error.localizedDescription)"]]
        }
        var out = status()
        out["message"] = enabled ? "已开启 WARP 应急逃生（CareyAI 固定出口保持隔离保护）" : "已关闭 WARP 应急逃生，恢复常规下载通道"
        return out
    }

    func test() -> [String: Any] {
        let s = SettingsStore.load()
        let ep = WarpCredentialsStore.splitEndpoint(s.warpEndpoint)
        // Quick reachability check via Cloudflare trace if active, or TCP/UDP endpoint check
        let t0 = Date()
        var reachable = false
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        if fd >= 0 {
            defer { close(fd) }
            var hints = addrinfo()
            hints.ai_family = AF_INET
            hints.ai_socktype = SOCK_DGRAM
            var res: UnsafeMutablePointer<addrinfo>?
            if getaddrinfo(ep.host, String(ep.port), &hints, &res) == 0, let ai = res {
                defer { freeaddrinfo(res) }
                if connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 {
                    reachable = true
                }
            }
        }
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        return [
            "ok": true,
            "endpoint": "\(ep.host):\(ep.port)",
            "endpointResolvable": reachable,
            "probeMs": ms,
            "enabled": s.warpEmergencyEnabled,
            "registered": WarpCredentialsStore.load()?.isValid == true,
            "aiProtected": true
        ]
    }

    func startUsqueIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        if usqueProcess?.isRunning == true { return }
        guard FileManager.default.isExecutableFile(atPath: AppPaths.usqueBinPath) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: AppPaths.usqueBinPath)
        p.arguments = ["socks", "-b", "127.0.0.1", "-p", "29094"]
        p.currentDirectoryURL = URL(fileURLWithPath: (AppPaths.warpCredentialsPath as NSString).deletingLastPathComponent)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        usqueProcess = p
    }

    func stopUsque() {
        lock.lock()
        let p = usqueProcess
        usqueProcess = nil
        lock.unlock()
        if let p = p, p.isRunning {
            p.terminate()
        }
    }
}
