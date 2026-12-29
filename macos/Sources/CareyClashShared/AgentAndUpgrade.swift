import Foundation
import CryptoKit

// MARK: - Custom Agent Rules

public struct CustomAgentRule: Codable, Equatable, Identifiable {
    public var id: String
    public var matchType: String // DOMAIN, DOMAIN-SUFFIX, DOMAIN-KEYWORD, IP-CIDR, PROCESS-NAME
    public var value: String
    public var target: String    // DIRECT, CareyAI, DOWNLOAD, REJECT
    public var enabled: Bool
    public var note: String
    public var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id = "Id"
        case matchType = "MatchType"
        case value = "Value"
        case target = "Target"
        case enabled = "Enabled"
        case note = "Note"
        case createdAt = "CreatedAt"
    }

    public init(
        id: String = UUID().uuidString.lowercased(),
        matchType: String,
        value: String,
        target: String,
        enabled: Bool = true,
        note: String = "",
        createdAt: String = DateFormatting.nowUtcString()
    ) {
        self.id = id
        self.matchType = matchType.uppercased()
        self.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        self.target = target.trimmingCharacters(in: .whitespacesAndNewlines)
        self.enabled = enabled
        self.note = note
        self.createdAt = createdAt
    }

    public func toMihomoRuleLine(primaryGroup: String, aiGroup: String) -> String {
        let resolvedTarget: String
        switch target.uppercased() {
        case "DIRECT": resolvedTarget = "DIRECT"
        case "REJECT": resolvedTarget = "REJECT"
        case "DOWNLOAD", "{PROXY}": resolvedTarget = primaryGroup
        case "CAREYAI", "AI", "{AI}": resolvedTarget = aiGroup
        default: resolvedTarget = target
        }
        let mt = matchType.uppercased()
        if mt == "IP-CIDR" || mt == "IP-CIDR6" {
            return "\(mt),\(value),\(resolvedTarget),no-resolve"
        }
        return "\(mt),\(value),\(resolvedTarget)"
    }
}

// MARK: - Permission & Temporary Write Lease

public enum AgentPermission: String, Codable, CaseIterable {
    case readOnly = "read_only"
    case proxyControl = "proxy_control"
    case admin = "admin"

    public var rank: Int {
        switch self {
        case .readOnly: return 0
        case .proxyControl: return 1
        case .admin: return 2
        }
    }

    public var displayNameZh: String {
        switch self {
        case .readOnly: return "只读排障"
        case .proxyControl: return "日常托管"
        case .admin: return "管理员"
        }
    }

    public static func parse(_ raw: String) -> AgentPermission {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "proxy_control", "control": return .proxyControl
        case "admin": return .admin
        default: return .readOnly
        }
    }

    public static func effective(
        configured rawPermission: String,
        leaseExpiresAt: String,
        now: Date = Date()
    ) -> (effective: AgentPermission, leaseExpired: Bool) {
        let configured = parse(rawPermission)
        guard configured.rank > AgentPermission.readOnly.rank else {
            return (.readOnly, false)
        }
        let trimmed = leaseExpiresAt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (configured, false)
        }
        if let exp = parseIsoDate(trimmed) {
            if now > exp {
                return (.readOnly, true)
            }
            return (configured, false)
        }
        // Unparseable lease conservatively downgrades to read_only
        return (.readOnly, true)
    }

    public static func parseIsoDate(_ str: String) -> Date? {
        let fmt1 = ISO8601DateFormatter()
        fmt1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fmt1.date(from: str) { return d }
        let fmt2 = ISO8601DateFormatter()
        fmt2.formatOptions = [.withInternetDateTime]
        if let d = fmt2.date(from: str) { return d }
        return DateFormatting.parseUtc(str)
    }

    public static func formatIsoDate(_ date: Date) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt.string(from: date)
    }
}

// MARK: - Sovereignty Guard

