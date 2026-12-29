import Foundation

public struct AppSettings: Codable, Equatable {
    public static let appVersion = "1.06"
    public static let editionTag = "公开版"
    public static let isPrivateEdition = false
    public static let defaultBuiltInSubUrl = ""
    public static let defaultGoogleSubUrl = ""

    public var subscriptionUrl: String = defaultBuiltInSubUrl
    public var subscriptionName: String = "AI + 下载双代理通道"
    public var googleLandingSubUrl: String = defaultGoogleSubUrl
    public var enableAiChainRelay: Bool = true
    public var aiGroupName: String = "CareyAI"
    public var defaultAiNode: String = ""
    public var defaultDownloadNode: String = ""
    public var privateProfileEnabled: Bool = false
    public var versionLabel: String {
        "v\(Self.appVersion) · \(Self.isPrivateEdition || privateProfileEnabled ? "私有配置" : "公开版")"
    }

    public mutating func setDefaultNode(_ name: String, ai: Bool) {
        if ai {
            defaultAiNode = name
            aiSelectedNode = name
        } else {
            defaultDownloadNode = name
            defaultTaiwanNode = name
            lastSelectedNode = name
        }
    }

    public var aiSelectedNode: String = ""
    public var usQuotaExhaustedMonth: String = ""
    public var rawConfigPath: String = ""
    public var runtimeConfigPath: String = ""
    public var mode: String = "rule"
    public var tunEnabled: Bool = true
    public var strictRoute: Bool = true
    public var disableSystemProxy: Bool = true
    public var autoHealEnabled: Bool = true
    public var blockQuic: Bool = true
    public var autoStartEnabled: Bool = true
    public var allowLan: Bool = false
    public var lockTaiwanDefault: Bool = false
    public var enableHabitLearning: Bool = true

    // Shadowrocket-inspired features
    public var onDemandWifiDirect: Bool = false
    public var trustedWifiSsids: String = ""
    public var testTargetMode: String = "cloudflare"
    public var moduleAiGoogle: Bool = true
    public var moduleVideoAirport: Bool = true
    public var moduleCnDirect: Bool = true
    public var modulePrivacyBlock: Bool = false

    // v1.01 UI & Personalization
    public var language: String = "en-US"
    public var themeMode: String = "glass"
    public var autoUpdateEnabled: Bool = true
    public var gitHubRepo: String = "xg2008/CareyClash"
    public var nodePriorityOrder: String = "HK,JP,SG,TW,US,GB,DE,KR"

    // v1.03 Zero-Leak & 7x24 Hardening + Sovereignty Priority
    public var enableHighAvailRelay: Bool = true
    public var killSwitchEnabled: Bool = false
    public var aiIpGuardEnabled: Bool = false
    public var lockedAiExitIp: String = ""
    public var macMiniServerMode: Bool = false
    public var sovereigntyGuardEnabled: Bool = true

    public var mixedPort: Int = 27890
    public var controllerPort: Int = 29090
    public var servicePort: Int = 29091
    public var controllerSecret: String = "careyclash-local-secret"
    public var primaryGroupName: String = "CareyProxy"
    public var defaultTaiwanNode: String = ""
    public var lastSelectedNode: String = ""
    public var lastUpdatedUtc: String = ""
    public var lastWeeklySuggestionUtc: String = ""
    public var customSingleNodes: [String] = []
    public var customRules: [String] = []

    // v1.05 AI Agent Control (CLI / Local stdio MCP / Tailscale Remote HTTP MCP) & City Skyline
    public var agentLocalEnabled: Bool = false
    public var agentLocalPermission: String = "read_only"
    public var agentLocalLeaseExpiresAt: String = ""
    public var agentRemoteEnabled: Bool = false
    public var agentRemotePermission: String = "read_only"
    public var agentRemoteLeaseExpiresAt: String = ""
    public var agentAllowAiNodeChange: Bool = false
    public var agentAutoRollbackSec: Int = 10
    public var showCitySkyline: Bool = true
    public var customAgentRules: [CustomAgentRule] = []

    // v1.06 Cloudflare WARP Emergency Escape Hatch (default OFF, NEVER touches CareyAI!)
    public var warpEmergencyEnabled: Bool = false
    public var warpMode: String = "wireguard" // "wireguard" | "masque"
    public var warpEndpoint: String = "engage.cloudflareclient.com:2408"

    public init() {}

