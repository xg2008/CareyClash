import Foundation
import CryptoKit
import Darwin

// MARK: - Module C: Guarded Manual Config Confirmation Transaction

public struct PendingConfigConfirm: Codable, Equatable {
    public var active: Bool = false
    public var snapshotId: String = ""
    public var startedAt: String = ""
    public var expiresAt: String = ""
    public var remainingSec: Int = 0
    public var reason: String = ""

    public init(
        active: Bool = false,
        snapshotId: String = "",
        startedAt: String = "",
        expiresAt: String = "",
        remainingSec: Int = 0,
        reason: String = ""
    ) {
        self.active = active
        self.snapshotId = snapshotId
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.remainingSec = remainingSec
        self.reason = reason
    }
}

// MARK: - Module A: NetWatch Models & Pure Analyzer

public struct TrafficRateSample: Codable, Equatable {
    public var ts: Double
    public var upBps: Int64
    public var downBps: Int64

    public init(ts: Double, upBps: Int64, downBps: Int64) {
        self.ts = ts
        self.upBps = upBps
        self.downBps = downBps
    }
}

public struct ProcessTrafficInfo: Codable, Equatable, Identifiable {
    public var id: String { process }
    public var process: String
    public var connCount: Int
    public var upBps: Int64
    public var downBps: Int64
    public var totalBytes: Int64
    public var channels: [String]
    public var topHosts: [String]

    public init(
        process: String,
        connCount: Int,
        upBps: Int64,
        downBps: Int64,
        totalBytes: Int64,
        channels: [String],
        topHosts: [String]
    ) {
        self.process = process
        self.connCount = connCount
        self.upBps = upBps
        self.downBps = downBps
        self.totalBytes = totalBytes
        self.channels = channels
        self.topHosts = topHosts
    }
}

public struct ActiveConnectionInfo: Codable, Equatable, Identifiable {
    public var id: String
    public var process: String
    public var host: String
    public var dstIp: String
    public var dstPort: String
    public var network: String
    public var rule: String
    public var channel: String
    public var upBytes: Int64
    public var downBytes: Int64
    public var durationSec: Int

    public init(
        id: String,
        process: String,
        host: String,
        dstIp: String,
        dstPort: String,
        network: String,
        rule: String,
        channel: String,
        upBytes: Int64,
        downBytes: Int64,
        durationSec: Int
    ) {
        self.id = id
        self.process = process
        self.host = host
        self.dstIp = dstIp
        self.dstPort = dstPort
        self.network = network
        self.rule = rule
        self.channel = channel
        self.upBytes = upBytes
        self.downBytes = downBytes
        self.durationSec = durationSec
    }
}

public struct NetWatchAnomaly: Codable, Equatable, Identifiable {
    public var id: String { "\(code):\(subject)" }
    public var code: String
    public var severity: String // "warn" | "high"
    public var subject: String
    public var message: String
    public var suggestion: String

    public init(code: String, severity: String, subject: String, message: String, suggestion: String) {
        self.code = code
        self.severity = severity
        self.subject = subject
        self.message = message
        self.suggestion = suggestion
    }
}

public struct NetWatchSnapshot: Codable, Equatable {
    public var upBps: Int64 = 0
    public var downBps: Int64 = 0
    public var history: [TrafficRateSample] = []
    public var processes: [ProcessTrafficInfo] = []
    public var connections: [ActiveConnectionInfo] = []
    public var anomalies: [NetWatchAnomaly] = []
    public var sampledAt: String = ""

    public init() {}
}

public struct AiPlatformProbeResult: Codable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var status: String // "ok" | "captcha" | "blocked" | "timeout" | "error"
    public var httpStatus: Int
    public var ttfbMs: Int
    public var exitIp: String
    public var exitCountry: String
    public var channel: String
    public var summary: String

    public init(
        id: String,
        name: String,
        status: String,
        httpStatus: Int,
        ttfbMs: Int,
        exitIp: String,
        exitCountry: String,
        channel: String,
        summary: String
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.httpStatus = httpStatus
        self.ttfbMs = ttfbMs
        self.exitIp = exitIp
        self.exitCountry = exitCountry
        self.channel = channel
        self.summary = summary
    }
}