public enum SovereigntyRuleGuard {
    public static let allowedMatchTypes: Set<String> = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "IP-CIDR", "IP-CIDR6", "PROCESS-NAME"
    ]

    public static let allowedTargets: Set<String> = [
        "DIRECT", "CAREYAI", "DOWNLOAD", "REJECT"
    ]

    private static let protectedKeywords = [
        "tailscale", "ts.net", "t3coderelay.com", "localhost", "local"
    ]

    private static let protectedCidrs = [
        "100.64.", "127.", "192.168.", "10.", "172.16.", "172.17.", "172.18.",
        "172.19.", "172.2", "172.30.", "172.31.", "fd7a:115c:a1e0", "::1"
    ]

    public static func validateRule(matchType: String, value: String, target: String) -> (code: String, message: String)? {
        let mt = matchType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let val = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let tgt = target.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard allowedMatchTypes.contains(mt) else {
            return ("invalid_argument", "不支持的匹配类型：\(matchType)")
        }
        guard !val.isEmpty, val.count <= 256, !val.contains("\n"), !val.contains("\r"), !val.contains(",") else {
            return ("invalid_argument", "规则值无效或包含非法字符")
        }
        guard allowedTargets.contains(tgt) else {
            return ("invalid_argument", "不支持的目标出站：\(target)（仅支持 DIRECT / CareyAI / DOWNLOAD / REJECT）")
        }

        let low = val.lowercased()
        let isProtected = protectedKeywords.contains(where: { low == $0 || low.hasSuffix("." + $0) || low.contains($0) }) ||
            protectedCidrs.contains(where: { low.hasPrefix($0) }) ||
            low == "tailscaled"
        if isProtected && tgt != "DIRECT" {
            return ("sovereignty_protected", "受主权保护的内网/Tailscale/T3 中继目标禁止设置为非 DIRECT：\(val)")
        }
        return nil
    }
}

// MARK: - Landmark City Skyline Classifier

public enum SkylineRegion: String, Codable, CaseIterable, Sendable {
    case sg = "SG"
    case jp = "JP"
    case hk = "HK"
    case tw = "TW"
    case us = "US"
    case gb = "GB"
    case de = "DE"
    case kr = "KR"
    case direct = "DIRECT"

    public var cityLabelZh: String {
        switch self {
        case .sg: return "新加坡 · 滨海湾"
        case .jp: return "日本 · 东京天际线"
        case .hk: return "香港 · 维多利亚港"
        case .tw: return "台湾 · 台北 101"
        case .us: return "美国 · 金门与曼哈顿"
        case .gb: return "英国 · 伦敦泰晤士"
        case .de: return "德国 · 柏林欧洲塔"
        case .kr: return "韩国 · 首尔南山"
        case .direct: return "直连 · 静谧地平线"
        }
    }

    public var cityLabelEn: String {
        switch self {
        case .sg: return "Singapore · Marina Bay"
        case .jp: return "Japan · Tokyo Skyline"
        case .hk: return "Hong Kong · Victoria Harbour"
        case .tw: return "Taiwan · Taipei 101"
        case .us: return "United States · Golden Gate"
        case .gb: return "United Kingdom · London"
        case .de: return "Germany · Berlin"
        case .kr: return "South Korea · Seoul"
        case .direct: return "Direct · Horizon"
        }
    }

    public static func classify(nodeName: String, connected: Bool = true) -> SkylineRegion {
        guard connected else { return .direct }
        let raw = nodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return .direct }
        let upper = raw.uppercased()
        if upper == "DIRECT" || upper == "REJECT" { return .direct }