    // Support decoding BOTH Windows PascalCase (.careybackup cross-platform import!) and camelCase JSON
    enum CodingKeys: String, CodingKey {
        case subscriptionUrl = "SubscriptionUrl"
        case subscriptionName = "SubscriptionName"
        case googleLandingSubUrl = "GoogleLandingSubUrl"
        case enableAiChainRelay = "EnableAiChainRelay"
        case aiGroupName = "AiGroupName"
        case defaultAiNode = "DefaultAiNode"
        case defaultDownloadNode = "DefaultDownloadNode"
        case privateProfileEnabled = "PrivateProfileEnabled"
        case aiSelectedNode = "AiSelectedNode"
        case usQuotaExhaustedMonth = "UsQuotaExhaustedMonth"
        case rawConfigPath = "RawConfigPath"
        case runtimeConfigPath = "RuntimeConfigPath"
        case mode = "Mode"
        case tunEnabled = "TunEnabled"
        case strictRoute = "StrictRoute"
        case disableSystemProxy = "DisableSystemProxy"
        case autoHealEnabled = "AutoHealEnabled"
        case blockQuic = "BlockQuic"
        case autoStartEnabled = "AutoStartEnabled"
        case allowLan = "AllowLan"
        case lockTaiwanDefault = "LockTaiwanDefault"
        case enableHabitLearning = "EnableHabitLearning"
        case onDemandWifiDirect = "OnDemandWifiDirect"
        case trustedWifiSsids = "TrustedWifiSsids"
        case testTargetMode = "TestTargetMode"
        case moduleAiGoogle = "ModuleAiGoogle"
        case moduleVideoAirport = "ModuleVideoAirport"
        case moduleCnDirect = "ModuleCnDirect"
        case modulePrivacyBlock = "ModulePrivacyBlock"
        case language = "Language"
        case themeMode = "ThemeMode"
        case autoUpdateEnabled = "AutoUpdateEnabled"
        case gitHubRepo = "GitHubRepo"
        case nodePriorityOrder = "NodePriorityOrder"
        case enableHighAvailRelay = "EnableHighAvailRelay"
        case killSwitchEnabled = "KillSwitchEnabled"
        case aiIpGuardEnabled = "AiIpGuardEnabled"
        case lockedAiExitIp = "LockedAiExitIp"
        case macMiniServerMode = "MacMiniServerMode"
        case sovereigntyGuardEnabled = "SovereigntyGuardEnabled"
        case mixedPort = "MixedPort"
        case controllerPort = "ControllerPort"
        case servicePort = "ServicePort"
        case controllerSecret = "ControllerSecret"
        case primaryGroupName = "PrimaryGroupName"
        case defaultTaiwanNode = "DefaultTaiwanNode"
        case lastSelectedNode = "LastSelectedNode"
        case lastUpdatedUtc = "LastUpdatedUtc"
        case lastWeeklySuggestionUtc = "LastWeeklySuggestionUtc"
        case customSingleNodes = "CustomSingleNodes"
        case customRules = "CustomRules"
        case agentLocalEnabled = "AgentLocalEnabled"
        case agentLocalPermission = "AgentLocalPermission"
        case agentLocalLeaseExpiresAt = "AgentLocalLeaseExpiresAt"
        case agentRemoteEnabled = "AgentRemoteEnabled"
        case agentRemotePermission = "AgentRemotePermission"
        case agentRemoteLeaseExpiresAt = "AgentRemoteLeaseExpiresAt"
        case agentAllowAiNodeChange = "AgentAllowAiNodeChange"
        case agentAutoRollbackSec = "AgentAutoRollbackSec"
        case showCitySkyline = "ShowCitySkyline"
        case customAgentRules = "CustomAgentRules"
        case warpEmergencyEnabled = "WarpEmergencyEnabled"
        case warpMode = "WarpMode"
        case warpEndpoint = "WarpEndpoint"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        subscriptionUrl = (try? c.decodeIfPresent(String.self, forKey: .subscriptionUrl)) ?? d.subscriptionUrl
        subscriptionName = (try? c.decodeIfPresent(String.self, forKey: .subscriptionName)) ?? d.subscriptionName
        googleLandingSubUrl = (try? c.decodeIfPresent(String.self, forKey: .googleLandingSubUrl)) ?? d.googleLandingSubUrl
        enableAiChainRelay = (try? c.decodeIfPresent(Bool.self, forKey: .enableAiChainRelay)) ?? d.enableAiChainRelay
        aiGroupName = (try? c.decodeIfPresent(String.self, forKey: .aiGroupName)) ?? d.aiGroupName
        aiSelectedNode = (try? c.decodeIfPresent(String.self, forKey: .aiSelectedNode)) ?? d.aiSelectedNode
        usQuotaExhaustedMonth = (try? c.decodeIfPresent(String.self, forKey: .usQuotaExhaustedMonth)) ?? d.usQuotaExhaustedMonth
        rawConfigPath = (try? c.decodeIfPresent(String.self, forKey: .rawConfigPath)) ?? d.rawConfigPath
        runtimeConfigPath = (try? c.decodeIfPresent(String.self, forKey: .runtimeConfigPath)) ?? d.runtimeConfigPath
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? d.mode
        tunEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .tunEnabled)) ?? d.tunEnabled
        strictRoute = (try? c.decodeIfPresent(Bool.self, forKey: .strictRoute)) ?? d.strictRoute
        disableSystemProxy = (try? c.decodeIfPresent(Bool.self, forKey: .disableSystemProxy)) ?? d.disableSystemProxy
        autoHealEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .autoHealEnabled)) ?? d.autoHealEnabled
        blockQuic = (try? c.decodeIfPresent(Bool.self, forKey: .blockQuic)) ?? d.blockQuic
        autoStartEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .autoStartEnabled)) ?? d.autoStartEnabled
        allowLan = (try? c.decodeIfPresent(Bool.self, forKey: .allowLan)) ?? d.allowLan
        lockTaiwanDefault = (try? c.decodeIfPresent(Bool.self, forKey: .lockTaiwanDefault)) ?? d.lockTaiwanDefault
        enableHabitLearning = (try? c.decodeIfPresent(Bool.self, forKey: .enableHabitLearning)) ?? d.enableHabitLearning

        onDemandWifiDirect = (try? c.decodeIfPresent(Bool.self, forKey: .onDemandWifiDirect)) ?? d.onDemandWifiDirect
        trustedWifiSsids = (try? c.decodeIfPresent(String.self, forKey: .trustedWifiSsids)) ?? d.trustedWifiSsids
        testTargetMode = (try? c.decodeIfPresent(String.self, forKey: .testTargetMode)) ?? d.testTargetMode
        moduleAiGoogle = (try? c.decodeIfPresent(Bool.self, forKey: .moduleAiGoogle)) ?? d.moduleAiGoogle
        moduleVideoAirport = (try? c.decodeIfPresent(Bool.self, forKey: .moduleVideoAirport)) ?? d.moduleVideoAirport
        moduleCnDirect = (try? c.decodeIfPresent(Bool.self, forKey: .moduleCnDirect)) ?? d.moduleCnDirect
        modulePrivacyBlock = (try? c.decodeIfPresent(Bool.self, forKey: .modulePrivacyBlock)) ?? d.modulePrivacyBlock

        language = (try? c.decodeIfPresent(String.self, forKey: .language)) ?? d.language
        themeMode = (try? c.decodeIfPresent(String.self, forKey: .themeMode)) ?? d.themeMode
        autoUpdateEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .autoUpdateEnabled)) ?? d.autoUpdateEnabled
        gitHubRepo = d.gitHubRepo
        nodePriorityOrder = (try? c.decodeIfPresent(String.self, forKey: .nodePriorityOrder)) ?? d.nodePriorityOrder

        enableHighAvailRelay = (try? c.decodeIfPresent(Bool.self, forKey: .enableHighAvailRelay)) ?? d.enableHighAvailRelay
        killSwitchEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .killSwitchEnabled)) ?? d.killSwitchEnabled
        aiIpGuardEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .aiIpGuardEnabled)) ?? d.aiIpGuardEnabled
        lockedAiExitIp = (try? c.decodeIfPresent(String.self, forKey: .lockedAiExitIp)) ?? d.lockedAiExitIp
        macMiniServerMode = (try? c.decodeIfPresent(Bool.self, forKey: .macMiniServerMode)) ?? d.macMiniServerMode
        sovereigntyGuardEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .sovereigntyGuardEnabled)) ?? d.sovereigntyGuardEnabled

        mixedPort = (try? c.decodeIfPresent(Int.self, forKey: .mixedPort)) ?? d.mixedPort
        controllerPort = (try? c.decodeIfPresent(Int.self, forKey: .controllerPort)) ?? d.controllerPort
        servicePort = (try? c.decodeIfPresent(Int.self, forKey: .servicePort)) ?? d.servicePort
        controllerSecret = (try? c.decodeIfPresent(String.self, forKey: .controllerSecret)) ?? d.controllerSecret
        primaryGroupName = (try? c.decodeIfPresent(String.self, forKey: .primaryGroupName)) ?? d.primaryGroupName
        defaultTaiwanNode = (try? c.decodeIfPresent(String.self, forKey: .defaultTaiwanNode)) ?? d.defaultTaiwanNode
        lastSelectedNode = (try? c.decodeIfPresent(String.self, forKey: .lastSelectedNode)) ?? d.lastSelectedNode
        lastUpdatedUtc = (try? c.decodeIfPresent(String.self, forKey: .lastUpdatedUtc)) ?? d.lastUpdatedUtc
        lastWeeklySuggestionUtc = (try? c.decodeIfPresent(String.self, forKey: .lastWeeklySuggestionUtc)) ?? d.lastWeeklySuggestionUtc
        customSingleNodes = (try? c.decodeIfPresent([String].self, forKey: .customSingleNodes)) ?? []
        customRules = (try? c.decodeIfPresent([String].self, forKey: .customRules)) ?? []

        agentLocalEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .agentLocalEnabled)) ?? d.agentLocalEnabled
        agentLocalPermission = (try? c.decodeIfPresent(String.self, forKey: .agentLocalPermission)) ?? d.agentLocalPermission
        agentLocalLeaseExpiresAt = (try? c.decodeIfPresent(String.self, forKey: .agentLocalLeaseExpiresAt)) ?? d.agentLocalLeaseExpiresAt
        agentRemoteEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .agentRemoteEnabled)) ?? d.agentRemoteEnabled
        agentRemotePermission = (try? c.decodeIfPresent(String.self, forKey: .agentRemotePermission)) ?? d.agentRemotePermission
        agentRemoteLeaseExpiresAt = (try? c.decodeIfPresent(String.self, forKey: .agentRemoteLeaseExpiresAt)) ?? d.agentRemoteLeaseExpiresAt
        agentAllowAiNodeChange = (try? c.decodeIfPresent(Bool.self, forKey: .agentAllowAiNodeChange)) ?? d.agentAllowAiNodeChange
        agentAutoRollbackSec = (try? c.decodeIfPresent(Int.self, forKey: .agentAutoRollbackSec)) ?? d.agentAutoRollbackSec
        if agentAutoRollbackSec < 5 || agentAutoRollbackSec > 60 { agentAutoRollbackSec = 10 }
        showCitySkyline = (try? c.decodeIfPresent(Bool.self, forKey: .showCitySkyline)) ?? d.showCitySkyline
        customAgentRules = (try? c.decodeIfPresent([CustomAgentRule].self, forKey: .customAgentRules)) ?? []
        warpEmergencyEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .warpEmergencyEnabled)) ?? d.warpEmergencyEnabled
        warpMode = (try? c.decodeIfPresent(String.self, forKey: .warpMode)) ?? d.warpMode
        if warpMode != "wireguard" && warpMode != "masque" { warpMode = "wireguard" }
        warpEndpoint = (try? c.decodeIfPresent(String.self, forKey: .warpEndpoint)) ?? d.warpEndpoint
        if warpEndpoint.isEmpty { warpEndpoint = d.warpEndpoint }

        defaultAiNode = (try? c.decode(String.self, forKey: .defaultAiNode)) ?? ""
        defaultDownloadNode = (try? c.decode(String.self, forKey: .defaultDownloadNode)) ?? ""
        if defaultDownloadNode.isEmpty { defaultDownloadNode = defaultTaiwanNode }
        defaultTaiwanNode = defaultDownloadNode
        // Older backups have no edition bit. An explicit false remains authoritative.
        let hasLocalProfile = !subscriptionUrl.isEmpty || !googleLandingSubUrl.isEmpty ||
            !customSingleNodes.isEmpty || !defaultAiNode.isEmpty || !defaultDownloadNode.isEmpty
        privateProfileEnabled = (try? c.decode(Bool.self, forKey: .privateProfileEnabled))
            ?? (d.privateProfileEnabled || hasLocalProfile)
        if aiGroupName.isEmpty { aiGroupName = "CareyAI" }
        if primaryGroupName.isEmpty { primaryGroupName = "CareyProxy" }
        if subscriptionName.isEmpty || subscriptionName == "未导入订阅" { subscriptionName = "AI + 下载双代理通道" }
        if mixedPort <= 0 { mixedPort = 27890 }
        if controllerPort <= 0 { controllerPort = 29090 }
        if servicePort <= 0 { servicePort = 29091 }
        if controllerSecret.isEmpty { controllerSecret = "careyclash-local-secret" }
        if mode.isEmpty { mode = "rule" }
        if testTargetMode.isEmpty { testTargetMode = "cloudflare" }
        if nodePriorityOrder.isEmpty { nodePriorityOrder = "JP,SG,US,TW,GB,DE,KR" }
    }
}

