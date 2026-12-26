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

    var onTrayStateChanged: ((_ connected: Bool, _ connecting: Bool) -> Void)?
    var onShowUnstableAlert: ((_ status: DaemonStatus, _ defaultTw: String, _ twDelay: Int, _ top5: [RecommendedNode]) -> Void)?
    var onRequestOpenPanel: (() -> Void)?

    private var pollTimer: Timer?
    private let bgQueue = DispatchQueue(label: "com.careyclash.app.bg", attributes: .concurrent)
    private var lastIpFetchKey = ""
    private var ipFetchInFlight = false
    private var lastHandledAlertId = ""
    private var suppressAlertsUntil = Date.distantPast
    private var startupAuditDone = false

    var isDark: Bool {
        settings.themeMode.caseInsensitiveCompare("dark") == .orderedSame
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
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let s = self.settings
            let st = self.client.getDaemonStatus(s)

            var fetchedNodes: [ProxyNodeInfo] = []
            var fetchedAiNodes: [ProxyNodeInfo] = []
            var grp = self.activeGroup
            var cur = self.currentNode
            var curAi = self.currentAiNode

            if st.coreRunning {
                let nRes = self.client.fetchNodes(s)
                fetchedNodes = nRes.nodes
                grp = nRes.activeGroup
                cur = nRes.currentSelected
                let aiRes = self.client.fetchAiGroupNodes(s)
                fetchedAiNodes = aiRes.nodes
                curAi = aiRes.currentAiSelected
            }

            if fetchedNodes.isEmpty || fetchedAiNodes.isEmpty {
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
                if !fetchedAiNodes.isEmpty {
                    self.aiNodes = fetchedAiNodes
                    self.currentAiNode = curAi
                }
                if !fetchedNodes.isEmpty {
                    self.activeGroup = grp
                    self.currentNode = cur
                    self.nodes = fetchedNodes
                }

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

    // MARK: - Node Selection, Delay Test & Private US Quota Button

    func selectNode(_ nodeName: String) {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            if self.status.coreRunning {
                self.client.selectGroupNode(&s, groupName: self.activeGroup, nodeName: nodeName, isAiGroup: false)
            } else {
                s.lastSelectedNode = nodeName
                SettingsStore.save(s)
            }
            DispatchQueue.main.async {
                self.settings = s
                self.currentNode = nodeName
                self.lastIpFetchKey = ""
            }
            self.refreshStateAsync()
        }
    }

    func selectAiNode(_ nodeName: String) {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            if self.status.coreRunning {
                self.client.selectGroupNode(&s, groupName: s.aiGroupName, nodeName: nodeName, isAiGroup: true)
            } else {
                s.aiSelectedNode = nodeName
                SettingsStore.save(s)
            }
            DispatchQueue.main.async {
                self.settings = s
                self.currentAiNode = nodeName
                self.lastIpFetchKey = ""
            }
            self.refreshStateAsync()
        }
    }

    /// Private Edition Feature: Toggle US 200G monthly quota exhausted (switches to SG for current month, auto-returns US on 1st of next month)
    func toggleUsQuotaExhaustedMonth() {
        let curExhausted = ConfigBuilder.isUsQuotaExhaustedThisMonth(settings)
        settings.usQuotaExhaustedMonth = curExhausted ? "" : DateFormatting.currentYearMonth()
        SettingsStore.save(settings)

        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            let target: String?
            if !curExhausted {
                target = self.aiNodes.first(where: { NodeScorer.isSingaporeNode($0.name) })?.name
            } else {
                target = self.aiNodes.first(where: { NodeScorer.isUsNode($0.name) })?.name
            }
            if let t = target, !t.isEmpty {
                if self.status.coreRunning {
                    self.client.selectGroupNode(&s, groupName: s.aiGroupName, nodeName: t, isAiGroup: true)
                } else {
                    s.aiSelectedNode = t
                    SettingsStore.save(s)
                }
                DispatchQueue.main.async {
                    self.settings = s
                    self.currentAiNode = t
                    self.lastIpFetchKey = ""
                }
            }
            self.showToast(curExhausted ? "已恢复美国节点主用" : "已标记本月美国 200G 超额，已切新加坡（次月 1 号开机自动回切美国）")
            self.refreshStateAsync()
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

    func setCurrentAsPreferredNode() {
        guard !currentNode.isEmpty else { return }
        settings.defaultTaiwanNode = currentNode
        SettingsStore.save(settings)
        showToast("已将「\(currentNode)」设为首选节点")
    }

    func selectBestTaiwanNode() {
        guard status.coreRunning, !nodes.isEmpty else { return }
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            var s = self.settings
            var twDelays: [String: Int] = [:]
            for n in self.nodes where !n.isGroup && NodeScorer.isTaiwanNode(n.name) {
                twDelays[n.name] = self.client.testNodeDelay(s, nodeName: n.name)
            }
            NodeHistoryStore.recordBatch(twDelays, source: "ui_tw")
            let histDb = NodeHistoryStore.load()
            var bestTw = ""
            var bestScore = Int.max
            for (k, v) in twDelays where v > 0 {
                let stats = NodeHistoryStore.getTenDayStats(histDb, nodeName: k)
                let sc = NodeScorer.computeTaiwanScore(currentDelay: v, stats: stats)
                if sc < bestScore { bestScore = sc; bestTw = k }
            }
            if !bestTw.isEmpty {
                s.defaultTaiwanNode = bestTw
                self.client.selectGroupNode(&s, groupName: self.activeGroup, nodeName: bestTw, isAiGroup: false)
                DispatchQueue.main.async {
                    self.settings = s
                    self.currentNode = bestTw
                }
                self.refreshStateAsync()
                self.runClaudeAuditAsync()
            } else {
                self.showToast("未检测到可用台湾节点，请在节点列表手动选择。", isError: true)
            }
        }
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
        guard st.isUnstable, !st.alertId.isEmpty else { return }
        if st.alertId == lastHandledAlertId { return }
        if Date() < suppressAlertsUntil { return }

        lastHandledAlertId = st.alertId
        pinnedTop5 = st.recommendedNodes
        let twNode = !st.defaultTaiwanNode.isEmpty ? st.defaultTaiwanNode : getEffectiveDefaultTaiwanNode()
        let twDelay = st.defaultTaiwanDelay > 0 ? st.defaultTaiwanDelay : (nodes.first(where: { $0.name == twNode })?.delay ?? -1)
        onShowUnstableAlert?(st, twNode, twDelay, pinnedTop5)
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
            SettingsStore.save(settings)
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
        SettingsStore.save(settings)
        showToast("已锁定纯净 AI 出口 IP：\(ip)（若发生漂移将自动熔断保护 Claude）")
    }

    func resetAiIpDrift(updateLockedIp: Bool) {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            self.client.resetAiIpGuard(self.settings, updateLockedIp: updateLockedIp)
            DispatchQueue.main.async {
                self.settings = SettingsStore.load()
                self.lastIpFetchKey = ""
                self.showToast(updateLockedIp ? "已更新锁定出口 IP 并解除 AI 通道熔断" : "已切回原 AI 节点并解除熔断，正在复核 IP")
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
        let repo = settings.gitHubRepo.isEmpty ? "xg2008/CareyClash" : settings.gitHubRepo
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
                let cleanTag = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                if !cleanTag.isEmpty && cleanTag.caseInsensitiveCompare(AppSettings.appVersion) != .orderedSame {
                    DispatchQueue.main.async {
                        let alert = NSAlert()
                        alert.messageText = "发现新版本 \(tag)"
                        alert.informativeText = "当前版本 v\(AppSettings.appVersion)，是否前往 GitHub Releases 下载？"
                        alert.addButton(withTitle: "前往下载")
                        alert.addButton(withTitle: "稍后")
                        if alert.runModal() == .alertFirstButtonReturn, let u = URL(string: htmlUrl) {
                            NSWorkspace.shared.open(u)
                        }
                    }
                } else if interactive {
                    self.showToast("当前已是最新版本（v\(AppSettings.appVersion) \(AppSettings.editionTag)）")
                }
            }.resume()
        }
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
                    bundle[fname] = txt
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
                    let safeName = (fname as NSString).lastPathComponent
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
}