        if raw.contains("🇸🇬") || raw.contains("新加坡") || raw.contains("狮城") || upper.contains("SINGAPORE") || matchesCode(upper, "SG") {
            return .sg
        }
        if raw.contains("🇯🇵") || raw.contains("日本") || raw.contains("东京") || raw.contains("大阪") || upper.contains("JAPAN") || upper.contains("TOKYO") || upper.contains("OSAKA") || matchesCode(upper, "JP") {
            return .jp
        }
        if raw.contains("🇭🇰") || raw.contains("香港") || upper.contains("HONGKONG") || upper.contains("HONG KONG") || matchesCode(upper, "HK") {
            return .hk
        }
        if raw.contains("🇹🇼") || raw.contains("台湾") || raw.contains("臺灣") || raw.contains("台北") || upper.contains("TAIWAN") || upper.contains("TAIPEI") || matchesCode(upper, "TW") {
            return .tw
        }
        if raw.contains("🇺🇸") || raw.contains("美国") || raw.contains("美國") || raw.contains("洛杉矶") || raw.contains("圣何塞") || raw.contains("纽约") || raw.contains("硅谷") || upper.contains("USA") || upper.contains("UNITED STATES") || upper.contains("SILICON") || upper.contains("SAN JOSE") || upper.contains("LOS ANGELES") || matchesCode(upper, "US") {
            return .us
        }
        if raw.contains("🇬🇧") || raw.contains("英国") || raw.contains("伦敦") || upper.contains("LONDON") || upper.contains("UNITED KINGDOM") || matchesCode(upper, "UK") || matchesCode(upper, "GB") {
            return .gb
        }
        if raw.contains("🇩🇪") || raw.contains("德国") || raw.contains("法兰克福") || raw.contains("欧洲") || upper.contains("GERMANY") || upper.contains("FRANKFURT") || upper.contains("EUROPE") || matchesCode(upper, "DE") || matchesCode(upper, "EU") {
            return .de
        }
        if raw.contains("🇰🇷") || raw.contains("韩国") || raw.contains("首尔") || upper.contains("KOREA") || upper.contains("SEOUL") || matchesCode(upper, "KR") {
            return .kr
        }
        return .direct
    }

    private static func matchesCode(_ upper: String, _ code: String) -> Bool {
        let pattern = "(^|[^A-Z])\(code)([^A-Z]|$)"
        return upper.range(of: pattern, options: .regularExpression) != nil
    }
}

// MARK: - Upgrade Handoff (Zero-Downtime Seamless Upgrade)

public struct UpgradeHandoff: Codable, Equatable {
    public var version: String
    public var createdAtUtc: String
    public var ttlSec: Int
    public var preserveCore: Bool
    public var mihomoPid: Int32
    public var mihomoSha256: String
    public var controllerPort: Int
    public var tunActive: Bool
    public var systemProxyActive: Bool
    public var activeAiNode: String
    public var activeDownloadNode: String
    public var activeRelayNode: String

    public init(
        version: String = AppSettings.appVersion,
        createdAtUtc: String = AgentPermission.formatIsoDate(Date()),
        ttlSec: Int = 120,
        preserveCore: Bool = true,
        mihomoPid: Int32 = 0,
        mihomoSha256: String = "",
        controllerPort: Int = 29090,
        tunActive: Bool = true,
        systemProxyActive: Bool = false,
        activeAiNode: String = "",
        activeDownloadNode: String = "",
        activeRelayNode: String = ""
    ) {
        self.version = version
        self.createdAtUtc = createdAtUtc
        self.ttlSec = ttlSec
        self.preserveCore = preserveCore
        self.mihomoPid = mihomoPid
        self.mihomoSha256 = mihomoSha256
        self.controllerPort = controllerPort
        self.tunActive = tunActive
        self.systemProxyActive = systemProxyActive
        self.activeAiNode = activeAiNode
        self.activeDownloadNode = activeDownloadNode
        self.activeRelayNode = activeRelayNode
    }

    public func isFresh(now: Date = Date()) -> Bool {
        guard preserveCore, ttlSec > 0, let created = AgentPermission.parseIsoDate(createdAtUtc) else {
            return false
        }
        let age = now.timeIntervalSince(created)
        return age >= -15 && age <= Double(ttlSec)
    }

    public static func load(from path: String = AppPaths.upgradeHandoffPath) -> UpgradeHandoff? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return try? JSONDecoder().decode(UpgradeHandoff.self, from: data)
    }

    @discardableResult
    public func save(to path: String = AppPaths.upgradeHandoffPath) -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return false }
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public static func clear(at path: String = AppPaths.upgradeHandoffPath) {
        try? FileManager.default.removeItem(atPath: path)
    }
}

// MARK: - Crypto & Redaction Helpers