/// Switch the real AI selector only after the candidate passes an isolated IP check.
public enum AiNodeSwitch {
    public enum Result: Equatable {
        case selected
        case blocked(String)
        case failed
    }

    public static func apply(_ settings: AppSettings, target: String, tripped: Bool,
                             select: (String, String) -> Bool, flush: () -> Void,
                             probe: () -> String) -> Result {
        let group = settings.aiGroupName
        if tripped || settings.aiIpGuardEnabled {
            guard select(group, "REJECT") else { return .failed }
            flush()
            if tripped { return .blocked("") }
            guard settings.mode.lowercased() == "rule", !settings.lockedAiExitIp.isEmpty,
                  select("CareyGuardProbe", target) else { return .blocked("") }
            let ip = probe()
            guard select("CareyGuardProbe", settings.primaryGroupName),
                  !ip.isEmpty, ip != "--", ip == settings.lockedAiExitIp else { return .blocked(ip) }
        }
        return select(group, target) ? .selected : .failed
    }
}

public struct RecommendedNode: Codable, Identifiable, Equatable {
    public var id: String { name }
    public var name: String = ""
    public var delay: Int = 0
    public var tag: String = ""
    public var reliabilityText: String = ""
    public var historyTotal: Int = 0
    public var historyFails: Int = 0