public struct DnsCheckItem: Codable, Equatable, Identifiable {
    public var id: String { domain }
    public var domain: String
    public var ok: Bool
    public var latencyMs: Int
    public var answers: [String]
    public var fakeIp: Bool
    public var note: String

    public init(domain: String, ok: Bool, latencyMs: Int, answers: [String], fakeIp: Bool, note: String) {
        self.domain = domain
        self.ok = ok
        self.latencyMs = latencyMs
        self.answers = answers
        self.fakeIp = fakeIp
        self.note = note
    }
}

public struct JitterSummary: Codable, Equatable {
    public var target: String
    public var minMs: Int
    public var avgMs: Int
    public var maxMs: Int
    public var jitterMs: Int
    public var lossPct: Int

    public init(target: String, minMs: Int, avgMs: Int, maxMs: Int, jitterMs: Int, lossPct: Int) {
        self.target = target
        self.minMs = minMs
        self.avgMs = avgMs
        self.maxMs = maxMs
        self.jitterMs = jitterMs
        self.lossPct = lossPct
    }
}

public struct TracerouteHop: Codable, Equatable, Identifiable {
    public var id: Int { hop }
    public var hop: Int
    public var ip: String
    public var rttMs: Double
    public var timedOut: Bool

    public init(hop: Int, ip: String, rttMs: Double, timedOut: Bool) {
        self.hop = hop
        self.ip = ip
        self.rttMs = rttMs
        self.timedOut = timedOut
    }
}

public struct FullDiagnoseReport: Codable, Equatable {
    public var checkedAt: String = ""
    public var verdict: String = ""
    public var suggestions: [String] = []
    public var aiHealth: [AiPlatformProbeResult] = []
    public var dnsChecks: [DnsCheckItem] = []
    public var sovereigntyOk: Bool = true
    public var sovereigntyDetail: String = ""
    public var directJitter: JitterSummary?
    public var proxyJitter: JitterSummary?
    public var tracerouteHops: [TracerouteHop] = []

    public init() {}
}

public enum NetWatchAnalyzer {
    public static let sensitiveAiHosts = [
        "claude.ai", "anthropic.com", "claude.com", "clau.de",
        "openai.com", "chatgpt.com",
        "gemini.google.com", "aistudio.google.com", "generativelanguage.googleapis.com"
    ]