public enum CareyCrypto {
    public static func sha256File(_ path: String) -> String {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return "" }
        return sha256Data(data)
    }

    public static func sha256Data(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum AgentRedactor {
    private static let sensitiveKeys: Set<String> = [
        "subscriptionurl", "googlelandingsuburl", "controllersecret", "password",
        "secret", "token", "bearertoken", "uuid", "privatekey", "authorization",
        "customsinglenodes", "rawconfigpath"
    ]

    public static func redact(_ text: String) -> String {
        var out = text
        let patterns: [(String, String)] = [
            (#"(?i)Bearer\s+[A-Za-z0-9._\-]{8,}"#, "Bearer [REDACTED]"),
            (#"(?i)(token|key|secret|password|auth|uuid)=([^&\s"']+)"#, "$1=[REDACTED]"),
            (#"(?i)https?://[^\s"'<>]*(?:subscribe|/sub/|token=|key=|auth=)[^\s"'<>]*"#, "[REDACTED_SUBSCRIPTION_URL]"),
            (#"(?i)(trojan|vmess|vless|ss|ssr|hysteria2?|tuic)://[^\s"'<>]+"#, "$1://[REDACTED_NODE_URI]")
        ]
        for (pat, rep) in patterns {
            if let rx = try? NSRegularExpression(pattern: pat) {
                let range = NSRange(out.startIndex..., in: out)
                out = rx.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: rep)
            }
        }
        return out
    }

    public static func redactObject(_ obj: Any) -> Any {
        if let s = obj as? String {
            return redact(s)
        }
        if let arr = obj as? [Any] {
            return arr.map { redactObject($0) }
        }
        if let dict = obj as? [String: Any] {
            var res: [String: Any] = [:]
            for (k, v) in dict {
                if sensitiveKeys.contains(k.lowercased()) {
                    res[k] = "[REDACTED]"
                } else {
                    res[k] = redactObject(v)
                }
            }
            return res
        }
        return obj
    }
}

// MARK: - Snapshots & Audit Trail

public struct AgentSnapshot: Codable, Identifiable, Equatable {
    public var id: String
    public var createdAtUtc: String
    public var reason: String
    public var requiresAdmin: Bool
    public var settingsJson: String

    public init(id: String, createdAtUtc: String, reason: String, requiresAdmin: Bool, settingsJson: String) {
        self.id = id
        self.createdAtUtc = createdAtUtc
        self.reason = reason
        self.requiresAdmin = requiresAdmin
        self.settingsJson = settingsJson
    }
}

public struct AgentAuditEntry: Codable, Identifiable, Equatable {
    public var id: String
    public var timestampUtc: String
    public var channel: String
    public var tool: String
    public var action: String
    public var dryRun: Bool
    public var ok: Bool
    public var summary: String
    public var snapshotId: String
    public var errorCode: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        timestampUtc: String = DateFormatting.nowUtcString(),
        channel: String,
        tool: String,
        action: String,
        dryRun: Bool,
        ok: Bool,
        summary: String,
        snapshotId: String = "",
        errorCode: String = ""
    ) {
        self.id = id
        self.timestampUtc = timestampUtc
        self.channel = channel
        self.tool = tool
        self.action = action
        self.dryRun = dryRun
        self.ok = ok
        self.summary = AgentRedactor.redact(summary)
        self.snapshotId = snapshotId
        self.errorCode = errorCode
    }
}

public enum SnapshotStore {
    public static let maxSnapshots = 20

    public static func create(settings: AppSettings, reason: String, requiresAdmin: Bool = false) -> AgentSnapshot? {
        let dir = AppPaths.snapshotsDir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let settingsData = try? enc.encode(settings),
              let settingsJson = String(data: settingsData, encoding: .utf8) else { return nil }
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        let shortId = String(UUID().uuidString.prefix(6)).lowercased()
        let id = "snap-\(stamp)-\(shortId)"
        let snap = AgentSnapshot(
            id: id,
            createdAtUtc: DateFormatting.nowUtcString(),
            reason: AgentRedactor.redact(reason),
            requiresAdmin: requiresAdmin,
            settingsJson: settingsJson
        )
        let path = (dir as NSString).appendingPathComponent("\(id).json")
        guard let snapData = try? enc.encode(snap) else { return nil }
        do {
            try snapData.write(to: URL(fileURLWithPath: path), options: .atomic)
            prune()
            return snap
        } catch {
            return nil
        }
    }

    public static func list(limit: Int = 20) -> [AgentSnapshot] {
        let dir = AppPaths.snapshotsDir
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        let files = names.filter { $0.hasSuffix(".json") }.sorted(by: >)
        var out: [AgentSnapshot] = []
        for f in files.prefix(max(1, min(limit, maxSnapshots))) {
            let p = (dir as NSString).appendingPathComponent(f)
            if let data = try? Data(contentsOf: URL(fileURLWithPath: p)),
               let snap = try? JSONDecoder().decode(AgentSnapshot.self, from: data) {
                out.append(snap)
            }
        }
        return out
    }

    public static func load(id: String) -> AgentSnapshot? {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !safe.isEmpty, safe == id else { return nil }
        let p = (AppPaths.snapshotsDir as NSString).appendingPathComponent("\(safe).json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: p)) else { return nil }
        return try? JSONDecoder().decode(AgentSnapshot.self, from: data)
    }

    public static func prune() {
        let dir = AppPaths.snapshotsDir
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        let files = names.filter { $0.hasSuffix(".json") }.sorted(by: >)
        if files.count > maxSnapshots {
            for old in files.dropFirst(maxSnapshots) {
                try? FileManager.default.removeItem(atPath: (dir as NSString).appendingPathComponent(old))
            }
        }
    }
}

public enum AuditStore {
    private static let lock = NSLock()

    public static func append(_ entry: AgentAuditEntry) {
        lock.lock(); defer { lock.unlock() }
        let path = AppPaths.agentAuditPath
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entry),
              var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if FileManager.default.fileExists(atPath: path),
           let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            if let d = line.data(using: .utf8) { fh.write(d) }
            try? fh.close()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    public static func list(limit: Int = 30) -> [AgentAuditEntry] {
        lock.lock(); defer { lock.unlock() }
        guard let txt = try? String(contentsOfFile: AppPaths.agentAuditPath, encoding: .utf8) else { return [] }
        let lines = txt.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var out: [AgentAuditEntry] = []
        for line in lines.reversed().prefix(max(1, min(limit, 200))) {
            if let d = line.data(using: .utf8),
               let e = try? JSONDecoder().decode(AgentAuditEntry.self, from: d) {
                out.append(e)
            }
        }
        return out
    }
}

// MARK: - Route Explainer

public enum RouteExplainer {
    public static func explain(
        host: String,
        ip: String,
        port: Int,
        process: String,
        settings: AppSettings,
        activeRules: [[String: Any]],
        activeAiNode: String,
        activeDownloadNode: String
    ) -> [String: Any] {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanIp = ip.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanProc = process.trimmingCharacters(in: .whitespacesAndNewlines)
        let aiGroup = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        let dlGroup = settings.primaryGroupName.isEmpty ? "CareyProxy" : settings.primaryGroupName
        var warnings: [String] = []

        func resolveNode(_ outbound: String) -> String {
            if outbound == "DIRECT" || outbound == "REJECT" { return outbound }
            if outbound == aiGroup { return activeAiNode.isEmpty ? aiGroup : activeAiNode }
            if outbound == dlGroup { return activeDownloadNode.isEmpty ? dlGroup : activeDownloadNode }
            return outbound
        }

        // Mode override
        let mode = settings.mode.lowercased()
        if mode == "direct" {
            return [
                "matchedRule": "MODE,DIRECT",
                "source": "mode",
                "outbound": "DIRECT",
                "resolvedNode": "DIRECT",
                "warnings": warnings
            ]
        }
        if mode == "global" {
            return [
                "matchedRule": "MODE,GLOBAL",
                "source": "mode",
                "outbound": aiGroup,
                "resolvedNode": resolveNode(aiGroup),
                "warnings": warnings
            ]
        }

        // 1. Sovereignty DIRECT rules (highest priority)
        if cleanIp.hasPrefix("127.") || cleanIp.hasPrefix("100.64.") || cleanIp.hasPrefix("10.") || cleanIp.hasPrefix("192.168.") || cleanIp.hasPrefix("fd7a:115c:a1e0:") {
            return ["matchedRule": "IP-CIDR,SOVEREIGNTY_LAN_TAILSCALE,DIRECT", "source": "sovereignty", "outbound": "DIRECT", "resolvedNode": "DIRECT", "warnings": warnings]
        }
        if cleanHost == "localhost" || cleanHost.hasSuffix(".local") || cleanHost.hasSuffix(".ts.net") || cleanHost == "ts.net" || cleanHost == "t3coderelay.com" || cleanHost.hasSuffix(".t3coderelay.com") || cleanHost == "tailscale.com" || cleanHost.hasSuffix(".tailscale.com") || cleanHost == "tailscale.io" || cleanHost.hasSuffix(".tailscale.io") {
            return ["matchedRule": "DOMAIN-SUFFIX,SOVEREIGNTY_TAILSCALE_T3,DIRECT", "source": "sovereignty", "outbound": "DIRECT", "resolvedNode": "DIRECT", "warnings": warnings]
        }
        if cleanProc.caseInsensitiveCompare("Tailscale") == .orderedSame || cleanProc.caseInsensitiveCompare("tailscaled") == .orderedSame {
            return ["matchedRule": "PROCESS-NAME,\(cleanProc),DIRECT", "source": "sovereignty", "outbound": "DIRECT", "resolvedNode": "DIRECT", "warnings": warnings]
        }

        // 2. Custom agent rules
        for rule in settings.customAgentRules where rule.enabled {
            if ruleMatches(type: rule.matchType, value: rule.value, host: cleanHost, ip: cleanIp, process: cleanProc) {
                let line = rule.toMihomoRuleLine(primaryGroup: dlGroup, aiGroup: aiGroup)
                let out = line.split(separator: ",").dropFirst(2).first.map(String.init) ?? rule.target
                return ["matchedRule": line, "source": "custom_agent_rule", "ruleId": rule.id, "outbound": out, "resolvedNode": resolveNode(out), "warnings": warnings]
            }
        }

        // 3. Active Mihomo rules (when available)
        for item in activeRules {
            let rType = (item["type"] as? String ?? "").uppercased()
            let payload = item["payload"] as? String ?? ""
            let proxy = item["proxy"] as? String ?? ""
            if rType == "MATCH" { continue }
            let normalizedType: String
            switch rType {
            case "DOMAIN": normalizedType = "DOMAIN"
            case "DOMAINSUFFIX", "DOMAIN-SUFFIX": normalizedType = "DOMAIN-SUFFIX"
            case "DOMAINKEYWORD", "DOMAIN-KEYWORD": normalizedType = "DOMAIN-KEYWORD"
            case "IPCIDR", "IP-CIDR": normalizedType = "IP-CIDR"
            case "PROCESSNAME", "PROCESS-NAME": normalizedType = "PROCESS-NAME"
            default: normalizedType = rType
            }
            if ruleMatches(type: normalizedType, value: payload, host: cleanHost, ip: cleanIp, process: cleanProc) {
                return ["matchedRule": "\(normalizedType),\(payload),\(proxy)", "source": "mihomo_active", "outbound": proxy, "resolvedNode": resolveNode(proxy), "warnings": warnings]
            }
        }

        // 4. Built-in CareyClash rules fallback (works even offline)
        if settings.moduleVideoAirport && ConfigBuilder.downloadHosts.contains(where: { cleanHost == $0 || cleanHost.hasSuffix("." + $0) }) {
            return ["matchedRule": "DOMAIN-SUFFIX,\(cleanHost),\(dlGroup)", "source": "builtin_download", "outbound": dlGroup, "resolvedNode": resolveNode(dlGroup), "warnings": warnings]
        }
        if settings.moduleCnDirect && (cleanHost.hasSuffix(".cn") || ["baidu.com", "qq.com", "weixin.qq.com", "taobao.com", "jd.com", "bilibili.com", "douyin.com", "feishu.cn", "dingtalk.com", "aliyun.com", "zhihu.com"].contains(where: { cleanHost == $0 || cleanHost.hasSuffix("." + $0) })) {
            return ["matchedRule": "DOMAIN-SUFFIX,CN_DIRECT,DIRECT", "source": "builtin_cn_direct", "outbound": "DIRECT", "resolvedNode": "DIRECT", "warnings": warnings]
        }
        if activeRules.isEmpty {
            warnings.append("Mihomo 运行态规则未在线，结果基于静态策略推导（GeoIP/规则集可能影响最终结果）。")
        }
        return [
            "matchedRule": "MATCH,\(aiGroup)",
            "source": "default_match",
            "outbound": aiGroup,
            "resolvedNode": resolveNode(aiGroup),
            "warnings": warnings
        ]
    }

    private static func ruleMatches(type: String, value: String, host: String, ip: String, process: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !v.isEmpty else { return false }
        switch type.uppercased() {
        case "DOMAIN":
            return !host.isEmpty && host == v
        case "DOMAIN-SUFFIX":
            return !host.isEmpty && (host == v || host.hasSuffix("." + v))
        case "DOMAIN-KEYWORD":
            return !host.isEmpty && host.contains(v)
        case "IP-CIDR", "IP-CIDR6":
            guard !ip.isEmpty else { return false }
            let prefix = v.split(separator: "/").first.map(String.init) ?? v
            if ip == prefix { return true }
            let octets = prefix.split(separator: ".")
            if octets.count == 4 && v.hasSuffix("/24") {
                return ip.hasPrefix(octets.prefix(3).joined(separator: ".") + ".")
            }
            if octets.count == 4 && v.hasSuffix("/16") {
                return ip.hasPrefix(octets.prefix(2).joined(separator: ".") + ".")
            }
            if octets.count == 4 && v.hasSuffix("/8") {
                return ip.hasPrefix(octets[0] + ".")
            }
            return false
        case "PROCESS-NAME":
            return !process.isEmpty && process.lowercased() == v
        default:
            return false
        }
    }
}

// MARK: - Skill & MCP Config Generator

public enum AgentSkillTemplate {
    public static func mcpConfigJson(cliPath: String = "/usr/local/bin/careyclash-cli") -> String {
        return """
        {
          "mcpServers": {
            "careyclash": {
              "command": "\(cliPath)",
              "args": ["mcp"]
            }
          }
        }
        """
    }

    public static func renderSkillMarkdown(cliPath: String = "/usr/local/bin/careyclash-cli") -> String {
        return """
        ---
        name: careyclash
        description: Diagnose routing, inspect nodes, manage custom rules, and trigger self-healing in CareyClash via native CLI / MCP with dry-run previews and snapshot rollback.
        ---

        # CareyClash v\(AppSettings.appVersion) AI Agent Control

        CareyClash exposes a native `careyclash-cli` and MCP server (`stdio` and optional Tailscale Streamable HTTP on port `29093`) with 7 tools:
        - `careyclash_status`, `careyclash_nodes`, `careyclash_routing` (incl. `rule-reorder`), `careyclash_diagnostics` (incl. `netwatch-snapshot`, `ai-health`, `full-diagnose`, `traceroute`, `close-conn`), `careyclash_control` (incl. `confirm-config`, `rollback-pending`), `careyclash_audit`, `careyclash_warp` (emergency escape only, NEVER touches `CareyAI`).

        ## Safety Workflow
        1. Always start with `careyclash_status`, `careyclash_diagnostics` (`netwatch-snapshot` / `ai-health` / `full-diagnose`), or `careyclash_routing` (`explain`) before modifying anything.
        2. Before any mutating call (`rule-add`, `rule-reorder`, `select-download`, `mode-set`, `warp.enable`, `rollback-apply`), run with `"dryRun": true` first and inspect `warnings` and `diffSummary`.
        3. Record the returned `snapshotId` after writes. If anything looks wrong, roll back via `careyclash_audit` (`action: "rollback-apply"`).
        4. Never attempt to bypass the `CareyAI` fixed exit lock (`ai_node_locked`) or Tailscale/LAN sovereignty direct rules (`sovereignty_protected`).

        ## MCP Registration
        ```json
        \(mcpConfigJson(cliPath: cliPath))
        ```

        ## CLI Quick Reference
        ```bash
        \(cliPath) status --json
        \(cliPath) diag netwatch --json
        \(cliPath) diag ai-check --json
        \(cliPath) diag diagnose --json
        \(cliPath) mobile export --format shadowrocket --json
        \(cliPath) warp status --json
        \(cliPath) route explain --host example.com --port 443 --json
        \(cliPath) rule add --type DOMAIN-SUFFIX --value example.com --target DIRECT --dry-run --json
        \(cliPath) audit list --limit 10 --json
        \(cliPath) rollback list --json
        ```
        """
    }
}