    public init(name: String = "", delay: Int = 0, tag: String = "", reliabilityText: String = "", historyTotal: Int = 0, historyFails: Int = 0) {
        self.name = name
        self.delay = delay
        self.tag = tag
        self.reliabilityText = reliabilityText
        self.historyTotal = historyTotal
        self.historyFails = historyFails
    }
}

public struct DaemonStatus: Codable, Equatable {
    public var serviceReachable: Bool = false
    public var coreRunning: Bool = false
    public var corePid: Int32 = 0
    public var tunEnabled: Bool = true
    public var autoHealEnabled: Bool = true
    public var mode: String = "rule"
    public var primaryGroup: String = "CareyProxy"
    public var aiGroup: String = "CareyAI"
    public var activeAiNode: String = ""
    public var activeWifiSsid: String = ""
    public var wifiBypassActive: Bool = false
    public var lastHealTime: String = "--:--"
    public var lastHealReason: String = "待命"
    public var healCount: Int = 0
    public var downloadRecovery: String?
    public var healthState: String = "idle"
    public var lastError: String = ""
    public var isUnstable: Bool = false
    public var unstableMessage: String = ""
    public var alertId: String = ""
    public var defaultTaiwanNode: String = ""
    public var defaultTaiwanDelay: Int = -1
    public var recommendedNodes: [RecommendedNode] = []

    // v1.03 Dual-Probe, AI IP Guard & Sovereignty Priority Status
    public var aiHealthy: Bool = true
    public var aiExitIp: String = "--"
    public var aiIpDriftDetected: Bool = false
    public var aiIpDriftMessage: String = ""
    public var killSwitchActive: Bool = false
    public var lastTakeoverReason: String = ""
    public var takeoverCount: Int = 0

    // v1.06 Guarded Config Confirmation, WARP Escape & NetWatch Anomalies
    public var pendingConfirm: PendingConfigConfirm?
    public var warpEnabled: Bool = false
    public var warpMode: String = "wireguard"
    public var warpRegistered: Bool = false
    public var netwatchAnomalyCount: Int = 0

    public init() {}
}

public struct ProxyNodeInfo: Codable, Identifiable, Equatable {
    public var id: String { name }
    public var name: String
    public var type: String
    public var delay: Int
    public var isGroup: Bool

    public var isRealNode: Bool {
        !isGroup && !name.isEmpty && !NodeScorer.isInfoNode(name) &&
        !["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "GLOBAL"].contains(name.uppercased()) &&
        !["direct", "reject", "rejectdrop", "pass", "compatible", "selector", "urltest", "fallback",
          "loadbalance", "relay"].contains(type.lowercased())
    }

    public init(name: String, type: String = "", delay: Int = -1, isGroup: Bool = false) {
        self.name = name
        self.type = type
        self.delay = delay
        self.isGroup = isGroup
    }
}

public struct RecentDomainItem: Identifiable, Equatable {
    public var id: String { host }
    public var host: String
    public var route: String
    public var hits: Int

    public init(host: String, route: String, hits: Int) {
        self.host = host
        self.route = route
        self.hits = hits
    }
}

public struct NodeTestSample: Codable, Equatable {
    public var timestampUtc: String = ""
    public var delayMs: Int = 0
    public var success: Bool = false
    public var source: String = ""

    enum CodingKeys: String, CodingKey {
        case timestampUtc = "TimestampUtc"
        case delayMs = "DelayMs"
        case success = "Success"
        case source = "Source"
    }

    public init(timestampUtc: String, delayMs: Int, success: Bool, source: String) {
        self.timestampUtc = timestampUtc
        self.delayMs = delayMs
        self.success = success
        self.source = source
    }
}

public struct NodeHistoryDatabase: Codable {
    public var records: [String: [NodeTestSample]] = [:]
    public var lastSavedUtc: String = ""

    enum CodingKeys: String, CodingKey {
        case records = "Records"
        case lastSavedUtc = "LastSavedUtc"
    }

    public init() {}
}

public struct NodeReliabilityStats: Equatable {
    public var totalCount: Int = 0
    public var failCount: Int = 0
    public var successCount: Int = 0
    public var failRate: Double = 0
    public var avgSuccessDelay: Int = 0
    public var label: String = ""

    public init() {}
}

public struct DomainHabitEntry: Codable, Equatable {
    public var host: String = ""
    public var hits: Int = 0
    public var proxyHits: Int = 0
    public var directHits: Int = 0
    public var lastSeenUtc: String = ""

    enum CodingKeys: String, CodingKey {
        case host = "Host"
        case hits = "Hits"
        case proxyHits = "ProxyHits"
        case directHits = "DirectHits"
        case lastSeenUtc = "LastSeenUtc"
    }

    public init(host: String = "") {
        self.host = host
    }
}

public struct HabitDatabase: Codable {
    public var domains: [String: DomainHabitEntry] = [:]
    public var lastSavedUtc: String = ""

    enum CodingKeys: String, CodingKey {
        case domains = "Domains"
        case lastSavedUtc = "LastSavedUtc"
    }

    public init() {}
}

public struct RuleSuggestion: Identifiable, Equatable {
    public var id: String { ruleLine }
    public var ruleLine: String
    public var reason: String