    public static func validateTracerouteHost(_ raw: String) -> String? {
        let host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.count <= 128 else { return nil }
        guard host.range(of: #"^[A-Za-z0-9.\-:]+$"#, options: .regularExpression) != nil else { return nil }
        guard !host.hasPrefix("-") else { return nil }
        return host
    }

    public static func parseTracerouteOutput(_ text: String) -> [TracerouteHop] {
        var hops: [TracerouteHop] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            guard let first = parts.first, let hopNum = Int(first), hopNum >= 1, hopNum <= 30 else { continue }
            if parts.count >= 2 && parts[1] == "*" {
                hops.append(TracerouteHop(hop: hopNum, ip: "*", rttMs: 0, timedOut: true))
                continue
            }
            var ip = "*"
            var rtt: Double = 0
            for (idx, token) in parts.dropFirst().enumerated() {
                if ip == "*", token.contains(".") || token.contains(":") {
                    ip = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]"))
                }
                if token.lowercased() == "ms", idx > 0 {
                    let prev = parts[idx] // offset by dropFirst
                    if let val = Double(prev.replacingOccurrences(of: "<", with: "")) {
                        rtt = val
                        break
                    }
                }
            }
            hops.append(TracerouteHop(hop: hopNum, ip: ip, rttMs: rtt, timedOut: ip == "*"))
        }
        return hops
    }

    public static func aggregate(
        connections: [ActiveConnectionInfo],
        aiGroup: String,
        aiIpGuardEnabled: Bool,
        aiIpDriftDetected: Bool,
        lockedAiExitIp: String
    ) -> (processes: [ProcessTrafficInfo], anomalies: [NetWatchAnomaly]) {
        struct Bucket {
            var count = 0
            var total: Int64 = 0
            var channels = Set<String>()
            var hostBytes: [String: Int64] = [:]
        }
        var byProc: [String: Bucket] = [:]
        var anomalies: [NetWatchAnomaly] = []
        var seenAnomaly = Set<String>()

        for c in connections {
            let proc = c.process.isEmpty ? "unknown" : c.process
            var b = byProc[proc] ?? Bucket()
            b.count += 1
            let bytes = c.upBytes + c.downBytes
            b.total += bytes
            b.channels.insert(c.channel)
            if !c.host.isEmpty {
                b.hostBytes[c.host, default: 0] += bytes
            }
            byProc[proc] = b

            // Silent anomaly check: high-sensitivity AI domain routed off CareyAI
            let lowHost = c.host.lowercased()
            let isSensitiveAi = sensitiveAiHosts.contains(where: { lowHost == $0 || lowHost.hasSuffix("." + $0) })
            if isSensitiveAi && c.channel != aiGroup && c.channel != "REJECT" {
                let key = "ai_off:\(lowHost):\(c.channel)"
                if seenAnomaly.insert(key).inserted {
                    anomalies.append(NetWatchAnomaly(
                        code: "ai_domain_off_channel",
                        severity: "high",
                        subject: c.host,
                        message: "高敏 AI 域名 \(c.host) 当前走了 \(c.channel)，未锁在 \(aiGroup)",
                        suggestion: "建议将该域名强制规则指向 \(aiGroup) 以防止出口 IP 漂移风控"
                    ))
                }
            }
        }

        var processes: [ProcessTrafficInfo] = []
        for (proc, b) in byProc {
            let topHosts = b.hostBytes.sorted { $0.value > $1.value }.prefix(4).map { $0.key }
            processes.append(ProcessTrafficInfo(
                process: proc,
                connCount: b.count,
                upBps: 0,
                downBps: 0,
                totalBytes: b.total,
                channels: Array(b.channels).sorted(),
                topHosts: topHosts
            ))
            if b.count > 80 {
                anomalies.append(NetWatchAnomaly(
                    code: "high_conn_churn",
                    severity: "warn",
                    subject: proc,
                    message: "进程 \(proc) 当前活跃连接高达 \(b.count) 条",
                    suggestion: "检查是否存在异常重试循环或大并发下载"
                ))
            }
        }

        if aiIpGuardEnabled && aiIpDriftDetected {
            anomalies.append(NetWatchAnomaly(
                code: "exit_ip_mismatch",
                severity: "high",
                subject: lockedAiExitIp,
                message: "AI 出口 IP 漂移锁已触发，当前出口偏离锁定 IP \(lockedAiExitIp)",
                suggestion: "请检查谷歌新加坡落地节点状态后在节点页重置锁定 IP"
            ))
        }

        processes.sort {
            if $0.totalBytes != $1.totalBytes { return $0.totalBytes > $1.totalBytes }
            return $0.connCount > $1.connCount
        }
        return (processes, anomalies)
    }

    public static func computeJitter(target: String, samples: [Int?]) -> JitterSummary {
        let valid = samples.compactMap { $0 }
        let total = max(1, samples.count)
        let lost = total - valid.count
        let lossPct = Int(Double(lost) * 100.0 / Double(total))
        guard !valid.isEmpty else {
            return JitterSummary(target: target, minMs: 0, avgMs: 0, maxMs: 0, jitterMs: 0, lossPct: 100)
        }
        let minV = valid.min() ?? 0
        let maxV = valid.max() ?? 0
        let avgV = valid.reduce(0, +) / valid.count
        var diffs = 0
        if valid.count > 1 {
            for i in 1..<valid.count { diffs += abs(valid[i] - valid[i - 1]) }
            diffs /= (valid.count - 1)
        }
        return JitterSummary(target: target, minMs: minV, avgMs: avgV, maxMs: maxV, jitterMs: diffs, lossPct: lossPct)
    }
}

// MARK: - Module B: Pure Local Zero-Leak Mobile Config Exporter (Shadowrocket / Stash)

