import Foundation
import AppKit
import Combine
import CareyClashShared

enum ActiveSheet: Identifiable, Equatable {
    case stats
    case rules
    case proxyMode
    case subscription
    case pipelineFix(Int)
    case wifiOnDemand
    case quickRules
    case language
    case nodePriority
    case backupRestore
    case disclaimer
    case agentControl
    case mobileQr
    case warpEscape

    var id: String {
        switch self {
        case .stats: return "stats"
        case .rules: return "rules"
        case .proxyMode: return "proxyMode"
        case .subscription: return "subscription"
        case .pipelineFix(let s): return "pipelineFix_\(s)"
        case .wifiOnDemand: return "wifiOnDemand"
        case .quickRules: return "quickRules"
        case .language: return "language"
        case .nodePriority: return "nodePriority"
        case .backupRestore: return "backupRestore"
        case .disclaimer: return "disclaimer"
        case .agentControl: return "agentControl"
        case .mobileQr: return "mobileQr"
        case .warpEscape: return "warpEscape"
        }
    }
}

final class AppViewModel: ObservableObject {
    let client = CoreClient()

    @Published var settings: AppSettings
    @Published var status = DaemonStatus()
    @Published var pipeline = PipelineHealth()
    @Published var nodes: [ProxyNodeInfo] = []
    @Published var aiNodes: [ProxyNodeInfo] = []
    @Published var pinnedTop5: [RecommendedNode] = []
    @Published var activeGroup: String = "CareyProxy"
    @Published var currentNode: String = ""
    @Published var currentAiNode: String = ""
    @Published var currentDelay: Int = -1
    @Published var aiIp: String = "--"
    @Published var dlIp: String = "--"
    @Published var aiDelayMs: Int = -1
    @Published var dlDelayMs: Int = -1
    @Published var totalProxyTrafficStr: String = "0.00 MB"
    @Published var currentWifiSsid: String = ""

    @Published var activeTab: Int = 0 // 0=Home, 1=Nodes, 2=Audit, 3=Settings
    @Published var nodeSubTab: Int = 0 // 0=AI, 1=Download
    @Published var isPinned: Bool = false
    @Published var isBusy: Bool = false
    @Published var isTestingAll: Bool = false
    @Published var isAuditing: Bool = false
    @Published var isImportingSub: Bool = false
    @Published var activeSheet: ActiveSheet? = nil
    @Published var auditResult: ClaudeCheckResult? = nil

    @Published var toastMessage: String? = nil
    @Published var toastIsError: Bool = false

    @Published var recentDomains: [RecentDomainItem] = []
    @Published var ruleSuggestions: [RuleSuggestion] = []
    @Published var agentMeta: [String: Any] = [:]
    @Published var agentAuditEntries: [AgentAuditEntry] = []
    @Published var agentSnapshots: [AgentSnapshot] = []

    // v1.06 NetWatch / Mobile QR / Guarded Confirm / WARP State
    @Published var auditSubTab: Int = 0 // 0=Claude Audit, 1=NetWatch
    @Published var netWatchSnapshot = NetWatchSnapshot()
    @Published var aiHealthResults: [AiPlatformProbeResult] = []
    @Published var fullDiagnoseReport: FullDiagnoseReport? = nil
    @Published var tracerouteHops: [TracerouteHop] = []
    @Published var isCheckingAiHealth: Bool = false
    @Published var isRunningDiagnose: Bool = false
    @Published var isRunningTraceroute: Bool = false
    @Published var mobileShareLanUrl: String = ""
    @Published var mobileShareTailscaleUrl: String = ""
    @Published var warpStatus: [String: Any] = [:]
    @Published var isWarpBusy: Bool = false
    private var netWatchTimer: Timer?

    var onTrayStateChanged: ((_ connected: Bool, _ connecting: Bool) -> Void)?
    var onShowUnstableAlert: ((_ status: DaemonStatus, _ defaultTw: String, _ twDelay: Int, _ top5: [RecommendedNode]) -> Void)?
    var onRequestOpenPanel: (() -> Void)?

    private var pollTimer: Timer?
    private let bgQueue = DispatchQueue(label: "com.careyclash.app.bg", attributes: .concurrent)
    private var lastIpFetchKey = ""
    private var ipFetchInFlight = false
    private let refreshLock = NSLock()
    private var refreshInFlight = false
    private var lastHandledAlertId = ""
    private var suppressAlertsUntil = Date.distantPast
    private var startupAuditDone = false

    var isDark: Bool {
        settings.themeMode != "light"
    }

    init() {
        let loaded = SettingsStore.load()
        self.settings = loaded
        self.activeGroup = loaded.primaryGroupName
        self.totalProxyTrafficStr = TrafficStore.formatBytes(TrafficStore.load().totalProxyBytes)
    }