    public init(ruleLine: String, reason: String) {
        self.ruleLine = ruleLine
        self.reason = reason
    }
}

public struct ClaudeCheckResult: Equatable {
    public var coreRunning: Bool = false
    public var serviceRunning: Bool = false
    public var claudeReachable: Bool = false
    public var claudeLatencyMs: Int = 0
    public var exitIp: String = "--"
    public var exitRegion: String = "--"
    public var regionAllowedForClaude: Bool = false
    public var nodeLocked: Bool = false
    public var currentNodeName: String = ""
    public var tunOn: Bool = false
    public var strictRouteOn: Bool = false
    public var systemProxyOff: Bool = true
    public var blockQuicOn: Bool = true
    public var browserDohSafe: Bool = true
    public var browserCount: Int = 0
    public var browserDohSummary: String = "未检测到浏览器"
    public var ipv6DisabledSafe: Bool = true
    public var ipv6Summary: String = "未检测到 IPv6 旁路"
    public var killSwitchActive: Bool = false
    public var privateRelayOffSafe: Bool = true
    public var killSwitchSummary: String = "未启用内核级防泄露锁"
    public var aiIpGuardSafe: Bool = false
    public var aiIpGuardSummary: String = "未锁定出口 IP"
    public var checkedAt: String = "--:--"

    public init() {}
}

public struct PipelineHealth: Equatable {
    public var appToCoreOk: Bool = false
    public var coreToProxyOk: Bool = false
    public var competingProxyDetected: Bool = false
    public var competingProxyName: String = ""
    public var appToCoreIssueTitle: String = ""
    public var appToCoreIssueDetail: String = ""
    public var appToCoreFixAction: String = ""
    public var coreToProxyIssueTitle: String = ""
    public var coreToProxyIssueDetail: String = ""
    public var coreToProxyFixAction: String = ""

    public var effectivelyConnected: Bool {
        appToCoreOk && coreToProxyOk && !competingProxyDetected
    }

    public init() {}
}

public enum AppPaths {
    public static let sharedSystemSupportDir = "/Library/Application Support/CareyClash"

    public static var userSupportDir: String {
        let home = NSHomeDirectory()
        return (home as NSString).appendingPathComponent("Library/Application Support/CareyClash")
    }

    /// Resolves data directory shared cleanly between LaunchDaemon (root) and GUI App (user).
    public static var dataDir: String {
        let fm = FileManager.default
        if let envDir = ProcessInfo.processInfo.environment["CAREYCLASH_DATA_DIR"], !envDir.isEmpty {
            try? fm.createDirectory(atPath: envDir, withIntermediateDirectories: true)
            return envDir
        }
        let sysData = (sharedSystemSupportDir as NSString).appendingPathComponent("data")
        if fm.fileExists(atPath: sysData) && fm.isWritableFile(atPath: sysData) {
            return sysData
        }
        let userData = (userSupportDir as NSString).appendingPathComponent("data")
        try? fm.createDirectory(atPath: userData, withIntermediateDirectories: true)
        return userData
    }

    public static var bundleResourceDir: String? {
        Bundle.main.resourcePath
    }

    public static var projectRootCandidate: String {
        let exe = (CommandLine.arguments.first ?? "").isEmpty
            ? FileManager.default.currentDirectoryPath
            : URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        var cur = URL(fileURLWithPath: exe).deletingLastPathComponent()
        for _ in 0..<6 {
            let pkg = cur.appendingPathComponent("Package.swift").path
            if FileManager.default.fileExists(atPath: pkg) {
                return cur.path
            }
            cur = cur.deletingLastPathComponent()
        }
        return FileManager.default.currentDirectoryPath
    }

    public static var coreDir: String {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["CAREYCLASH_CORE_DIR"], !env.isEmpty {
            candidates.append(env)
        }
        if let res = bundleResourceDir {
            candidates.append((res as NSString).appendingPathComponent("Core"))
        }
        candidates.append((sharedSystemSupportDir as NSString).appendingPathComponent("core"))
        candidates.append((projectRootCandidate as NSString).appendingPathComponent("Core"))
        candidates.append((userSupportDir as NSString).appendingPathComponent("core"))

        for c in candidates {
            let bin = (c as NSString).appendingPathComponent("mihomo")
            if fm.isExecutableFile(atPath: bin) {
                return c
            }
        }
        return candidates.first ?? ((userSupportDir as NSString).appendingPathComponent("core"))
    }

    public static var coreBinPath: String {
        (coreDir as NSString).appendingPathComponent("mihomo")
    }

    public static var usqueBinPath: String {
        (coreDir as NSString).appendingPathComponent("usque")
    }

    public static var warpCredentialsPath: String {
        if ProcessInfo.processInfo.environment["CAREYCLASH_DATA_DIR"]?.isEmpty == false {
            return (dataDir as NSString).appendingPathComponent(".warp_credentials.json")
        }
        if geteuid() == 0 {
            return "/var/db/careyclash/warp_credentials.json"
        }
        return (dataDir as NSString).appendingPathComponent(".warp_credentials.json")
    }

    public static var daemonBinPath: String {
        let fm = FileManager.default
        var candidates: [String] = []
        if let bundleExec = Bundle.main.executableURL?.deletingLastPathComponent().path {
            candidates.append((bundleExec as NSString).appendingPathComponent("CareyClashDaemon"))
        }
        candidates.append((sharedSystemSupportDir as NSString).appendingPathComponent("bin/CareyClashDaemon"))
        let execDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent().path
        candidates.append((execDir as NSString).appendingPathComponent("CareyClashDaemon"))
        candidates.append((projectRootCandidate as NSString).appendingPathComponent(".build/release/CareyClashDaemon"))
        candidates.append((projectRootCandidate as NSString).appendingPathComponent(".build/debug/CareyClashDaemon"))
        for c in candidates where fm.isExecutableFile(atPath: c) {
            return c
        }
        return candidates.first ?? "/Library/Application Support/CareyClash/bin/CareyClashDaemon"
    }

    public static var scriptsDir: String {
        let fm = FileManager.default
        var candidates: [String] = []
        if let res = bundleResourceDir {
            candidates.append((res as NSString).appendingPathComponent("Scripts"))
        }
        candidates.append((sharedSystemSupportDir as NSString).appendingPathComponent("scripts"))
        candidates.append((projectRootCandidate as NSString).appendingPathComponent("Scripts"))
        for c in candidates where fm.fileExists(atPath: c) {
            return c
        }
        return (projectRootCandidate as NSString).appendingPathComponent("Scripts")
    }