public enum MobileSyncExporter {
    public static func export(settings: AppSettings, format: String) -> (content: String, filename: String) {
        let fmt = format.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if fmt == "stash" || fmt == "clash" || fmt == "yaml" {
            return (exportStashYaml(settings: settings), "CareyClash_Stash_Sync.yaml")
        }
        return (exportShadowrocketConf(settings: settings), "CareyClash_Shadowrocket_Sync.conf")
    }

    public static func exportShadowrocketConf(settings: AppSettings) -> String {
        var lines: [String] = [
            "# CareyClash v\(AppSettings.appVersion) Local Sync Profile for Shadowrocket (iOS)",
            "# Generated locally with ZERO subscription URLs, passwords, or tokens.",
            "",
            "[General]",
            "bypass-system = true",
            "skip-proxy = 192.168.0.0/16, 10.0.0.0/8, 172.16.0.0/12, 127.0.0.1, 100.64.0.0/10, localhost, *.local, *.lan, *.ts.net, *.tailscale.com, *.tailscale.io, *.t3coderelay.com, captive.apple.com",
            "bypass-tun = 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, fd7a:115c:a1e0::/48",
            "dns-server = https://doh.pub/dns-query, https://dns.alidns.com/dns-query",
            "fallback-dns-server = system",
            "ipv6 = false",
            "prefer-ipv6 = false",
            "icmp-auto-reply = true",
            "private-ip-answer = true",
            "dns-direct-fallback-proxy = true",
            "udp-policy-not-supported-behaviour = REJECT",
            "tun-excluded-routes = 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16",
            "",
            "[Proxy Group]",
            "CareyAI = select, policy-regex-filter=(?i)(新加坡|狮城|獅城|SG|Singapore|Google|谷歌|AI|落地), no-alert=0, hidden=0, include-all-proxies=1",
            "CareyDownload = fallback, policy-regex-filter=(?i)(香港|Hong|HK|日本|东京|大阪|JP|Japan|新加坡|狮城|SG|Singapore), url=http://cp.cloudflare.com/generate_204, interval=60, tolerance=0, no-alert=0, hidden=0, include-all-proxies=1",
            "",
            "[Rule]",
            "# 1. Anti-Disconnect Sovereignty (Tailscale + T3 Relay + LAN)",
            "IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
            "IP-CIDR,100.64.0.0/10,DIRECT,no-resolve",
            "IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
            "IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
            "IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
            "IP-CIDR6,fd7a:115c:a1e0::/48,DIRECT,no-resolve",
            "DOMAIN-SUFFIX,local,DIRECT",
            "DOMAIN-SUFFIX,lan,DIRECT",
            "DOMAIN-SUFFIX,ts.net,DIRECT",
            "DOMAIN-SUFFIX,tailscale.com,DIRECT",
            "DOMAIN-SUFFIX,tailscale.io,DIRECT",
            "DOMAIN-SUFFIX,t3coderelay.com,DIRECT",
            ""
        ]

        // 2. User custom rules & enabled agent rules
        let customLines = buildMobileRuleLines(settings: settings, aiTarget: "CareyAI", downloadTarget: "CareyDownload")
        if !customLines.isEmpty {
            lines.append("# 2. User & Agent Custom Rules")
            lines.append(contentsOf: customLines)
            lines.append("")
        }

        // 3. Privacy block
        if settings.modulePrivacyBlock {
            lines.append("# 3. Privacy & Telemetry Block")
            for d in ["adservice.google.com", "doubleclick.net", "googlesyndication.com", "telemetry.microsoft.com"] {
                lines.append("DOMAIN-SUFFIX,\(d),REJECT")
            }
            lines.append("")
        }

        // 4. Pure stateless downloads -> CareyDownload
        if settings.moduleVideoAirport {
            lines.append("# 4. Pure Stateless Downloads -> CareyDownload (HK/JP/SG)")
            lines.append("DOMAIN,www.cloudflare.com,CareyDownload")
            for d in ConfigBuilder.downloadHosts {
                lines.append("DOMAIN-SUFFIX,\(d),CareyDownload")
            }
            lines.append("")
        }

        // 5. AI Platforms -> CareyAI
        if settings.moduleAiGoogle {
            lines.append("# 5. AI Platforms & Anti-Fraud -> CareyAI (Fixed Google SG)")
            for d in ConfigBuilder.aiPlatformDomains {
                lines.append("DOMAIN-SUFFIX,\(d),CareyAI")
            }
            lines.append("")
        }

        // 6. China direct
        if settings.moduleCnDirect {
            lines.append("# 6. China Direct")
            for d in ConfigBuilder.chinaDirectDomains {
                lines.append("DOMAIN-SUFFIX,\(d),DIRECT")
            }
            lines.append("GEOIP,LAN,DIRECT")
            lines.append("GEOIP,CN,DIRECT")
            lines.append("")
        }

        lines.append("# 7. Default Final Policy")
        lines.append("FINAL,CareyAI")
        lines.append("")
        lines.append("[Host]")
        lines.append("localhost = 127.0.0.1")
        lines.append("")
        lines.append("[URL Rewrite]")
        lines.append("")
        lines.append("[MITM]")
        lines.append("enable = false")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    public static func exportStashYaml(settings: AppSettings) -> String {
        var lines: [String] = [
            "# CareyClash v\(AppSettings.appVersion) Local Sync Profile for Stash / Clash",
            "# Generated locally with ZERO subscription URLs, passwords, or tokens.",
            "mode: rule",
            "ipv6: false",
            "dns:",
            "  enable: true",
            "  enhanced-mode: fake-ip",
            "  fake-ip-filter:",
            "    - \"*.lan\"",
            "    - \"*.local\"",
            "    - \"+.ts.net\"",
            "    - \"+.tailscale.com\"",
            "    - \"+.tailscale.io\"",
            "    - \"*.t3coderelay.com\"",
            "    - \"+.t3coderelay.com\"",
            "rules:",
            "  - IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
            "  - IP-CIDR,100.64.0.0/10,DIRECT,no-resolve",
            "  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
            "  - IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
            "  - IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
            "  - IP-CIDR6,fd7a:115c:a1e0::/48,DIRECT,no-resolve",
            "  - DOMAIN-SUFFIX,local,DIRECT",
            "  - DOMAIN-SUFFIX,ts.net,DIRECT",
            "  - DOMAIN-SUFFIX,tailscale.com,DIRECT",
            "  - DOMAIN-SUFFIX,tailscale.io,DIRECT",
            "  - DOMAIN-SUFFIX,t3coderelay.com,DIRECT"
        ]

        for line in buildMobileRuleLines(settings: settings, aiTarget: "CareyAI", downloadTarget: "CareyDownload") {
            lines.append("  - \(line)")
        }
        if settings.moduleVideoAirport {
            lines.append("  - DOMAIN,www.cloudflare.com,CareyDownload")
            for d in ConfigBuilder.downloadHosts {
                lines.append("  - DOMAIN-SUFFIX,\(d),CareyDownload")
            }
        }
        if settings.moduleAiGoogle {
            for d in ConfigBuilder.aiPlatformDomains {
                lines.append("  - DOMAIN-SUFFIX,\(d),CareyAI")
            }
        }
        if settings.moduleCnDirect {
            for d in ConfigBuilder.chinaDirectDomains {
                lines.append("  - DOMAIN-SUFFIX,\(d),DIRECT")
            }
            lines.append("  - GEOIP,LAN,DIRECT,no-resolve")
            lines.append("  - GEOIP,CN,DIRECT")
        }
        lines.append("  - MATCH,CareyAI")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    private static func buildMobileRuleLines(settings: AppSettings, aiTarget: String, downloadTarget: String) -> [String] {
        var out: [String] = []
        for raw in settings.customRules {
            let r = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if r.isEmpty || r.hasPrefix("#") { continue }
            if r.uppercased().hasPrefix("PROCESS-NAME,") { continue } // iOS does not use desktop process rules
            let mapped = r
                .replacingOccurrences(of: "{PROXY}", with: downloadTarget)
                .replacingOccurrences(of: "{AI}", with: aiTarget)
                .replacingOccurrences(of: settings.primaryGroupName, with: downloadTarget)
                .replacingOccurrences(of: settings.aiGroupName, with: aiTarget)
            out.append(mapped)
        }
        for rule in settings.customAgentRules where rule.enabled {
            if rule.matchType.uppercased() == "PROCESS-NAME" { continue }
            out.append(rule.toMihomoRuleLine(primaryGroup: downloadTarget, aiGroup: aiTarget))
        }
        return out
    }
}

// MARK: - Module D: Cloudflare WARP (WireGuard + Optional MASQUE usque) Manager

public struct WarpCredentials: Codable, Equatable {
    public var deviceId: String = ""
    public var privateKey: String = ""
    public var publicKey: String = ""
    public var peerPublicKey: String = "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="
    public var ipv4: String = "172.16.0.2"
    public var ipv6: String = ""
    public var reserved: [Int] = [0, 0, 0]
    public var endpoint: String = "engage.cloudflareclient.com:2408"
    public var registeredAt: String = ""

    public init() {}

    public var isValid: Bool {
        !privateKey.isEmpty && !peerPublicKey.isEmpty && !ipv4.isEmpty && reserved.count == 3
    }

    public func redactedSummary() -> [String: Any] {
        return [
            "registered": isValid,
            "deviceId": deviceId.isEmpty ? "" : String(deviceId.prefix(8)) + "…",
            "ipv4": ipv4,
            "endpoint": endpoint,
            "reserved": reserved,
            "registeredAt": registeredAt
        ]
    }
}

public enum WarpCrypto {
    /// Generates a fresh RFC 7748 X25519 keypair (base64 encoded) using Apple CryptoKit.
    public static func generateKeyPair() -> (privateKeyBase64: String, publicKeyBase64: String) {
        let priv = Curve25519.KeyAgreement.PrivateKey()
        return (priv.rawRepresentation.base64EncodedString(), priv.publicKey.rawRepresentation.base64EncodedString())
    }

    /// Derives public key from raw 32-byte private key (for RFC 7748 unit test verification).
    public static func derivePublicKeyBase64(fromPrivateKeyRaw raw: Data) throws -> String {
        let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
        return priv.publicKey.rawRepresentation.base64EncodedString()
    }

    /// Decodes Cloudflare WARP `client_id` base64 string into the 3-byte `reserved` array required by WireGuard/Mihomo.
    public static func decodeReserved(clientIdBase64: String) -> [Int] {
        guard let data = Data(base64Encoded: clientIdBase64), data.count >= 3 else {
            return [0, 0, 0]
        }
        return [Int(data[0]), Int(data[1]), Int(data[2])]
    }

    /// Registers a free Cloudflare WARP device credential without requiring any account login.
    public static func registerFreeDevice(endpointOverride: String = "") throws -> WarpCredentials {
        let kp = generateKeyPair()
        let installId = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(22))
        let tos = AgentPermission.formatIsoDate(Date())
        let bodyObj: [String: Any] = [
            "key": kp.publicKeyBase64,
            "install_id": installId,
            "fcm_token": "\(installId):APA91b" + String(repeating: "a", count: 134),
            "tos": tos,
            "type": "Android",
            "locale": "en_US"
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: bodyObj)

        guard let url = URL(string: "https://api.cloudflareclient.com/v0a2158/reg") else {
            throw NSError(domain: "CareyWarp", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid WARP API URL"])
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.httpBody = bodyData
        req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("okhttp/3.12.1", forHTTPHeaderField: "User-Agent")
        req.setValue("2.0.0", forHTTPHeaderField: "CF-Client-Version")

        let sem = DispatchSemaphore(value: 0)
        var respData: Data?
        var respErr: Error?
        var httpCode = 0
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 20
        URLSession(configuration: cfg).dataTask(with: req) { data, resp, err in
            respData = data
            respErr = err
            httpCode = (resp as? HTTPURLResponse)?.statusCode ?? 0
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 20)

        if let err = respErr { throw err }
        guard httpCode >= 200 && httpCode < 300,
              let data = respData,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw NSError(domain: "CareyWarp", code: httpCode, userInfo: [NSLocalizedDescriptionKey: "WARP 注册接口返回 HTTP \(httpCode)"])
        }

        let config = root["config"] as? [String: Any] ?? [:]
        let clientId = config["client_id"] as? String ?? ""
        let iface = config["interface"] as? [String: Any] ?? [:]
        let addrs = iface["addresses"] as? [String: Any] ?? [:]
        let peers = config["peers"] as? [[String: Any]] ?? []
        let peer0 = peers.first ?? [:]
        let epObj = peer0["endpoint"] as? [String: Any] ?? [:]
        let defaultEp = (epObj["host"] as? String) ?? "engage.cloudflareclient.com:2408"

        var creds = WarpCredentials()
        creds.deviceId = (root["id"] as? String) ?? UUID().uuidString.lowercased()
        creds.privateKey = kp.privateKeyBase64
        creds.publicKey = kp.publicKeyBase64
        creds.peerPublicKey = (peer0["public_key"] as? String) ?? creds.peerPublicKey
        creds.ipv4 = ((addrs["v4"] as? String) ?? "172.16.0.2").split(separator: "/").first.map(String.init) ?? "172.16.0.2"
        creds.ipv6 = ((addrs["v6"] as? String) ?? "").split(separator: "/").first.map(String.init) ?? ""
        creds.reserved = decodeReserved(clientIdBase64: clientId)
        creds.endpoint = endpointOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultEp : endpointOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        creds.registeredAt = AgentPermission.formatIsoDate(Date())
        return creds
    }
}

public enum WarpCredentialsStore {
    public static func load() -> WarpCredentials? {
        let path = AppPaths.warpCredentialsPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let creds = try? JSONDecoder().decode(WarpCredentials.self, from: data),
              creds.isValid else {
            return nil
        }
        return creds
    }

    @discardableResult
    public static func save(_ creds: WarpCredentials) -> Bool {
        let path = AppPaths.warpCredentialsPath
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(creds) else { return false }
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        let written = data.withUnsafeBytes { ptr -> Int in
            guard let base = ptr.baseAddress else { return -1 }
            return write(fd, base, data.count)
        }
        fchmod(fd, 0o600)
        return written == data.count
    }

    public static func splitEndpoint(_ ep: String) -> (host: String, port: Int) {
        let clean = ep.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = clean.lastIndex(of: ":"), let port = Int(clean[clean.index(after: colon)...]), port > 0 && port <= 65535 {
            let host = String(clean[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            if !host.isEmpty { return (host, port) }
        }
        return ("engage.cloudflareclient.com", 2408)
    }

    /// Generates the Mihomo YAML proxy block for `CareyWarpEscape`.
    /// HARD INVARIANT: Caller must NEVER add `CareyWarpEscape` into `CareyAI`.
    public static func buildMihomoProxyYaml(settings: AppSettings, creds: WarpCredentials?) -> String? {
        guard settings.warpEmergencyEnabled else { return nil }
        let mode = settings.warpMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if mode == "masque" {
            return [
                "  - name: \"CareyWarpEscape\"",
                "    type: socks5",
                "    server: 127.0.0.1",
                "    port: 29094",
                "    udp: true"
            ].joined(separator: "\n")
        }
        guard let c = creds, c.isValid else { return nil }
        let ep = splitEndpoint(settings.warpEndpoint.isEmpty ? c.endpoint : settings.warpEndpoint)
        let resStr = "[\(c.reserved[0]), \(c.reserved[1]), \(c.reserved[2])]"
        return [
            "  - name: \"CareyWarpEscape\"",
            "    type: wireguard",
            "    server: \(ep.host)",
            "    port: \(ep.port)",
            "    ip: \(c.ipv4)",
            "    private-key: \"\(c.privateKey)\"",
            "    public-key: \"\(c.peerPublicKey)\"",
            "    reserved: \(resStr)",
            "    mtu: 1280",
            "    udp: true"
        ].joined(separator: "\n")
    }
}