    func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.5, repeats: true) { [weak self] _ in
            self?.refreshStateAsync()
        }
        refreshStateAsync()
        autoSyncSubscriptionOnStartupAsync()
        checkWeeklyHabitSchedule()
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func showToast(_ message: String, isError: Bool = false) {
        DispatchQueue.main.async {
            self.toastMessage = message
            self.toastIsError = isError
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { [weak self] in
                if self?.toastMessage == message {
                    self?.toastMessage = nil
                }
            }
        }
    }

    func saveSettings(hotReloadIfRunning: Bool = false, restartIfRunning: Bool = false) {
        SettingsStore.save(settings)
        if (hotReloadIfRunning || restartIfRunning) && status.coreRunning {
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                var s = self.settings
                if hotReloadIfRunning && !restartIfRunning {
                    try? self.client.hotReloadConfig(&s)
                } else {
                    try? self.client.restartCore(&s)
                }
                usleep(500_000)
                self.refreshStateAsync()
            }
        }
    }

    func formatModeName(_ mode: String) -> String {
        switch mode.lowercased() {
        case "global": return I18n.t(settings.language, "mode_global", fallbackZh: "全局")
        case "direct": return I18n.t(settings.language, "mode_direct", fallbackZh: "直连")
        default: return I18n.t(settings.language, "mode_rule", fallbackZh: "规则")
        }
    }

    // MARK: - Power & Core Actions

    func onPowerClicked() {
        if isBusy { return }
        if pipeline.competingProxyDetected {
            triggerCoreTakeover()
            return
        }
        isBusy = true
        onTrayStateChanged?(false, true)
        let wasRunning = status.coreRunning
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            do {
                if wasRunning {
                    self.client.stopCore(s)
                } else {
                    try self.client.startCore(&s)
                    usleep(700_000)
                }
            } catch {
                self.showToast(error.localizedDescription, isError: true)
            }
            DispatchQueue.main.async {
                self.isBusy = false
                self.lastIpFetchKey = ""
            }
            self.refreshStateAsync()
        }
    }

    func triggerCoreTakeover() {
        if isBusy { return }
        isBusy = true
        onTrayStateChanged?(false, true)
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            do {
                try self.client.forceTakeoverAndRestartCore(&s)
                self.showToast("已清理冲突代理并重新接管网络")
            } catch {
                self.showToast("重启核心失败：\(error.localizedDescription)", isError: true)
            }
            DispatchQueue.main.async {
                self.isBusy = false
                self.lastIpFetchKey = ""
            }
            self.refreshStateAsync()
        }
    }

    func executePipelineFix(_ action: String) {
        if action == "takeover" { triggerCoreTakeover(); return }
        if action == "install_daemon" { installLaunchDaemon(); return }
        if isBusy { return }
        isBusy = true
        onTrayStateChanged?(false, true)
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            do {
                if action == "start_core" {
                    try self.client.startCore(&s)
                    usleep(800_000)
                } else if action == "disable_sysproxy" {
                    self.client.disableMacSystemProxy()
                    try self.client.restartCore(&s)
                    usleep(700_000)
                } else {
                    self.client.triggerHeal(s)
                    try self.client.restartCore(&s)
                    usleep(800_000)
                }
                self.showToast("链路一键修复已执行")
            } catch {
                self.showToast("修复失败：\(error.localizedDescription)", isError: true)
            }
            DispatchQueue.main.async {
                self.isBusy = false
                self.lastIpFetchKey = ""
            }
            self.refreshStateAsync()
        }
    }

    func setProxyMode(_ mode: String) {
        var s = settings
        s.mode = mode
        settings = s
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var copy = s
            self.client.setMode(&copy, mode: mode)
            self.refreshStateAsync()
        }
    }

    // MARK: - Refresh State

    func refreshStateAsync() {
        refreshLock.lock()
        if refreshInFlight {
            refreshLock.unlock()
            return
        }
        refreshInFlight = true
        refreshLock.unlock()

        bgQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.refreshLock.lock()
                self.refreshInFlight = false
                self.refreshLock.unlock()
            }
            let s = self.settings
            let st = self.client.getDaemonStatus(s)

            var fetchedNodes: [ProxyNodeInfo] = []
            var fetchedAiNodes: [ProxyNodeInfo] = []
            var grp = s.primaryGroupName
            var cur = s.lastSelectedNode
            var curAi = s.aiSelectedNode

            if st.coreRunning {
                let nRes = self.client.fetchNodes(s)
                fetchedNodes = nRes.nodes
                grp = nRes.activeGroup
                cur = nRes.currentSelected
                let aiRes = self.client.fetchAiGroupNodes(s)
                fetchedAiNodes = aiRes.nodes
                curAi = aiRes.currentAiSelected
            }

            if !st.coreRunning {
                let off = self.client.readOfflineNodesFromYaml(s)
                if fetchedNodes.isEmpty && !off.airport.isEmpty {
                    fetchedNodes = off.airport
                    if cur.isEmpty { cur = !s.lastSelectedNode.isEmpty ? s.lastSelectedNode : off.airport[0].name }
                }
                if fetchedAiNodes.isEmpty && !off.ai.isEmpty {
                    fetchedAiNodes = off.ai
                    if curAi.isEmpty { curAi = !s.aiSelectedNode.isEmpty ? s.aiSelectedNode : off.ai[0].name }
                }
            }

            let wifiSsid = !st.activeWifiSsid.isEmpty ? st.activeWifiSsid : self.client.getCurrentWifiSsid()
            let pipe = self.client.inspectPipelineAndConflicts(s, status: st)
            let curDelay = fetchedNodes.first(where: { $0.name == cur })?.delay ?? -1
            let trafficStr = TrafficStore.formatBytes(TrafficStore.load().totalProxyBytes)

            DispatchQueue.main.async {
                self.status = st
                self.pipeline = pipe
                self.currentWifiSsid = wifiSsid
                self.totalProxyTrafficStr = trafficStr
                self.currentDelay = curDelay
                self.aiNodes = fetchedAiNodes
                self.currentAiNode = curAi
                self.activeGroup = grp
                self.currentNode = cur
                self.nodes = fetchedNodes

                let busy = self.isBusy || st.healthState == "healing"
                let conflict = pipe.competingProxyDetected
                let trulyConnected = st.coreRunning && !conflict && pipe.appToCoreOk
                self.onTrayStateChanged?(trulyConnected, busy || conflict)

                if st.coreRunning && !conflict {
                    if curDelay > 0 { self.dlDelayMs = curDelay }
                    let ipKey = "\(curAi)|\(cur)|\(pipe.coreToProxyOk ? 1 : 0)"
                    if pipe.coreToProxyOk && ipKey != self.lastIpFetchKey && !self.ipFetchInFlight {
                        self.lastIpFetchKey = ipKey
                        self.ipFetchInFlight = true
                        self.aiIp = "查询中..."
                        self.dlIp = "查询中..."
                        let capAi = curAi
                        let capDl = cur
                        self.bgQueue.async {
                            let ips = self.client.fetchDualChannelIps(s)
                            let aMs = !capAi.isEmpty ? self.client.testNodeDelay(s, nodeName: capAi) : -1
                            let dMs = !capDl.isEmpty ? self.client.testNodeDelay(s, nodeName: capDl) : -1
                            DispatchQueue.main.async {
                                self.ipFetchInFlight = false
                                if self.status.coreRunning && !self.pipeline.competingProxyDetected {
                                    self.aiIp = ips.aiIp
                                    self.dlIp = ips.downloadIp
                                    self.aiDelayMs = aMs
                                    self.dlDelayMs = dMs
                                }
                            }
                        }
                    }
                } else {
                    self.aiIp = conflict ? "已被接管" : "--"
                    self.dlIp = conflict ? "已被接管" : "--"
                    self.aiDelayMs = -1
                    self.dlDelayMs = -1
                    self.lastIpFetchKey = ""
                }

                if !self.startupAuditDone && st.coreRunning {
                    self.startupAuditDone = true
                    self.runClaudeAuditAsync()
                }

                self.handleUnstableAlertIfNeeded(st)
            }
        }
    }

    // MARK: - Startup 2-Stage Sync

    private func autoSyncSubscriptionOnStartupAsync() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var waited = 0
            while !self.status.coreRunning && waited < 3500 {
                usleep(350_000)
                waited += 350
            }
            usleep(5_500_000)
            var s = self.settings
            let subUrl = s.subscriptionUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subUrl.isEmpty else { return }
            let oldRaw = (try? String(contentsOfFile: AppPaths.rawSubscriptionPath, encoding: .utf8)) ?? ""
            let oldGoogle = (try? String(contentsOfFile: AppPaths.googleSubPath, encoding: .utf8)) ?? ""
            if let _ = try? ConfigBuilder.importFromTextOrUrl(subUrl, settings: &s) {
                let newRaw = (try? String(contentsOfFile: AppPaths.rawSubscriptionPath, encoding: .utf8)) ?? ""
                let newGoogle = (try? String(contentsOfFile: AppPaths.googleSubPath, encoding: .utf8)) ?? ""
                DispatchQueue.main.async { self.settings = s }
                if self.status.coreRunning && (oldRaw != newRaw || oldGoogle != newGoogle) {
                    try? self.client.restartCore(&s)
                    usleep(800_000)
                }
                self.refreshStateAsync()
            }
        }
    }

    // MARK: - Subscription Import

    func importSubscriptions(primaryUrl: String, aiUrl: String, completion: @escaping (Bool, String) -> Void) {
        var input = primaryUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        var gUrl = aiUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty && !gUrl.isEmpty {
            input = gUrl
            gUrl = ""
        }
        guard !input.isEmpty else {
            completion(false, "请先粘贴下载代理通道或 AI 代理通道订阅链接。")
            return
        }
        isImportingSub = true
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            s.googleLandingSubUrl = gUrl
            do {
                let res = try ConfigBuilder.importFromTextOrUrl(input, settings: &s)
                if self.status.coreRunning {
                    try? self.client.hotReloadConfig(&s)
                    usleep(500_000)
                }
                DispatchQueue.main.async {
                    self.settings = s
                    self.isImportingSub = false
                    self.lastIpFetchKey = ""
                    completion(true, res.summary)
                }
                self.refreshStateAsync()
            } catch {
                DispatchQueue.main.async {
                    self.isImportingSub = false
                    completion(false, "同步失败：\(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Node selection

    @Published private(set) var switchingNode = false

    func defaultCandidates(ai: Bool) -> [ProxyNodeInfo] {
        var seen = Set<String>()
        return (ai ? aiNodes : nodes).filter {
            $0.isRealNode && $0.name != activeGroup && $0.name != settings.aiGroupName &&
            $0.name != "CareyRelay" && seen.insert($0.name).inserted
        }
    }

    private func confirmStep(title: String, message: String, action: String, critical: Bool) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = critical ? .critical : .warning
        alert.messageText = title
        alert.informativeText = message
        let cancel = alert.addButton(withTitle: "取消")
        let proceed = alert.addButton(withTitle: action)
        proceed.hasDestructiveAction = critical
        proceed.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        alert.window.initialFirstResponder = cancel
        alert.window.level = .modalPanel
        return alert.runModal() == .alertSecondButtonReturn
    }

    func confirmDefaultNode(_ name: String, ai: Bool) {
        let old = ai ? settings.defaultAiNode : settings.defaultDownloadNode
        let channel = ai ? "AI代理通道" : "下载代理通道"
        guard name != old, !switchingNode, defaultCandidates(ai: ai).contains(where: { $0.name == name }) else { return }
        guard confirmStep(title: "确认切换默认节点（1/2）",
                          message: "确认把默认【\(channel)】节点「\(old.isEmpty ? "未指定" : old)」切换成「\(name)」吗？",
                          action: "继续（第1步确认）", critical: false) else { return }
        guard confirmStep(title: "高风险二次确认（2/2）",
                          message: "切换到「\(name)」，有可能对你的 Claude、Gemini 等高风险 AI 工具产生影响，甚至存在封号的风险，确认继续吗？",
                          action: "确认切换", critical: true) else { return }
        guard old == (ai ? settings.defaultAiNode : settings.defaultDownloadNode),
              defaultCandidates(ai: ai).contains(where: { $0.name == name }) else {
            showToast("节点列表已变化，请重新选择", isError: true)
            return
        }
        selectNode(name, ai: ai, asDefault: true)
    }

    func selectNode(_ name: String) { selectNode(name, ai: false, asDefault: false) }
    func selectAiNode(_ name: String) { selectNode(name, ai: true, asDefault: false) }

    private func selectNode(_ name: String, ai: Bool, asDefault: Bool) {
        guard !switchingNode else { return }
        var next = settings
        if asDefault { next.setDefaultNode(name, ai: ai) }
        else if ai { next.aiSelectedNode = name }
        else { next.lastSelectedNode = name }
        guard SettingsStore.save(next) else {
            showToast("配置保存失败，未切换节点", isError: true)
            return
        }
        settings = next
        switchingNode = true
        if asDefault && !ai { pinnedTop5 = [] }
        let snapshot = next
        let group = ai ? snapshot.aiGroupName : activeGroup
        let label = (asDefault ? "默认" : "") + (ai ? "AI 节点" : "下载节点")
        bgQueue.async {
            let st = self.client.getDaemonStatus(snapshot)
            let error = st.coreRunning ? self.client.applyNode(snapshot, group: group, name: name, ai: ai, status: st) : nil
            DispatchQueue.main.async {
                self.switchingNode = false
                self.lastIpFetchKey = ""
                if let error {
                    self.showToast("\(label)已保存，\(error)", isError: true)
                } else {
                    if ai { self.currentAiNode = name } else { self.currentNode = name }
                    self.showToast("\(label)已\(st.coreRunning ? "切换" : "保存")为「\(name)」")
                }
                self.refreshStateAsync()
            }
        }
    }

    func runDelayTestAll() {
        guard status.coreRunning else {
            showToast("请先在首页点击大圆钮启动连接，内核运行后即可一键全部测速。", isError: true)
            return
        }
        guard !nodes.isEmpty || !aiNodes.isEmpty else { return }
        isTestingAll = true

        let snapNodes = nodes
        let snapAi = aiNodes
        let s = settings

        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var updatedNodes = snapNodes
            var updatedAi = snapAi
            var batchDelays: [String: Int] = [:]
            let lock = NSLock()
            let group = DispatchGroup()

            for i in 0..<updatedNodes.count {
                let name = updatedNodes[i].name
                let isGrp = updatedNodes[i].isGroup
                group.enter()
                self.bgQueue.async {
                    let d = self.client.testNodeDelay(s, nodeName: name)
                    lock.lock()
                    updatedNodes[i].delay = d
                    if !isGrp { batchDelays[name] = d }
                    lock.unlock()
                    group.leave()
                }
            }
            for i in 0..<updatedAi.count {
                let name = updatedAi[i].name
                let isGrp = updatedAi[i].isGroup
                group.enter()
                self.bgQueue.async {
                    let d = self.client.testNodeDelay(s, nodeName: name)
                    lock.lock()
                    updatedAi[i].delay = d
                    if !isGrp { batchDelays[name] = d }
                    lock.unlock()
                    group.leave()
                }
            }
            _ = group.wait(timeout: .now() + 8.5)

            NodeHistoryStore.recordBatch(batchDelays, source: "ui_test")
            updatedNodes.sort { a, b in
                if a.isGroup != b.isGroup { return a.isGroup }
                let da = a.delay > 0 ? a.delay : 99999
                let db = b.delay > 0 ? b.delay : 99999
                return da < db
            }
            let twDef = self.getEffectiveDefaultTaiwanNode(from: updatedNodes)
            let top5 = NodeScorer.buildTop5FromNodes(updatedNodes, excludeDefaultTaiwanNode: twDef, priorityOrder: s.nodePriorityOrder)

            DispatchQueue.main.async {
                self.nodes = updatedNodes
                self.aiNodes = updatedAi
                self.pinnedTop5 = top5
                self.isTestingAll = false
            }
        }
    }

    func getEffectiveDefaultTaiwanNode(from list: [ProxyNodeInfo]? = nil) -> String {
        let source = list ?? nodes
        if !settings.defaultTaiwanNode.isEmpty,
           source.contains(where: { !$0.isGroup && $0.name == settings.defaultTaiwanNode }) {
            return settings.defaultTaiwanNode
        }
        var best = ""
        var bestDelay = Int.max
        for n in source where !n.isGroup && NodeScorer.isTaiwanNode(n.name) {
            if best.isEmpty { best = n.name }
            if n.delay > 0 && n.delay < bestDelay { bestDelay = n.delay; best = n.name }
        }
        return best
    }

    // MARK: - Claude Audit

    func runClaudeAuditAsync() {
        isAuditing = true
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let st = self.client.getDaemonStatus(self.settings)
            let res = self.client.runClaudeQualityCheck(self.settings, status: st, currentNode: self.currentNode)
            DispatchQueue.main.async {
                self.auditResult = res
                self.isAuditing = false
            }
        }
    }

    // MARK: - Alert Handling

    private func handleUnstableAlertIfNeeded(_ st: DaemonStatus) {
        // Node fluctuation/drop is handled silently by background auto-recovery; never popup recommendation dialogs.
        guard st.isUnstable else { return }
        if !st.alertId.isEmpty && st.alertId == lastHandledAlertId { return }
        lastHandledAlertId = st.alertId
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            self.client.dismissUnstableAlert(self.settings)
        }
    }

    func handleAlertChoice(_ choice: String, twNode: String) {
        switch choice {
        case "taiwan":
            if !twNode.isEmpty { selectNode(twNode) }
        case "quick":
            if let first = pinnedTop5.first { selectNode(first.name) }
        case "manual":
            activeTab = 1
            nodeSubTab = 1
            onRequestOpenPanel?()
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.client.dismissUnstableAlert(self.settings)
            }
        default:
            suppressAlertsUntil = Date().addingTimeInterval(600)
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.client.dismissUnstableAlert(self.settings)
            }
        }
    }

    // MARK: - Recent Domains, Natural Rules & Habits

    func loadRecentDomains() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let items = self.client.fetchRecentDomains(self.settings, limit: 10)
            DispatchQueue.main.async { self.recentDomains = items }
        }
    }

    func loadRuleSuggestions() {
        let list = client.generateWeeklyRuleSuggestions(settings)
        DispatchQueue.main.async { self.ruleSuggestions = list }
    }

    func executeRuleCommand(_ cmd: String, completion: @escaping (Bool, String) -> Void) {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            do {
                let added = try self.client.applyNaturalRuleCommand(&s, cmd: cmd)
                DispatchQueue.main.async {
                    self.settings = s
                    completion(true, "规则已生效并热重载：\n\(added)")
                }
                self.loadRecentDomains()
            } catch {
                DispatchQueue.main.async { completion(false, error.localizedDescription) }
            }
        }
    }

    private func checkWeeklyHabitSchedule() {
        if settings.lastWeeklySuggestionUtc.isEmpty {
            settings.lastWeeklySuggestionUtc = DateFormatting.todayUtcDateOnly()
            SettingsStore.save(settings)
            return
        }
        if let last = DateFormatting.parseUtc(settings.lastWeeklySuggestionUtc),
           Date().timeIntervalSince(last) >= 7 * 86400 {
            settings.lastWeeklySuggestionUtc = DateFormatting.todayUtcDateOnly()
            SettingsStore.save(settings)
            loadRuleSuggestions()
        }
    }

    func trustCurrentWifi() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let ssid = self.client.getCurrentWifiSsid()
            DispatchQueue.main.async {
                guard !ssid.isEmpty else {
                    self.showToast("当前未检测到 Wi-Fi 连接（可能正在使用有线网）。", isError: true)
                    return
                }
                var cur = self.settings.trustedWifiSsids.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cur.localizedCaseInsensitiveContains(ssid) {
                    cur = cur.isEmpty ? ssid : "\(cur),\(ssid)"
                }
                self.settings.trustedWifiSsids = cur
                self.settings.onDemandWifiDirect = true
                SettingsStore.save(self.settings)
                self.showToast("已信任当前 Wi-Fi「\(ssid)」，连上自动直连，离开自动恢复代理。")
            }
        }
    }

    // MARK: - Privileged macOS System Scripts (osascript Admin Prompt)

    func installLaunchDaemon() {
        runPrivilegedScript("install_daemon.sh", args: "install \"\(AppPaths.daemonBinPath)\" \"\(AppPaths.coreDir)\" \"\(AppPaths.dataDir)\"", successMsg: "macOS 后台守护服务已安装并启动（开机优先拉起 + TUN 全接管）！")
    }

    func disableAllBrowserDoh() {
        runPrivilegedScript("disable_browser_doh.sh", args: "disable", successMsg: "已通过官方策略关闭 Chrome/Edge/Brave/Vivaldi/Firefox 安全 DNS，重启浏览器后立即生效。")
    }

    func disableMacIpv6() {
        runPrivilegedScript("disable_ipv6.sh", args: "disable", successMsg: "已关闭所有活跃网卡 IPv6，彻底消除 IPv6 旁路泄露风险！")
    }

    func setKillSwitchEnabled(_ enable: Bool) {
        let action = enable ? "enable" : "disable"
        let msg = enable
            ? "macOS 内核 pf 极严防泄露锁已开启（保留局域网/Tailscale，任何重启或断流期间零真实 IP 泄露）。"
            : "已关闭 macOS 内核 pf 防泄露锁。"
        runPrivilegedScript("killswitch_pf.sh", args: "\(action) \"\(AppPaths.runtimeConfigPath)\"", successMsg: msg) { [weak self] ok in
            guard let self = self, ok else { return }
            DispatchQueue.main.async {
                self.settings.killSwitchEnabled = enable
                SettingsStore.save(self.settings)
            }
        }
    }

    func optimizeMacNetworkPower() {
        runPrivilegedScript("optimize_network.sh", args: "apply \"\(AppPaths.dataDir)\"", successMsg: "已完成 macOS 防休眠断网优化（已自动备份原始 pmset 配置，可随时还原）。")
    }

    func setMacMiniServerMode(_ enable: Bool) {
        let action = enable ? "apply-server" : "restore"
        let msg = enable
            ? "已启用 Mac mini 7×24 永不休眠服务器模式（永不系统休眠、停电自动开机、关 PowerNap 防网卡切换）。"
            : "已恢复 macOS 标准电源管理设置。"
        runPrivilegedScript("optimize_network.sh", args: "\(action) \"\(AppPaths.dataDir)\"", successMsg: msg) { [weak self] ok in
            guard let self = self, ok else { return }
            DispatchQueue.main.async {
                self.settings.macMiniServerMode = enable
                SettingsStore.save(self.settings)
            }
        }
    }

    func toggleAiIpGuardLock() {
        if settings.aiIpGuardEnabled && !settings.lockedAiExitIp.isEmpty {
            settings.aiIpGuardEnabled = false
            saveSettings(hotReloadIfRunning: true)
            showToast("已关闭 AI 出口 IP 漂移熔断锁")
            return
        }
        let ip = (aiIp != "--" && aiIp != "查询中..." && aiIp != "已被接管") ? aiIp : status.aiExitIp
        guard !ip.isEmpty && ip != "--" else {
            showToast("请先连接并等待 AI 出口 IP 探测完成后再锁定。", isError: true)
            return
        }
        settings.lockedAiExitIp = ip
        settings.aiIpGuardEnabled = true
        saveSettings(hotReloadIfRunning: true)
        showToast("已锁定纯净 AI 出口 IP：\(ip)（若发生漂移将自动熔断保护 Claude）")
    }

    func resetAiIpDrift(updateLockedIp: Bool) {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            self.client.resetAiIpGuard(self.settings, updateLockedIp: updateLockedIp)
            let result = self.client.getDaemonStatus(self.settings)
            DispatchQueue.main.async {
                self.settings = SettingsStore.load()
                self.lastIpFetchKey = ""
                self.showToast(result.aiIpDriftDetected ? result.aiIpDriftMessage : "AI 出口 IP 已复核，熔断已解除",
                               isError: result.aiIpDriftDetected)
            }
            self.refreshStateAsync()
        }
    }

    private func runPrivilegedScript(_ scriptName: String, args: String, successMsg: String, onDone: ((Bool) -> Void)? = nil) {
        let scriptPath = (AppPaths.scriptsDir as NSString).appendingPathComponent(scriptName)
        guard FileManager.default.fileExists(atPath: scriptPath) else {
            showToast("未找到脚本：\(scriptPath)", isError: true)
            onDone?(false)
            return
        }
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let cmd = "/bin/bash \"\(scriptPath)\" \(args)"
            let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", appleScript]
            let errPipe = Pipe()
            p.standardError = errPipe
            do {
                try p.run()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    onDone?(true)
                    self.showToast(successMsg)
                    self.refreshStateAsync()
                    if self.activeTab == 2 { self.runClaudeAuditAsync() }
                } else {
                    onDone?(false)
                    let errTxt = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    if !errTxt.contains("User canceled") && !errTxt.contains("-128") {
                        self.showToast("执行失败：\(errTxt.trimmingCharacters(in: .whitespacesAndNewlines))", isError: true)
                    }
                }
            } catch {
                onDone?(false)
                self.showToast("操作失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    // MARK: - Login Auto-Start (macOS LaunchAgent)

    func ensureLoginAutoStart(_ enable: Bool) {
        let agentsDir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents")
        let plistPath = (agentsDir as NSString).appendingPathComponent("com.careyclash.app.plist")
        if !enable {
            try? FileManager.default.removeItem(atPath: plistPath)
            return
        }
        let exePath = Bundle.main.executablePath ?? CommandLine.arguments[0]
        try? FileManager.default.createDirectory(atPath: agentsDir, withIntermediateDirectories: true)
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>com.careyclash.app</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(exePath)</string>
                <string>--silent</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <false/>
        </dict>
        </plist>
        """
        try? plist.write(toFile: plistPath, atomically: true, encoding: .utf8)
    }

    // MARK: - GitHub Auto Update Check

    func checkForUpdatesAsync(interactive: Bool) {
        let repo = settings.gitHubRepo
        let version = settings.versionLabel
        bgQueue.async { [weak self] in
            guard let self = self,
                  let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("CareyClash-Mac/\(AppSettings.appVersion)", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: req) { data, _, err in
                if let err = err {
                    if interactive { self.showToast("检查更新失败：\(err.localizedDescription)", isError: true) }
                    return
                }
                guard let data = data,
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
                let tag = (obj["tag_name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
                let htmlUrl = (obj["html_url"] as? String) ?? "https://github.com/\(repo)/releases"
                let assets = (obj["assets"] as? [[String: Any]]) ?? []
                let dmgAssetUrl = assets.first(where: {
                    let n = ($0["name"] as? String ?? "").lowercased()
                    return n.hasSuffix(".dmg") && (n.contains("arm64") || n.contains("macos"))
                })?["browser_download_url"] as? String
                let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                if !cleanTag.isEmpty && cleanTag.caseInsensitiveCompare(AppSettings.appVersion) != .orderedSame {
                    DispatchQueue.main.async {
                        let alert = NSAlert()
                        alert.messageText = "发现新版本 \(tag)"
                        alert.informativeText = "当前版本 \(version)。支持无感热升级（保持外网、SSH 与 Tailscale 连接不断线）。"
                        if dmgAssetUrl != nil {
                            alert.addButton(withTitle: "一键无感升级")
                            alert.addButton(withTitle: "前往 GitHub 下载")
                            alert.addButton(withTitle: "稍后")
                            let resp = alert.runModal()
                            if resp == .alertFirstButtonReturn, let dUrl = dmgAssetUrl {
                                self.performSeamlessMacUpgrade(dmgUrl: dUrl, tag: tag)
                            } else if resp == .alertSecondButtonReturn, let u = URL(string: htmlUrl) {
                                NSWorkspace.shared.open(u)
                            }
                        } else {
                            alert.addButton(withTitle: "前往下载")
                            alert.addButton(withTitle: "稍后")
                            if alert.runModal() == .alertFirstButtonReturn, let u = URL(string: htmlUrl) {
                                NSWorkspace.shared.open(u)
                            }
                        }
                    }
                } else if interactive {
                    self.showToast("当前已是最新版本（\(version)）")
                }
            }.resume()
        }
    }

    func performSeamlessMacUpgrade(dmgUrl: String, tag: String) {
        showToast("正在后台下载 \(tag) 安装包（当前代理不断线）...")
        bgQueue.async { [weak self] in
            guard let self = self, let url = URL(string: dmgUrl) else { return }
            let stageDir = (NSTemporaryDirectory() as NSString).appendingPathComponent("careyclash-upgrade-\(UUID().uuidString.prefix(8))")
            let dmgFile = (stageDir as NSString).appendingPathComponent("upgrade.dmg")
            let mountDir = (stageDir as NSString).appendingPathComponent("mnt")
            let stagedApp = (stageDir as NSString).appendingPathComponent("CareyClash.app")
            try? FileManager.default.createDirectory(atPath: mountDir, withIntermediateDirectories: true)

            let sem = DispatchSemaphore(value: 0)
            var dlOk = false
            let task = URLSession.shared.downloadTask(with: url) { tmp, resp, err in
                if err == nil, let tmp = tmp, let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                    try? FileManager.default.moveItem(atPath: tmp.path, toPath: dmgFile)
                    dlOk = FileManager.default.fileExists(atPath: dmgFile)
                }
                sem.signal()
            }
            task.resume()
            _ = sem.wait(timeout: .now() + 180)
            guard dlOk else {
                self.showToast("下载安装包失败，请前往 GitHub 手动下载", isError: true)
                return
            }

            // Mount DMG silently without Finder popup
            let attach = Process()
            attach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            attach.arguments = ["attach", dmgFile, "-nobrowse", "-quiet", "-mountpoint", mountDir]
            try? attach.run(); attach.waitUntilExit()
            defer {
                let det = Process()
                det.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                det.arguments = ["detach", mountDir, "-quiet", "-force"]
                try? det.run(); det.waitUntilExit()
            }
            let srcApp = (mountDir as NSString).appendingPathComponent("CareyClash.app")
            guard FileManager.default.fileExists(atPath: srcApp) else {
                self.showToast("安装包格式异常（未找到 CareyClash.app）", isError: true)
                return
            }
            try? FileManager.default.removeItem(atPath: stagedApp)
            try? FileManager.default.copyItem(atPath: srcApp, toPath: stagedApp)

            // Prefer zero-password root daemon self-upgrade (v1.05+)
            let (ok, msg) = self.client.applyRootSeamlessUpgrade(self.settings, stagedAppPath: stagedApp)
            if ok {
                self.showToast("无感热升级已接管：\(msg)")
                return
            }
            // Fallback for first-time upgrade or non-root daemon: run install_daemon.sh upgrade once with admin privilege
            let daemonSrc = (stagedApp as NSString).appendingPathComponent("Contents/MacOS/CareyClashDaemon")
            let cliSrc = (stagedApp as NSString).appendingPathComponent("Contents/MacOS/careyclash-cli")
            let coreSrc = (stagedApp as NSString).appendingPathComponent("Contents/Resources/Core")
            let script = (stagedApp as NSString).appendingPathComponent("Contents/Resources/Scripts/install_daemon.sh")
            let cmd = "/bin/bash \"\(script)\" upgrade \"\(stagedApp)\" \"\(daemonSrc)\" \"\(cliSrc)\" \"\(coreSrc)\""
            let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
            try? p.run(); p.waitUntilExit()
            if p.terminationStatus == 0 {
                self.showToast("已无感升级到 \(tag)！")
            } else {
                self.showToast("升级已取消或失败（当前连接未受影响）", isError: true)
            }
        }
    }

    // MARK: - AI Agent Control (v1.05)

    func refreshAgentControlState() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let meta = self.client.fetchAgentMeta(self.settings) ?? [:]
            let audits = AuditStore.list(limit: 30)
            let snaps = SnapshotStore.list(limit: 20)
            DispatchQueue.main.async {
                self.agentMeta = meta
                self.agentAuditEntries = audits
                self.agentSnapshots = snaps
            }
        }
    }

    func grantAgentLease(remote: Bool, minutes: Int?) {
        let exp: String
        if let mins = minutes {
            exp = AgentPermission.formatIsoDate(Date().addingTimeInterval(TimeInterval(mins * 60)))
        } else {
            exp = ""
        }
        if remote {
            settings.agentRemoteEnabled = true
            if AgentPermission.parse(settings.agentRemotePermission) == .readOnly {
                settings.agentRemotePermission = AgentPermission.proxyControl.rawValue
            }
            settings.agentRemoteLeaseExpiresAt = exp
        } else {
            settings.agentLocalEnabled = true
            if AgentPermission.parse(settings.agentLocalPermission) == .readOnly {
                settings.agentLocalPermission = AgentPermission.proxyControl.rawValue
            }
            settings.agentLocalLeaseExpiresAt = exp
        }
        saveSettings()
        refreshAgentControlState()
        showToast(minutes == nil ? "已设为常驻写入托管" : "已授权 AI 写入租约 \(minutes!) 分钟")
    }

    func revokeAgentLease(remote: Bool) {
        if remote {
            settings.agentRemotePermission = AgentPermission.readOnly.rawValue
            settings.agentRemoteLeaseExpiresAt = ""
        } else {
            settings.agentLocalPermission = AgentPermission.readOnly.rawValue
            settings.agentLocalLeaseExpiresAt = ""
        }
        saveSettings()
        refreshAgentControlState()
        showToast("已立即收回写入租约，降级为只读模式")
    }

    func rotateRemoteMcpToken() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            if let meta = self.client.rotateAgentToken(self.settings, scope: "remote") {
                DispatchQueue.main.async {
                    self.agentMeta = meta
                    self.showToast("已轮换远程 MCP Bearer Token，旧连接已断开")
                }
            } else {
                self.showToast("请先启动后台守护服务再轮换 Token", isError: true)
            }
        }
    }

    func rollbackToSnapshot(_ snap: AgentSnapshot) {
        guard let data = snap.settingsJson.data(using: .utf8),
              var restored = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            showToast("快照数据解析失败", isError: true)
            return
        }
        // Preserve desktop ACLs
        restored.agentLocalEnabled = settings.agentLocalEnabled
        restored.agentLocalPermission = settings.agentLocalPermission
        restored.agentLocalLeaseExpiresAt = settings.agentLocalLeaseExpiresAt
        restored.agentRemoteEnabled = settings.agentRemoteEnabled
        restored.agentRemotePermission = settings.agentRemotePermission
        restored.agentRemoteLeaseExpiresAt = settings.agentRemoteLeaseExpiresAt
        restored.agentAllowAiNodeChange = settings.agentAllowAiNodeChange
        settings = restored
        saveSettings(hotReloadIfRunning: true)
        AuditStore.append(AgentAuditEntry(channel: "desktop_ui", tool: "careyclash_audit", action: "rollback-apply", dryRun: false, ok: true, summary: "桌面端一键回滚快照 \(snap.id)", snapshotId: snap.id))
        refreshAgentControlState()
        showToast("已回滚到快照 \(snap.id)")
    }

    // MARK: - Backup & Restore (.careybackup compatible with Windows CareyClash!)

    func exportBackup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CareyClash_Backup_\(DateFormatting.todayUtcDateOnly()).careybackup"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            var bundle: [String: String] = [:]
            for fname in ["settings.json", "node_history.json", "habit_stats.json", "traffic_stats.json"] {
                let p = (AppPaths.dataDir as NSString).appendingPathComponent(fname)
                if let txt = try? String(contentsOfFile: p, encoding: .utf8) {
                    bundle[fname == "habit_stats.json" ? "habits.json" : fname] = txt
                }
            }
            if let data = try? JSONSerialization.data(withJSONObject: bundle, options: [.prettyPrinted]) {
                do {
                    try data.write(to: url, options: .atomic)
                    showToast("配置备份已导出：\(url.lastPathComponent)")
                } catch {
                    showToast("导出失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    func importBackup() -> Bool {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let data = try Data(contentsOf: url)
                guard let bundle = (try JSONSerialization.jsonObject(with: data)) as? [String: String] else {
                    showToast("备份文件格式无效", isError: true)
                    return false
                }
                for (fname, content) in bundle {
                    guard ["settings.json", "node_history.json", "habit_stats.json", "habits.json", "traffic_stats.json"].contains(fname) else { continue }
                    let safeName = fname == "habits.json" ? "habit_stats.json" : fname
                    let target = (AppPaths.dataDir as NSString).appendingPathComponent(safeName)
                    try content.write(toFile: target, atomically: true, encoding: .utf8)
                }
                settings = SettingsStore.load()
                if status.coreRunning {
                    saveSettings(restartIfRunning: true)
                } else {
                    refreshStateAsync()
                }
                showToast("备份已成功还原（兼容 Windows 导出包），配置已生效。")
                return true
            } catch {
                showToast("还原失败：\(error.localizedDescription)", isError: true)
            }
        }
        return false
    }

    func openDataFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: AppPaths.dataDir))
    }

    // MARK: - v1.06 NetWatch / Mobile QR / Guarded Config / WARP Actions

    func startNetWatchPolling() {
        refreshNetWatchSnapshotAsync()
        netWatchTimer?.invalidate()
        netWatchTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshNetWatchSnapshotAsync()
        }
    }

    func stopNetWatchPolling() {
        netWatchTimer?.invalidate()
        netWatchTimer = nil
    }

    func refreshNetWatchSnapshotAsync() {
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self, let snap = self.client.fetchNetWatchSnapshot(s) else { return }
            DispatchQueue.main.async { self.netWatchSnapshot = snap }
        }
    }

    func closeNetWatchConnection(id: String) {
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            if self.client.closeNetWatchConnection(s, id: id) {
                self.showToast("已断开该连接")
                self.refreshNetWatchSnapshotAsync()
            }
        }
    }

    func quickAddNetWatchRule(host: String, target: String) {
        let clean = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return }
        if let err = SovereigntyRuleGuard.validateRule(matchType: "DOMAIN-SUFFIX", value: clean, target: target == "{AI}" ? "CareyAI" : (target == "{PROXY}" ? "DOWNLOAD" : target)) {
            showToast(err.message, isError: true)
            return
        }
        settings.customRules.removeAll { $0.lowercased().contains(",\(clean),") }
        settings.customRules.insert("DOMAIN-SUFFIX,\(clean),\(target)", at: 0)
        applyGuardedSettings(reason: "NetWatch 快捷分流：\(clean) -> \(target)")
    }

    func runAiHealthCheckAsync() {
        if isCheckingAiHealth { return }
        isCheckingAiHealth = true
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.client.runAiHealthCheck(s)
            DispatchQueue.main.async {
                self.aiHealthResults = res
                self.isCheckingAiHealth = false
            }
        }
    }

    func runFullDiagnoseAsync(includeTraceroute: Bool = false) {
        if isRunningDiagnose { return }
        isRunningDiagnose = true
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let rep = self.client.runFullDiagnose(s, includeTraceroute: includeTraceroute)
            DispatchQueue.main.async {
                self.fullDiagnoseReport = rep
                if let r = rep, !r.aiHealth.isEmpty { self.aiHealthResults = r.aiHealth }
                self.isRunningDiagnose = false
            }
        }
    }

    func runTracerouteAsync(host: String) {
        if isRunningTraceroute { return }
        isRunningTraceroute = true
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let tr = self.client.runTraceroute(s, host: host)
            DispatchQueue.main.async {
                self.isRunningTraceroute = false
                if tr.ok {
                    self.tracerouteHops = tr.hops
                } else {
                    self.showToast(tr.error ?? "路由追踪失败", isError: true)
                }
            }
        }
    }

    func startMobileQrShareAsync(format: String) {
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            if let info = self.client.startMobileQrShare(s, format: format) {
                DispatchQueue.main.async {
                    self.mobileShareLanUrl = info["lanUrl"] as? String ?? ""
                    self.mobileShareTailscaleUrl = info["tailscaleUrl"] as? String ?? ""
                }
            }
        }
    }

    func stopMobileQrShareAsync() {
        let s = settings
        bgQueue.async { [weak self] in
            self?.client.stopMobileQrShare(s)
        }
    }

    func applyGuardedSettings(reason: String, timeoutSec: Int = 60) {
        let s = settings
        SettingsStore.save(s)
        guard status.serviceReachable && status.coreRunning else {
            saveSettings(hotReloadIfRunning: true)
            showToast("配置已保存")
            return
        }
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.client.applyConfigGuarded(s, reason: reason, timeoutSec: timeoutSec)
            DispatchQueue.main.async {
                if res.ok {
                    self.status.pendingConfirm = res.pending
                    self.showToast("已生效（60 秒确认期内未确认将自动回滚）")
                } else if let err = res.error {
                    self.settings = SettingsStore.load()
                    self.showToast(err, isError: true)
                } else {
                    self.saveSettings(hotReloadIfRunning: true)
                }
            }
            self.refreshStateAsync()
        }
    }

    func confirmPendingConfig() {
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let (ok, msg) = self.client.confirmGuardedConfig(s)
            DispatchQueue.main.async {
                if ok { self.status.pendingConfirm = nil }
                self.showToast(msg.isEmpty ? "已确认保留配置" : msg, isError: !ok)
            }
            self.refreshStateAsync()
        }
    }

    func rollbackPendingConfig() {
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let (ok, msg) = self.client.rollbackGuardedConfig(s)
            DispatchQueue.main.async {
                self.settings = SettingsStore.load()
                if ok { self.status.pendingConfirm = nil }
                self.showToast(msg.isEmpty ? "已回滚到原配置" : msg, isError: !ok)
            }
            self.refreshStateAsync()
        }
    }

    func refreshWarpStatusAsync() {
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self, let st = self.client.fetchWarpStatus(s) else { return }
            DispatchQueue.main.async { self.warpStatus = st }
        }
    }

    func registerWarpAsync(endpoint: String) {
        if isWarpBusy { return }
        isWarpBusy = true
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.client.registerWarp(s, endpoint: endpoint)
            DispatchQueue.main.async {
                self.isWarpBusy = false
                let ok = (res?["ok"] as? Bool) ?? false
                let msg = (res?["message"] as? String) ?? ((res?["error"] as? [String: Any])?["message"] as? String) ?? (ok ? "注册成功" : "注册失败")
                self.showToast(msg, isError: !ok)
                self.refreshWarpStatusAsync()
                self.refreshStateAsync()
            }
        }
    }

    func toggleWarpAsync(enabled: Bool, mode: String, endpoint: String) {
        if isWarpBusy { return }
        isWarpBusy = true
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.client.toggleWarp(s, enabled: enabled, mode: mode, endpoint: endpoint)
            DispatchQueue.main.async {
                self.isWarpBusy = false
                let ok = (res?["ok"] as? Bool) ?? false
                if ok {
                    self.settings = SettingsStore.load()
                    if let res = res { self.warpStatus = res }
                }
                let msg = (res?["message"] as? String) ?? ((res?["error"] as? [String: Any])?["message"] as? String) ?? (ok ? "WARP 状态已更新" : "操作失败")
                self.showToast(msg, isError: !ok)
                self.refreshStateAsync()
            }
        }
    }

    func testWarpAsync() {
        if isWarpBusy { return }
        isWarpBusy = true
        let s = settings
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.client.testWarp(s)
            DispatchQueue.main.async {
                self.isWarpBusy = false
                let ok = (res?["endpointResolvable"] as? Bool) ?? false
                let ms = (res?["probeMs"] as? Int) ?? 0
                let ep = (res?["endpoint"] as? String) ?? s.warpEndpoint
                self.showToast(ok ? "WARP 节点可达：\(ep)（\(ms)ms）" : "WARP 节点不可达：\(ep)", isError: !ok)
            }
        }
    }
}