    public static var assetsDir: String {
        let fm = FileManager.default
        var candidates: [String] = []
        if let res = bundleResourceDir {
            candidates.append((res as NSString).appendingPathComponent("Assets"))
            candidates.append(res)
        }
        candidates.append((projectRootCandidate as NSString).appendingPathComponent("Assets"))
        for c in candidates where fm.fileExists(atPath: (c as NSString).appendingPathComponent("careyclash_logo.png")) {
            return c
        }
        return (projectRootCandidate as NSString).appendingPathComponent("Assets")
    }

    public static var logoPngPath: String {
        (assetsDir as NSString).appendingPathComponent("careyclash_logo.png")
    }

    public static var settingsPath: String { (dataDir as NSString).appendingPathComponent("settings.json") }
    public static var rawSubscriptionPath: String { (dataDir as NSString).appendingPathComponent("subscription_raw.yaml") }
    public static var googleSubPath: String { (dataDir as NSString).appendingPathComponent("google_sub_raw.yaml") }
    public static var runtimeConfigPath: String { (dataDir as NSString).appendingPathComponent("runtime_config.yaml") }
    public static var habitDbPath: String { (dataDir as NSString).appendingPathComponent("habit_stats.json") }
    public static var nodeHistoryPath: String { (dataDir as NSString).appendingPathComponent("node_history.json") }
    public static var trafficStatsPath: String { (dataDir as NSString).appendingPathComponent("traffic_stats.json") }
    public static var serviceLogPath: String { (dataDir as NSString).appendingPathComponent("service.log") }
    public static var coreLogPath: String { (dataDir as NSString).appendingPathComponent("mihomo.log") }
    public static var snapshotsDir: String {
        let dir = (dataDir as NSString).appendingPathComponent("snapshots")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }
    public static var agentAuditPath: String { (dataDir as NSString).appendingPathComponent("agent_audit.jsonl") }
    public static var upgradeHandoffPath: String { (dataDir as NSString).appendingPathComponent("upgrade_handoff.json") }
    public static var localAgentTokenPath: String { (dataDir as NSString).appendingPathComponent(".agent-local-token") }
    public static var cliBinPath: String {
        let fm = FileManager.default
        var candidates: [String] = []
        if let bundleExec = Bundle.main.executableURL?.deletingLastPathComponent().path {
            candidates.append((bundleExec as NSString).appendingPathComponent("careyclash-cli"))
        }
        candidates.append("/usr/local/bin/careyclash-cli")
        candidates.append("/Applications/CareyClash.app/Contents/MacOS/careyclash-cli")
        candidates.append((projectRootCandidate as NSString).appendingPathComponent(".build/release/careyclash-cli"))
        candidates.append((projectRootCandidate as NSString).appendingPathComponent(".build/debug/careyclash-cli"))
        for c in candidates where fm.isExecutableFile(atPath: c) { return c }
        return "/usr/local/bin/careyclash-cli"
    }
    public static var faviconsDir: String {
        let dir = (dataDir as NSString).appendingPathComponent("favicons")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Ensure offline GeoIP assets exist in Mihomo's data dir so first boot works even offline.
    public static func ensureOfflineGeoAssets() {
        let fm = FileManager.default
        let names = ["geoip.metadb", "Country.mmdb"]
        for name in names {
            let dest = (dataDir as NSString).appendingPathComponent(name)
            if fm.fileExists(atPath: dest),
               let attrs = try? fm.attributesOfItem(atPath: dest),
               let size = attrs[.size] as? NSNumber, size.intValue > 1024 {
                continue
            }
            let src = (coreDir as NSString).appendingPathComponent(name)
            if fm.fileExists(atPath: src) {
                try? fm.removeItem(atPath: dest)
                try? fm.copyItem(atPath: src, toPath: dest)
            }
        }
    }
}

public enum DateFormatting {
    private static let utcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let localTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let localFullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let ymFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    private static let dateOnlyUtcFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let lock = NSLock()

    public static func nowUtcString() -> String {
        lock.lock(); defer { lock.unlock() }
        return utcFormatter.string(from: Date())
    }

    public static func parseUtc(_ str: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return utcFormatter.date(from: str) ?? dateOnlyUtcFormatter.date(from: str)
    }

    public static func nowLocalTimeString() -> String {
        lock.lock(); defer { lock.unlock() }
        return localTimeFormatter.string(from: Date())
    }

    public static func nowLocalFullString() -> String {
        lock.lock(); defer { lock.unlock() }
        return localFullFormatter.string(from: Date())
    }

    public static func currentYearMonth() -> String {
        lock.lock(); defer { lock.unlock() }
        return ymFormatter.string(from: Date())
    }

    public static func todayUtcDateOnly() -> String {
        lock.lock(); defer { lock.unlock() }
        return dateOnlyUtcFormatter.string(from: Date())
    }
}

public enum SettingsStore {
    private static let lock = NSLock()

    public static func load() -> AppSettings {
        lock.lock(); defer { lock.unlock() }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            let key = path.last!
            let name = key.stringValue
            let pascal = name.prefix(1).uppercased() + name.dropFirst()
            return AppSettings.CodingKeys(rawValue: pascal) ?? key
        }
        let path = AppPaths.settingsPath
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
           let decoded = try? decoder.decode(AppSettings.self, from: data) {
            return decoded
        }
        var def = AppSettings()
        def.rawConfigPath = AppPaths.rawSubscriptionPath
        def.runtimeConfigPath = AppPaths.runtimeConfigPath
        return def
    }

    @discardableResult
    public static func save(_ settings: AppSettings) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(settings).write(to: URL(fileURLWithPath: AppPaths.settingsPath), options: .atomic)
            return true
        } catch { return false }
    }
}

public enum HabitStore {
    private static let lock = NSLock()

    public static func load() -> HabitDatabase {
        lock.lock(); defer { lock.unlock() }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: AppPaths.habitDbPath)),
           let decoded = try? JSONDecoder().decode(HabitDatabase.self, from: data) {
            return decoded
        }
        return HabitDatabase()
    }

    public static func save(_ db: HabitDatabase) {
        lock.lock(); defer { lock.unlock() }
        var copy = db
        copy.lastSavedUtc = DateFormatting.nowUtcString()
        if let data = try? JSONEncoder().encode(copy) {
            try? data.write(to: URL(fileURLWithPath: AppPaths.habitDbPath), options: .atomic)
        }
    }
}

public enum NodeHistoryStore {
    private static let lock = NSLock()
    private static let retentionDays: TimeInterval = 14 * 86400
    private static let maxSamplesPerNode = 80

    public static func load() -> NodeHistoryDatabase {
        lock.lock(); defer { lock.unlock() }
        return loadUnlocked()
    }

    private static func loadUnlocked() -> NodeHistoryDatabase {
        if let data = try? Data(contentsOf: URL(fileURLWithPath: AppPaths.nodeHistoryPath)),
           let decoded = try? JSONDecoder().decode(NodeHistoryDatabase.self, from: data) {
            return decoded
        }
        return NodeHistoryDatabase()
    }

    private static func saveUnlocked(_ db: NodeHistoryDatabase) {
        var copy = db
        copy.lastSavedUtc = DateFormatting.nowUtcString()
        if let data = try? JSONEncoder().encode(copy) {
            try? data.write(to: URL(fileURLWithPath: AppPaths.nodeHistoryPath), options: .atomic)
        }
    }

    public static func recordSingle(nodeName: String, delayMs: Int, success: Bool, source: String) {
        guard !nodeName.isEmpty else { return }
        recordBatch([nodeName: success ? delayMs : 0], source: source)
    }

    public static func recordBatch(_ nodeDelays: [String: Int], source: String) {
        guard !nodeDelays.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var db = loadUnlocked()
        let now = Date()
        let nowStr = DateFormatting.nowUtcString()
        let cutoff = now.addingTimeInterval(-retentionDays)

        for (name, delay) in nodeDelays where !name.isEmpty {
            var list = db.records[name] ?? []
            let ok = delay > 0 && delay < 1800
            list.append(NodeTestSample(timestampUtc: nowStr, delayMs: max(0, delay), success: ok, source: source))
            var kept = list.filter { sample in
                if let dt = DateFormatting.parseUtc(sample.timestampUtc) {
                    return dt >= cutoff
                }
                return true
            }
            if kept.count > maxSamplesPerNode {
                kept = Array(kept.suffix(maxSamplesPerNode))
            }
            db.records[name] = kept
        }
        saveUnlocked(db)
    }

    public static func getTenDayStats(_ db: NodeHistoryDatabase, nodeName: String) -> NodeReliabilityStats {
        var stats = NodeReliabilityStats()
        guard let list = db.records[nodeName], !list.isEmpty else { return stats }
        let cutoff = Date().addingTimeInterval(-10 * 86400)
        var total = 0
        var fails = 0
        var sumSuccessDelay = 0

        for s in list {
            if let dt = DateFormatting.parseUtc(s.timestampUtc), dt < cutoff { continue }
            total += 1
            let ok = s.success && s.delayMs > 0 && s.delayMs < 1800
            if ok {
                sumSuccessDelay += s.delayMs
            } else {
                fails += 1
            }
        }

        stats.totalCount = total
        stats.failCount = fails
        stats.successCount = total - fails
        stats.failRate = total > 0 ? Double(fails) / Double(total) : 0.0
        stats.avgSuccessDelay = stats.successCount > 0 ? sumSuccessDelay / stats.successCount : 0
        if total > 0 {
            if stats.failRate >= 0.4 {
                stats.label = "10日稳 \(stats.successCount)/\(total)·降权"
            } else {
                stats.label = "10日稳 \(stats.successCount)/\(total)"
            }
        }
        return stats
    }
}

public enum NodeScorer {
    private static let infoKeywords = [
        "剩余流量", "剩餘流量", "套餐到期", "到期时间", "到期時間", "距离下次",
        "重置剩余", "流量重置", "官网", "官網", "最新网址", "防失联", "过期", "過期",
        "剩余", "到期", "套餐", "客服", "群组", "订阅", "Traffic", "Expire", "Expired", "Reset"
    ]

    public static func isInfoNode(_ name: String) -> Bool {
        if name.isEmpty { return false }
        let lower = name.lowercased()
        for kw in infoKeywords {
            if lower.contains(kw.lowercased()) { return true }
        }
        return false
    }

    public static func isTaiwanNode(_ name: String) -> Bool {
        name.contains("台湾") || name.contains("台灣") ||
            name.localizedCaseInsensitiveContains("Taiwan") ||
            containsCountryCode(name, code: "TW")
    }

    public static func isJapanNode(_ name: String) -> Bool {
        name.contains("日本") || name.contains("东京") || name.contains("東京") ||
            name.contains("大阪") ||
            name.localizedCaseInsensitiveContains("Japan") ||
            name.localizedCaseInsensitiveContains("Tokyo") ||
            name.localizedCaseInsensitiveContains("Osaka") ||
            containsCountryCode(name, code: "JP")
    }

    public static func isHongKongNode(_ name: String) -> Bool {
        name.contains("香港") ||
            name.localizedCaseInsensitiveContains("Hong Kong") ||
            name.localizedCaseInsensitiveContains("HongKong") ||
            containsCountryCode(name, code: "HK")
    }

    public static func isSingaporeNode(_ name: String) -> Bool {
        name.contains("新加坡") || name.contains("狮城") || name.contains("獅城") ||
            name.localizedCaseInsensitiveContains("Singapore") ||
            containsCountryCode(name, code: "SG")
    }

    public static func isUsNode(_ name: String) -> Bool {
        name.contains("美国") || name.contains("美國") || name.contains("洛杉矶") ||
            name.contains("圣何塞") || name.contains("硅谷") || name.contains("纽约") ||
            name.contains("西雅图") || name.contains("达拉斯") ||
            name.localizedCaseInsensitiveContains("United States") ||
            name.localizedCaseInsensitiveContains("America") ||
            containsCountryCode(name, code: "US") ||
            containsCountryCode(name, code: "USA")
    }

    public static func isUkNode(_ name: String) -> Bool {
        name.contains("英国") || name.contains("英國") || name.contains("伦敦") ||
            name.localizedCaseInsensitiveContains("United Kingdom") ||
            name.localizedCaseInsensitiveContains("London") ||
            containsCountryCode(name, code: "GB") || containsCountryCode(name, code: "UK")
    }

    public static func isGermanyNode(_ name: String) -> Bool {
        name.contains("德国") || name.contains("德國") || name.contains("法兰克福") ||
            name.localizedCaseInsensitiveContains("Germany") ||
            containsCountryCode(name, code: "DE")
    }

    public static func isKoreaNode(_ name: String) -> Bool {
        name.contains("韩国") || name.contains("韓國") || name.contains("首尔") ||
            name.localizedCaseInsensitiveContains("Korea") ||
            name.localizedCaseInsensitiveContains("Seoul") ||
            containsCountryCode(name, code: "KR")
    }

    public static func detectRegionCode(_ name: String) -> String? {
        if isHongKongNode(name) { return "HK" }
        if isJapanNode(name) { return "JP" }
        if isSingaporeNode(name) { return "SG" }
        if isUsNode(name) { return "US" }
        if isTaiwanNode(name) { return "TW" }
        if isUkNode(name) { return "GB" }
        if isGermanyNode(name) { return "DE" }
        if isKoreaNode(name) { return "KR" }
        return nil
    }

    public static func isClaudeFriendly(_ name: String) -> Bool {
        if name.isEmpty { return false }
        let n = name.lowercased()
        if n.contains("香港") || n.contains("hong kong") || containsCountryCode(name, code: "HK") ||
            n.contains("俄罗斯") || n.contains("俄") || containsCountryCode(name, code: "RU") ||
            n.contains("中国") || n.contains("澳門") || n.contains("澳门") ||
            n.contains("直连") || n.contains("direct") || n.contains("reject") ||
            isInfoNode(name) {
            return false
        }
        return true
    }

    private static func containsCountryCode(_ name: String, code: String) -> Bool {
        let chars = Array(name.uppercased())
        let pat = Array(code.uppercased())
        guard pat.count <= chars.count else { return false }
        for i in 0...(chars.count - pat.count) {
            var matched = true
            for j in 0..<pat.count {
                if chars[i + j] != pat[j] { matched = false; break }
            }
            if matched {
                let leftOk = (i == 0) || !chars[i - 1].isLetter
                let rightIdx = i + pat.count
                let rightOk = (rightIdx >= chars.count) || !chars[rightIdx].isLetter
                if leftOk && rightOk { return true }
            }
        }
        return false
    }

    public static func getBackupRegionTag(_ name: String) -> String {
        if isJapanNode(name) { return "日本优先" }
        if isSingaporeNode(name) { return "新加坡次选" }
        if isUsNode(name) { return "美国备选" }
        if isTaiwanNode(name) { return "台湾备选" }
        if isClaudeFriendly(name) { return "Claude友好" }
        return "普通备选"
    }

    public static func computeBackupScore(
        name: String,
        currentDelay: Int,
        stats: NodeReliabilityStats?,
        priorityOrder: String = "JP,SG,US,TW,GB,DE,KR"
    ) -> Int {
        let order = priorityOrder.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
        let regionBase: Int
        if !isClaudeFriendly(name) {
            regionBase = 5000
        } else if let code = detectRegionCode(name), let idx = order.firstIndex(of: code) {
            regionBase = idx * 350
        } else {
            regionBase = max(1400, order.count * 350)
        }

        var effectiveDelay = currentDelay > 0 ? currentDelay : 3000
        if let st = stats, st.avgSuccessDelay > 0, currentDelay > 0 {
            effectiveDelay = Int(Double(currentDelay) * 0.6 + Double(st.avgSuccessDelay) * 0.4)
        }

        var historyPenalty = 0
        if let st = stats, st.totalCount > 0 {
            historyPenalty += Int(st.failRate * 1600.0)
            historyPenalty += st.failCount * 120
            if st.totalCount >= 2 && st.failCount == 0 {
                historyPenalty -= 80
            }
        }
        return regionBase + effectiveDelay + historyPenalty
    }

    public static func computeTaiwanScore(currentDelay: Int, stats: NodeReliabilityStats?) -> Int {
        let effectiveDelay = currentDelay > 0 ? currentDelay : 3000
        var penalty = 0
        if let st = stats, st.totalCount > 0 {
            penalty += Int(st.failRate * 1600.0) + st.failCount * 120
            if st.totalCount >= 2 && st.failCount == 0 { penalty -= 80 }
        }
        return effectiveDelay + penalty
    }

    public static func getProbeUrl(_ settings: AppSettings?) -> String {
        if let s = settings, s.testTargetMode.caseInsensitiveCompare("claude") == .orderedSame {
            return "https://claude.ai/cdn-cgi/trace"
        }
        return "http://cp.cloudflare.com/generate_204"
    }

    public static func buildTop5FromNodes(
        _ nodes: [ProxyNodeInfo],
        excludeDefaultTaiwanNode: String,
        priorityOrder: String = "JP,SG,US,TW,GB,DE,KR"
    ) -> [RecommendedNode] {
        guard !nodes.isEmpty else { return [] }
        let histDb = NodeHistoryStore.load()
        var scored: [(RecommendedNode, Int)] = []

        for n in nodes {
            if n.isGroup || n.name.isEmpty { continue }
            if n.name == "DIRECT" || n.name == "REJECT" { continue }
            if !excludeDefaultTaiwanNode.isEmpty && n.name == excludeDefaultTaiwanNode { continue }
            if n.delay <= 0 { continue }

            let stats = NodeHistoryStore.getTenDayStats(histDb, nodeName: n.name)
            let score = computeBackupScore(name: n.name, currentDelay: n.delay, stats: stats, priorityOrder: priorityOrder)
            let rec = RecommendedNode(
                name: n.name,
                delay: n.delay,
                tag: getBackupRegionTag(n.name),
                reliabilityText: stats.label,
                historyTotal: stats.totalCount,
                historyFails: stats.failCount
            )
            scored.append((rec, score))
        }

        scored.sort { $0.1 < $1.1 }
        return Array(scored.prefix(5).map { $0.0 })
    }
}
