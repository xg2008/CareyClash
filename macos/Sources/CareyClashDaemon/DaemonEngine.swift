import Foundation
import Network
import CareyClashShared

final class DaemonEngine {
    private let coreLock = NSLock()
    private let alertLock = NSLock()
    private let stateLock = NSLock()
    private let logLock = NSLock()

    private var coreProcess: Process?
    private var adoptedCorePid: Int32 = 0
    private var stopping = false
    lazy var agentControl: AgentControlEngine = AgentControlEngine(engine: self)
    lazy var netWatch: NetWatchService = NetWatchService(engine: self)
    lazy var mobileShare: MobileQrShareServer = MobileQrShareServer()
    lazy var guardedConfig: GuardedConfigManager = GuardedConfigManager(engine: self)
    lazy var warpControl: WarpRuntimeController = WarpRuntimeController(engine: self)
    private var shouldRunCore = true
    private var healingInProgress = false
    private var lastHealDate = Date.distantPast
    private var lastHealTime = "--:--"
    private var lastHealReason = "待命"
    private var healCount = 0
    private var healthState = "idle"
    private var lastError = ""

    private var isUnstable = false
    private var unstableMessage = ""
    private var alertId = ""
    private var defaultTaiwanDelay = -1
    private var activeAiNode = ""
    private var activeWifiSsid = ""
    private var wifiBypassActive = false
    private let aiSelectionLock = NSLock()
    private var recommendedNodes: [RecommendedNode] = []
    private var connLastBytes: [String: Int64] = [:]

    // v1.02 Dual-Probe, AI IP Guard, Log Rotation & Daily Hygiene
    private var aiHealthy = true
    private var aiExitIp = "--"
    private var aiIpDriftDetected = false
    private var aiIpDriftMessage = ""
    private var lastAiProbeDate = Date.distantPast
    private var lastHygieneDateStr = ""
    private var logWriteCounter = 0

    private var watchdogTimer: DispatchSourceTimer?
    private var habitTimer: DispatchSourceTimer?
    private var wakeDetectorTimer: DispatchSourceTimer?
    private var sovereigntyTimer: DispatchSourceTimer?
    private var lastTakeoverReason = ""
    private var takeoverCount = 0
    private var lastWallClock = Date()
    private var pathMonitor: NWPathMonitor?
    private let monitorQueue = DispatchQueue(label: "com.careyclash.daemon.netmon")
    private let workQueue = DispatchQueue(label: "com.careyclash.daemon.work", attributes: .concurrent)

    func start() {
        stopping = false
        _ = agentControl.tokens.localToken()
        log("CareyClashDaemon starting (boot-first dual-channel protection)...")

        startNetworkMonitor()
        startWakeDetector()

        workQueue.async { [weak self] in
            guard let self = self else { return }
            var settings = SettingsStore.load()
            ConfigBuilder.ensureBuiltInSubscription(&settings)
            if self.tryAdoptSeamlessUpgradeCore(settings) {
                self.checkWifiOnDemand(settings)
                return
            }
            if FileManager.default.isExecutableFile(atPath: AppPaths.coreBinPath) {
                self.shouldRunCore = true
                do {
                    try self.startCoreInternal(settings)
                    _ = self.waitForControllerReady(settings, maxWaitMs: 8000)
                    self.ensureDefaultTaiwanNodeSelected(&settings)
                    self.ensureDefaultAiNodeSelected(&settings)
                    self.checkWifiOnDemand(settings)
                } catch {
                    self.lastError = error.localizedDescription
                    self.log("Auto-start error: \(error.localizedDescription)")
                }
            } else {
                self.log("Mihomo binary not found at \(AppPaths.coreBinPath)")
            }
        }

        let wd = DispatchSource.makeTimerSource(queue: workQueue)
        wd.schedule(deadline: .now() + 20, repeating: 20)
        wd.setEventHandler { [weak self] in self?.onWatchdogTick() }
        wd.resume()
        watchdogTimer = wd

        // Elevate daemon scheduling priority when running as root LaunchDaemon
        if geteuid() == 0 {
            _ = setpriority(PRIO_PROCESS, 0, -8)
        }

        let ht = DispatchSource.makeTimerSource(queue: workQueue)
        ht.schedule(deadline: .now() + 45, repeating: 60)
        ht.setEventHandler { [weak self] in self?.onHabitSampleTick() }
        ht.resume()
        habitTimer = ht

        let st = DispatchSource.makeTimerSource(queue: workQueue)
        st.schedule(deadline: .now() + 6, repeating: 5)
        st.setEventHandler { [weak self] in self?.onSovereigntyGuardTick() }
        st.resume()
        sovereigntyTimer = st
    }

    func stop() {
        stopping = true
        log("CareyClashDaemon stopping...")
        watchdogTimer?.cancel(); watchdogTimer = nil
        habitTimer?.cancel(); habitTimer = nil
        wakeDetectorTimer?.cancel(); wakeDetectorTimer = nil
        sovereigntyTimer?.cancel(); sovereigntyTimer = nil
        pathMonitor?.cancel(); pathMonitor = nil
        mobileShare.stop()
        warpControl.stopUsque()
        if shouldPreserveCoreForUpgrade() {
            let livePid = currentLiveCorePid()
            log("Seamless upgrade handoff active: preserving live mihomo PID \(livePid) without tearing down TUN/proxy/pf.")
            return
        }
        stopCoreInternal()
    }

    // MARK: - Network & Sleep/Wake Monitoring

    private func startNetworkMonitor() {
        let mon = NWPathMonitor()
        var firstUpdate = true
        mon.pathUpdateHandler = { [weak self] path in
            guard let self = self, !self.stopping, self.shouldRunCore else { return }
            if firstUpdate {
                firstUpdate = false
                return
            }
            let settings = SettingsStore.load()
            self.workQueue.asyncAfter(deadline: .now() + 1.2) {
                self.checkWifiOnDemand(settings)
            }
            if settings.autoHealEnabled {
                let reason = path.status == .satisfied ? "网络接口变更自愈" : "网络波动巡检"
                self.triggerHealAsync(reason: reason, delayMs: 1500)
            }
        }
        mon.start(queue: monitorQueue)
        pathMonitor = mon
    }

    private func startWakeDetector() {
        lastWallClock = Date()
        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            guard let self = self, !self.stopping else { return }
            let now = Date()
            let gap = now.timeIntervalSince(self.lastWallClock)
            self.lastWallClock = now
            // Wall-clock jumped > 18s during a 5s interval => system woke from sleep
            if gap > 18.0 {
                let settings = SettingsStore.load()
                if settings.autoHealEnabled && self.shouldRunCore {
                    self.log("Detected macOS wake from sleep (gap \(Int(gap))s)")
                    self.triggerHealAsync(reason: "休眠唤醒自动巡检", delayMs: 1500)
                }
            }
        }
        timer.resume()
        wakeDetectorTimer = timer
    }

    // MARK: - API Actions

    func getStatus() -> DaemonStatus {
        let settings = SettingsStore.load()
        var st = DaemonStatus()
        stateLock.lock()
        st.downloadRecovery = recoveryMessage
        stateLock.unlock()
        st.serviceReachable = true
        coreLock.lock()
        let pid = currentLiveCorePidUnlocked()
        let running = pid > 0
        coreLock.unlock()

        st.coreRunning = running
        st.corePid = pid
        st.tunEnabled = settings.tunEnabled
        st.autoHealEnabled = settings.autoHealEnabled
        st.mode = settings.mode
        st.primaryGroup = settings.primaryGroupName
        st.aiGroup = settings.aiGroupName

        stateLock.lock()
        st.activeAiNode = activeAiNode
        st.activeWifiSsid = activeWifiSsid
        st.wifiBypassActive = wifiBypassActive
        st.lastHealTime = lastHealTime
        st.lastHealReason = lastHealReason
        st.healCount = healCount
        st.healthState = running ? healthState : "stopped"
        st.lastError = lastError
        st.defaultTaiwanDelay = defaultTaiwanDelay
        st.aiHealthy = aiHealthy
        st.aiExitIp = aiExitIp
        st.aiIpDriftDetected = aiIpDriftDetected
        st.aiIpDriftMessage = aiIpDriftMessage
        st.lastTakeoverReason = lastTakeoverReason
        st.takeoverCount = takeoverCount
        stateLock.unlock()

        st.killSwitchActive = FileManager.default.fileExists(atPath: "/Library/Application Support/CareyClash/data/killswitch.active")
        st.defaultTaiwanNode = settings.defaultTaiwanNode

        alertLock.lock()
        st.isUnstable = isUnstable
        st.unstableMessage = unstableMessage
        st.alertId = alertId
        st.recommendedNodes = recommendedNodes
        alertLock.unlock()

        // v1.06 runtime fields
        st.pendingConfirm = guardedConfig.currentStatus()
        st.warpEnabled = settings.warpEmergencyEnabled
        st.warpMode = settings.warpMode
        st.warpRegistered = WarpCredentialsStore.load()?.isValid == true
        st.netwatchAnomalyCount = netWatch.cachedAnomalyCount
        return st
    }

    func apiStart() throws {
        var settings = SettingsStore.load()
        shouldRunCore = true
        ConfigBuilder.ensureBuiltInSubscription(&settings)
        try startCoreInternal(settings)
        workQueue.async { [weak self] in
            guard let self = self else { return }
            var bg = settings
            _ = self.waitForControllerReady(bg, maxWaitMs: 8000)
            self.ensureDefaultTaiwanNodeSelected(&bg)
            self.ensureDefaultAiNodeSelected(&bg)
            self.checkWifiOnDemand(bg)
        }
    }

    func apiStop() {
        shouldRunCore = false
        stopCoreInternal()
        clearUnstableAlert()
        stateLock.lock()
        healthState = "stopped"
        stateLock.unlock()
    }

    func apiRestart() throws {
        var settings = SettingsStore.load()
        shouldRunCore = true
        ConfigBuilder.rebuildFromSaved(&settings)
        refreshKillSwitchIfActive()
        stopCoreInternal()
        usleep(250_000)
        try startCoreInternal(settings)
        workQueue.async { [weak self] in
            guard let self = self else { return }
            var bg = settings
            _ = self.waitForControllerReady(bg, maxWaitMs: 8000)
            self.ensureDefaultTaiwanNodeSelected(&bg)
            self.ensureDefaultAiNodeSelected(&bg)
            self.checkWifiOnDemand(bg)
        }
    }

    /// Zero-downtime hot reload via Mihomo PUT /configs?force=true (eliminates restart leak window!)
    func apiReload() throws {
        var settings = SettingsStore.load()
        ConfigBuilder.rebuildFromSaved(&settings)
        refreshKillSwitchIfActive()
        guard isCoreProcessAlive() else {
            try apiRestart()
            return
        }
        let bodyObj = ["path": AppPaths.runtimeConfigPath]
        if let data = try? JSONSerialization.data(withJSONObject: bodyObj),
           let body = String(data: data, encoding: .utf8),
           loopbackHttp(method: "PUT", port: settings.controllerPort, path: "/configs?force=true", body: body, secret: settings.controllerSecret, timeoutSec: 4.0) != nil {
            log("Mihomo config hot-reloaded cleanly (0ms TUN leak window)")
            workQueue.async { [weak self] in
                guard let self = self else { return }
                var bg = settings
                self.ensureDefaultTaiwanNodeSelected(&bg)
                self.ensureDefaultAiNodeSelected(&bg)
            }
            return
        }
        log("Hot-reload fallback -> full restart")
        try apiRestart()
    }

    func apiAiGuardReset(updateLockedIp: Bool) {
        var settings = SettingsStore.load()
        stateLock.lock()
        let currentIp = aiExitIp
        aiIpDriftDetected = false
        aiIpDriftMessage = ""
        stateLock.unlock()

        if updateLockedIp && !currentIp.isEmpty && currentIp != "--" {
            settings.lockedAiExitIp = currentIp
            SettingsStore.save(settings)
            log("AI IP Guard updated locked IP -> \(currentIp)")
        }
        ensureDefaultAiNodeSelected(&settings)
        log("AI IP Guard circuit breaker reset.")
    }

    private func refreshKillSwitchIfActive() {
        let flag = "/Library/Application Support/CareyClash/data/killswitch.active"
        guard FileManager.default.fileExists(atPath: flag) else { return }
        let script = (AppPaths.scriptsDir as NSString).appendingPathComponent("killswitch_pf.sh")
        if FileManager.default.isExecutableFile(atPath: script) {
            _ = Self.runQuickCommand("/bin/bash", [script, "refresh-proxies", AppPaths.runtimeConfigPath])
        }
    }

    func apiHeal() {
        if shouldRunCore {
            triggerHealAsync(reason: "主动触发网络巡检", delayMs: 100)
        }
    }

    func apiDismissAlert() {
        clearUnstableAlert()
        stateLock.lock()
        healthState = "ok"
        stateLock.unlock()
    }

    // MARK: - Watchdog & Auto-Heal

    private func onWatchdogTick() {
        guard !stopping, shouldRunCore else { return }
        stateLock.lock()
        let busy = healingInProgress
        stateLock.unlock()
        if busy { return }

        var settings = SettingsStore.load()
        if !isCoreProcessAlive() {
            log("Watchdog detected mihomo exit. Restarting...")
            do {
                try startCoreInternal(settings)
                _ = waitForControllerReady(settings, maxWaitMs: 8000)
                ensureDefaultTaiwanNodeSelected(&settings)
                ensureDefaultAiNodeSelected(&settings)
                recordHeal("内核异常自动拉起")
            } catch {
                log("Watchdog restart failed: \(error.localizedDescription)")
            }
            return
        }

        checkWifiOnDemand(settings)
        sampleTrafficStats(settings)
        runDailyIdleHygieneIfDue(settings)

        // Independent low-frequency AI Channel Probe + IP Drift Guard (every 60s)
        if !wifiBypassActive && Date().timeIntervalSince(lastAiProbeDate) >= 60.0 {
            lastAiProbeDate = Date()
            probeAiChannelAndIpGuard(settings)
        }

        guard settings.autoHealEnabled else { return }

        if !probeController(settings) {
            triggerHealAsync(reason: "内核无响应自愈", delayMs: 200)
            return
        }

        if wifiBypassActive { return }

        checkDownloads(settings)
    }

    private var recovery = DownloadRecovery()
    private let recoveryLock = NSLock()
    private var recoveryMessage = ""
    private var candidateOffset = 0

    func apiRetryDownload() {
        workQueue.async { [weak self] in self?.checkDownloads(SettingsStore.load(), manual: true) }
    }

    private func currentDownload(_ s: AppSettings) -> String? {
        let name = s.primaryGroupName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        guard let json = loopbackHttp(method: "GET", port: s.controllerPort, path: "/proxies/\(name)", body: nil, secret: s.controllerSecret, timeoutSec: 2),
              let group = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              group["type"] as? String == "Selector" else { return nil }
        return group["now"] as? String
    }

    func emergency(method: String, path: String, body: [String: String]) -> (Int, [String: Any]) {
        let s = SettingsStore.load(), group = s.primaryGroupName
        guard shouldRunCore, !stopping, !wifiBypassActive, group != "GLOBAL", group != s.aiGroupName,
              !group.isEmpty, s.mode.lowercased() == "rule", let current = currentDownload(s) else { return (409, [:]) }
        if method == "GET", path == "/emergency/status" {
            return (200, ["group": group, "current": current, "downloadRecovery": getStatus().downloadRecovery ?? ""])
        }
        let nodes = fetchGroupNodes(s, targetGroup: group)
        if method == "GET", path == "/emergency/nodes" { return (200, ["nodes": nodes]) }
        guard method == "POST", ["/emergency/switch", "/emergency/switch-node", "/emergency/failover"].contains(path) else { return (404, [:]) }
        guard ["primary", group].contains(body["group"] ?? "primary"), nodes.contains(current) else { return (403, [:]) }
        guard recoveryLock.try() else { return (409, [:]) }
        defer { recoveryLock.unlock() }
        var target = body["node"] ?? ""
        if path == "/emergency/failover" {
            let choices = nodes.filter { $0 != current && $0 != recovery.origin }.sorted {
                DownloadRecovery.rank($0, relativeTo: current) < DownloadRecovery.rank($1, relativeTo: current)
            }
            guard let next = choices.prefix(12).first(where: { testSingleDelay(s, nodeName: $0) > 0 }) else { return (503, [:]) }
            target = next
        }
        let latest = SettingsStore.load()
        guard nodes.contains(target), target != current, latest.primaryGroupName == group, latest.aiGroupName != group,
              latest.defaultDownloadNode == s.defaultDownloadNode, !stopping, shouldRunCore, currentDownload(s) == current,
              selectProxyInMihomo(s, groupName: group, nodeName: target), currentDownload(s) == target else { return (409, [:]) }
        if path == "/emergency/failover" {
            recovery.switched(from: current, to: target, pin: s.defaultDownloadNode, at: ProcessInfo.processInfo.systemUptime)
        } else {
            recovery = DownloadRecovery()
        }
        stateLock.lock()
        recoveryMessage = recovery.temporary.isEmpty ? "" : "下载临时避险  \(recovery.origin) → \(target)"
        stateLock.unlock()
        return (200, ["ok": true, "group": group, "previous": current, "current": target])
    }

    private func checkDownloads(_ s: AppSettings, manual: Bool = false) {
        guard recoveryLock.try() else { return }
        defer { recoveryLock.unlock() }
        let group = s.primaryGroupName
        guard shouldRunCore, !stopping, !wifiBypassActive, s.mode.lowercased() == "rule",
              group != s.aiGroupName, group != "GLOBAL", !group.isEmpty,
              let current = currentDownload(s) else { return }
        let nodes = fetchGroupNodes(s, targetGroup: group)
        guard !nodes.isEmpty else { return }
        guard nodes.contains(current) else {
            recovery = DownloadRecovery()
            stateLock.lock(); recoveryMessage = ""; stateLock.unlock()
            return
        }
        func healthy(_ node: String) -> Bool {
            testSingleDelay(s, nodeName: node, url: "https://cp.cloudflare.com/generate_204") > 0 ||
            testSingleDelay(s, nodeName: node, url: "https://www.gstatic.com/generate_204") > 0
        }
        let action = recovery.tick(current: current, pin: s.defaultDownloadNode,
                                   now: ProcessInfo.processInfo.systemUptime, manual: manual, healthy: healthy)
        defer {
            stateLock.lock()
            recoveryMessage = recovery.temporary.isEmpty ? "" : "下载临时避险  \(recovery.origin) → \(recovery.temporary)"
            stateLock.unlock()
        }
        var target = recovery.origin
        switch action {
        case .wait:
            candidateOffset = 0
            return
        case .findBackup:
            let base = target.isEmpty ? current : target
            let choices = nodes.filter { $0 != current && $0 != base }.sorted {
                DownloadRecovery.rank($0, relativeTo: base) < DownloadRecovery.rank($1, relativeTo: base)
            }
            guard !choices.isEmpty else { return }
            target = ""
            for _ in 0..<min(3, choices.count) {
                let candidate = choices[candidateOffset % choices.count]
                candidateOffset += 1
                if healthy(candidate) { target = candidate; break }
            }
        case .restore: break
        }
        let latest = SettingsStore.load()
        guard nodes.contains(target), latest.primaryGroupName == group, latest.aiGroupName != group,
              latest.defaultDownloadNode == s.defaultDownloadNode, latest.lastSelectedNode == s.lastSelectedNode,
              latest.mode == s.mode, (manual || latest.autoHealEnabled), !stopping, shouldRunCore,
              !wifiBypassActive, currentDownload(s) == current,
              selectProxyInMihomo(s, groupName: group, nodeName: target), currentDownload(s) == target else { return }
        candidateOffset = 0
        if action == .restore {
            recovery = DownloadRecovery()
            recordHeal("下载通道已恢复至 \(target)")
        } else {
            recovery.switched(from: current, to: target, pin: s.defaultDownloadNode, at: ProcessInfo.processInfo.systemUptime)
            recordHeal("下载临时避险至 \(target)")
        }
        clearUnstableAlert()
    }

    private func triggerHealAsync(reason: String, delayMs: Int) {
        stateLock.lock()
        if healingInProgress || Date().timeIntervalSince(lastHealDate) < 8.0 {
            stateLock.unlock()
            return
        }
        healingInProgress = true
        healthState = "healing"
        stateLock.unlock()

        workQueue.async { [weak self] in
            guard let self = self else { return }
            defer {
                self.stateLock.lock()
                self.healingInProgress = false
                self.stateLock.unlock()
            }
            if delayMs > 0 { usleep(useconds_t(delayMs * 1000)) }
            guard !self.stopping, self.shouldRunCore else { return }

            var settings = SettingsStore.load()
            self.log("Auto-Heal started: \(reason)")

            if !self.isCoreProcessAlive() {
                try? self.startCoreInternal(settings)
                _ = self.waitForControllerReady(settings, maxWaitMs: 8000)
                self.ensureDefaultTaiwanNodeSelected(&settings)
                self.ensureDefaultAiNodeSelected(&settings)
            }

            if self.probeInternetViaProxy(settings) {
                self.stateLock.lock()
                self.healthState = "ok"
                self.stateLock.unlock()
                self.clearUnstableAlert()
                self.recordHeal(reason)
                return
            }

            self.log("Route probe fluctuated; handled silently by background auto-recovery (node recommendation popup disabled).")
            self.clearUnstableAlert()
            self.recordHeal("后台静默避险监测中")
            self.stateLock.lock()
            self.healthState = "ok"
            self.stateLock.unlock()
        }
    }

    private func clearUnstableAlert() {
        alertLock.lock()
        isUnstable = false
        unstableMessage = ""
        alertLock.unlock()
    }

    private func recordHeal(_ reason: String) {
        stateLock.lock()
        lastHealDate = Date()
        lastHealTime = DateFormatting.nowLocalTimeString()
        lastHealReason = reason
        healCount += 1
        stateLock.unlock()
    }

    // MARK: - Fast Connect & Node Scoring

    private func ensureDefaultTaiwanNodeSelected(_ settings: inout AppSettings) {
        let candidates = fetchGroupNodes(settings, targetGroup: settings.primaryGroupName)
        guard !candidates.isEmpty else { return }
        recoveryLock.lock()
        let temporary = recovery.preferred == settings.defaultDownloadNode ? recovery.temporary : ""
        recoveryLock.unlock()
        if !temporary.isEmpty, candidates.contains(temporary), settings.primaryGroupName != settings.aiGroupName,
           settings.primaryGroupName != "GLOBAL" {
            selectProxyInMihomo(settings, groupName: settings.primaryGroupName, nodeName: temporary)
            return
        }
        let taiwanNodes = candidates.filter { NodeScorer.isTaiwanNode($0) }

        if NodeScorer.isInfoNode(settings.defaultTaiwanNode) { settings.defaultTaiwanNode = "" }
        if NodeScorer.isInfoNode(settings.lastSelectedNode) { settings.lastSelectedNode = "" }

        var target = ""
        let explicit = candidates.contains(settings.defaultDownloadNode)
        if explicit {
            target = settings.defaultDownloadNode
            settings.defaultTaiwanNode = target
        } else if !settings.lastSelectedNode.isEmpty && candidates.contains(settings.lastSelectedNode) {
            target = settings.lastSelectedNode
        } else if settings.lockTaiwanDefault && !settings.defaultTaiwanNode.isEmpty && candidates.contains(settings.defaultTaiwanNode) {
            target = settings.defaultTaiwanNode
        } else if settings.lockTaiwanDefault && !taiwanNodes.isEmpty {
            target = taiwanNodes[0]
        } else {
            target = candidates[0]
        }

        guard SettingsStore.load().defaultDownloadNode == settings.defaultDownloadNode,
              selectProxyInMihomo(settings, groupName: settings.primaryGroupName, nodeName: target) else { return }
        let quickDelay = testSingleDelay(settings, nodeName: target)

        if explicit || NodeScorer.isTaiwanNode(target) {
            stateLock.lock()
            defaultTaiwanDelay = quickDelay > 0 ? quickDelay : -1
            stateLock.unlock()
        }
        settings.lastSelectedNode = target
        // The delay test may finish after the user picked another default.
        var latest = SettingsStore.load()
        if latest.defaultDownloadNode == settings.defaultDownloadNode {
            latest.lastSelectedNode = target
            latest.primaryGroupName = settings.primaryGroupName
            SettingsStore.save(latest)
        }
        if quickDelay > 0 {
            NodeHistoryStore.recordSingle(nodeName: target, delayMs: quickDelay, success: true, source: "fast_boot_tw")
        }
        log("Fast-connect active download node: \(target) (\(quickDelay)ms)")

        if settings.lockTaiwanDefault && taiwanNodes.count > 1 {
            let activeTarget = target
            let bgSettings = settings
            workQueue.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                guard let self = self, !self.stopping, self.isCoreProcessAlive() else { return }
                var bgDelays: [String: Int] = [:]
                for tw in taiwanNodes where tw != activeTarget {
                    if self.stopping { return }
                    bgDelays[tw] = self.testSingleDelay(bgSettings, nodeName: tw)
                }
                if !bgDelays.isEmpty {
                    NodeHistoryStore.recordBatch(bgDelays, source: "bg_boot_tw")
                }
            }
        }
    }

    private func ensureDefaultAiNodeSelected(_ settings: inout AppSettings) {
        let aiGroup = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        let aiNodes = fetchGroupNodes(settings, targetGroup: aiGroup)
        guard !aiNodes.isEmpty else { return }

        let pin = settings.defaultAiNode.isEmpty ? settings.aiSelectedNode : settings.defaultAiNode
        let target = pin.isEmpty ? aiNodes[0] : pin
        guard aiNodes.contains(target) else {
            selectProxyInMihomo(settings, groupName: aiGroup, nodeName: "REJECT")
            return
        }

        var latest = SettingsStore.load()
        guard latest.defaultAiNode == settings.defaultAiNode else { return }
        latest.aiSelectedNode = target
        settings.aiSelectedNode = target
        SettingsStore.save(latest)
        _ = applyAiNode(latest, target: target)
    }

    func apiSelectAi() -> Bool {
        let settings = SettingsStore.load()
        guard fetchGroupNodes(settings, targetGroup: settings.aiGroupName).contains(settings.aiSelectedNode) else { return false }
        return applyAiNode(settings, target: settings.aiSelectedNode)
    }

    private func applyAiNode(_ settings: AppSettings, target: String) -> Bool {
        aiSelectionLock.lock(); defer { aiSelectionLock.unlock() }
        stateLock.lock()
        let tripped = aiIpDriftDetected
        stateLock.unlock()
        let result = AiNodeSwitch.apply(settings, target: target, tripped: tripped,
            select: { selectProxyInMihomo(settings, groupName: $0, nodeName: $1) },
            flush: { flushMihomoConnections(settings) },
            probe: {
                guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/configs",
                                              body: nil, secret: settings.controllerSecret, timeoutSec: 2),
                      let config = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                      (config["mode"] as? String)?.lowercased() == "rule" else { return "" }
                return traceIp(settings, host: "speed.cloudflare.com").ip
            })
        stateLock.lock(); defer { stateLock.unlock() }
        switch result {
        case .selected:
            activeAiNode = target
            if settings.aiIpGuardEnabled { aiExitIp = settings.lockedAiExitIp }
            return true
        case .blocked(let ip):
            activeAiNode = "REJECT"
            if !tripped {
                aiIpDriftDetected = true
                aiExitIp = ip.isEmpty ? "--" : ip
                aiIpDriftMessage = "AI 出口 IP 未通过校验（锁定 \(settings.lockedAiExitIp)，检测 \(aiExitIp)），已熔断。"
            }
            return false
        case .failed:
            return false
        }
    }

    private func buildTop5Recommendations(_ settings: AppSettings) -> [RecommendedNode] {
        let names = fetchGroupNodes(settings, targetGroup: settings.primaryGroupName)
        guard !names.isEmpty else { return [] }

        var prioritized = names.filter {
            NodeScorer.isJapanNode($0) || NodeScorer.isSingaporeNode($0) || NodeScorer.isUsNode($0) || NodeScorer.isTaiwanNode($0)
        }
        for nm in names where prioritized.count < 28 && !prioritized.contains(nm) {
            prioritized.append(nm)
        }
        if prioritized.count > 28 { prioritized = Array(prioritized.prefix(28)) }

        var allDelays: [String: Int] = [:]
        var testedNodes: [ProxyNodeInfo] = []
        let group = DispatchGroup()
        let lock = NSLock()
        for nm in prioritized {
            group.enter()
            workQueue.async {
                let d = self.testSingleDelay(settings, nodeName: nm)
                lock.lock()
                allDelays[nm] = d
                testedNodes.append(ProxyNodeInfo(name: nm, delay: d, isGroup: false))
                lock.unlock()
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 11.0)

        NodeHistoryStore.recordBatch(allDelays, source: "alert_sweep")
        if !settings.defaultTaiwanNode.isEmpty, let twD = allDelays[settings.defaultTaiwanNode] {
            stateLock.lock()
            defaultTaiwanDelay = twD
            stateLock.unlock()
        }
        return NodeScorer.buildTop5FromNodes(
            testedNodes,
            excludeDefaultTaiwanNode: settings.defaultTaiwanNode,
            priorityOrder: settings.nodePriorityOrder
        )
    }

    // MARK: - Wi-Fi On-Demand (macOS)

    private func checkWifiOnDemand(_ settings: AppSettings) {
        let ssid = Self.detectCurrentWifiSsid()
        stateLock.lock()
        activeWifiSsid = ssid
        let prevBypass = wifiBypassActive
        stateLock.unlock()

        if !settings.onDemandWifiDirect || settings.trustedWifiSsids.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if prevBypass {
                stateLock.lock(); wifiBypassActive = false; stateLock.unlock()
                setMihomoMode(settings, mode: settings.mode.isEmpty ? "rule" : settings.mode)
                log("Wi-Fi On-Demand disabled -> restored proxy mode")
            }
            return
        }

        let trusted = settings.trustedWifiSsids
            .components(separatedBy: CharacterSet(charactersIn: ",;，\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let matched = !ssid.isEmpty && trusted.contains { $0.caseInsensitiveCompare(ssid) == .orderedSame }

        if matched && !prevBypass {
            stateLock.lock(); wifiBypassActive = true; stateLock.unlock()
            setMihomoMode(settings, mode: "direct")
            log("Trusted Wi-Fi detected (\(ssid)) -> switched to DIRECT mode")
        } else if !matched && prevBypass {
            stateLock.lock(); wifiBypassActive = false; stateLock.unlock()
            setMihomoMode(settings, mode: settings.mode.isEmpty ? "rule" : settings.mode)
            log("Left trusted Wi-Fi (\(ssid)) -> restored \(settings.mode) mode")
        }
    }

    static func detectCurrentWifiSsid() -> String {
        // Works reliably even in root LaunchDaemon without Location Services prompt on most setups
        for iface in ["en0", "en1"] {
            if let out = runQuickCommand("/usr/sbin/networksetup", ["-getairportnetwork", iface]) {
                let prefix = "Current Wi-Fi Network: "
                if let range = out.range(of: prefix) {
                    let ssid = out[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !ssid.isEmpty && !ssid.contains("not associated") {
                        return ssid
                    }
                }
            }
            if let out = runQuickCommand("/usr/sbin/ipconfig", ["getsummary", iface]) {
                for line in out.components(separatedBy: .newlines) {
                    let t = line.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("SSID : ") {
                        let s = String(t.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !s.isEmpty && s != "<redacted>" { return s }
                    }
                }
            }
        }
        return ""
    }

    private static func runQuickCommand(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            // Read stdout before waitUntilExit to prevent 64KB kernel pipe deadlock
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }

    // MARK: - Habit & Traffic Sampling

    private func onHabitSampleTick() {
        guard !stopping, isCoreProcessAlive() else { return }
        let settings = SettingsStore.load()
        guard settings.enableHabitLearning else { return }
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5),
              let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let conns = root["connections"] as? [[String: Any]], !conns.isEmpty else { return }

        var db = HabitStore.load()
        let nowUtc = DateFormatting.nowUtcString()
        var changed = false

        for cd in conns {
            guard let meta = cd["metadata"] as? [String: Any],
                  let host = (meta["host"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  !host.isEmpty, host.contains(".") else { continue }

            var isDirect = false
            if let chains = cd["chains"] as? [String], let first = chains.first, first.caseInsensitiveCompare("DIRECT") == .orderedSame {
                isDirect = true
            }
            var entry = db.domains[host] ?? DomainHabitEntry(host: host)
            entry.hits += 1
            if isDirect { entry.directHits += 1 } else { entry.proxyHits += 1 }
            entry.lastSeenUtc = nowUtc
            db.domains[host] = entry
            changed = true
        }
        if changed { HabitStore.save(db) }
    }

    private func sampleTrafficStats(_ settings: AppSettings) {
        guard !stopping, isCoreProcessAlive() else { return }
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5),
              let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let conns = root["connections"] as? [[String: Any]] else { return }

        let aiGroup = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        var activeIds = Set<String>()
        var deltas: [TrafficSourceStat] = []

        stateLock.lock()
        for cd in conns {
            guard let id = cd["id"] as? String, !id.isEmpty else { continue }
            activeIds.insert(id)
            let up = (cd["upload"] as? NSNumber)?.int64Value ?? 0
            let down = (cd["download"] as? NSNumber)?.int64Value ?? 0
            let total = up + down
            let prev = connLastBytes[id] ?? 0
            connLastBytes[id] = total
            let delta = total - prev
            if delta <= 0 { continue }

            let meta = cd["metadata"] as? [String: Any]
            var source = (meta?["host"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if source.isEmpty { source = (meta?["process"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            if source.isEmpty { source = (meta?["destinationIP"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
            if source.isEmpty { source = "unknown" }

            var channel = "download"
            if let chains = cd["chains"] as? [String] {
                let sawDirect = chains.contains { $0.caseInsensitiveCompare("DIRECT") == .orderedSame }
                let sawAi = chains.contains { $0.caseInsensitiveCompare(aiGroup) == .orderedSame }
                if sawDirect { channel = "direct" }
                else if sawAi { channel = "ai" }
            }
            deltas.append(TrafficSourceStat(source: source, channel: channel, bytes: delta))
        }
        for k in Array(connLastBytes.keys) where !activeIds.contains(k) {
            connLastBytes.removeValue(forKey: k)
        }
        stateLock.unlock()

        if !deltas.isEmpty { TrafficStore.addDeltaBatch(deltas) }
    }

    // MARK: - Core Process Management

    private func currentLiveCorePidUnlocked() -> Int32 {
        if let p = coreProcess, p.isRunning {
            return p.processIdentifier
        }
        if adoptedCorePid > 0 {
            if kill(adoptedCorePid, 0) == 0 {
                return adoptedCorePid
            }
            adoptedCorePid = 0
        }
        return 0
    }

    func currentLiveCorePid() -> Int32 {
        coreLock.lock(); defer { coreLock.unlock() }
        return currentLiveCorePidUnlocked()
    }

    private func isCoreProcessAlive() -> Bool {
        currentLiveCorePid() > 0
    }

    private func shouldPreserveCoreForUpgrade() -> Bool {
        guard let handoff = UpgradeHandoff.load(), handoff.isFresh() else { return false }
        let livePid = currentLiveCorePid()
        return livePid > 0 && (handoff.mihomoPid == 0 || handoff.mihomoPid == livePid)
    }

    private func tryAdoptSeamlessUpgradeCore(_ settings: AppSettings) -> Bool {
        guard let handoff = UpgradeHandoff.load(), handoff.isFresh(), handoff.mihomoPid > 0 else {
            return false
        }
        guard kill(handoff.mihomoPid, 0) == 0 else {
            UpgradeHandoff.clear()
            return false
        }
        let diskSha = CareyCrypto.sha256File(AppPaths.coreBinPath)
        guard !diskSha.isEmpty, diskSha == handoff.mihomoSha256, probeController(settings) else {
            log("Upgrade handoff present but core binary changed or controller unreachable; performing clean fast restart.")
            return false
        }
        coreLock.lock()
        adoptedCorePid = handoff.mihomoPid
        coreLock.unlock()
        shouldRunCore = true
        stateLock.lock()
        healthState = "ok"
        lastError = ""
        if !handoff.activeAiNode.isEmpty { activeAiNode = handoff.activeAiNode }
        stateLock.unlock()
        UpgradeHandoff.clear()
        log("Adopted live mihomo PID=\(handoff.mihomoPid) via seamless upgrade handoff (0ms downtime).")
        return true
    }

    func apiPrepareUpgrade() -> UpgradeHandoff {
        let settings = SettingsStore.load()
        let pid = currentLiveCorePid()
        let sha = CareyCrypto.sha256File(AppPaths.coreBinPath)
        let aiNode = currentGroupNodeForAgent(settings, group: settings.aiGroupName) ?? settings.defaultAiNode
        let dlNode = currentDownloadNodeForAgent(settings) ?? settings.defaultDownloadNode
        let relayNode = currentGroupNodeForAgent(settings, group: "CareyRelay") ?? ""
        let handoff = UpgradeHandoff(
            version: AppSettings.appVersion,
            createdAtUtc: AgentPermission.formatIsoDate(Date()),
            ttlSec: 120,
            preserveCore: pid > 0,
            mihomoPid: pid,
            mihomoSha256: sha,
            controllerPort: settings.controllerPort,
            tunActive: settings.tunEnabled,
            systemProxyActive: !settings.disableSystemProxy,
            activeAiNode: aiNode,
            activeDownloadNode: dlNode,
            activeRelayNode: relayNode
        )
        _ = handoff.save()
        log("Prepared seamless upgrade handoff: mihomoPid=\(pid), sha256=\(String(sha.prefix(12)))")
        return handoff
    }

    func apiApplyUpgrade(stagedAppPath: String) -> (Bool, String) {
        guard geteuid() == 0 else {
            return (false, "仅 root LaunchDaemon 支持免密自更新，请使用 install_daemon.sh upgrade")
        }
        let cleanPath = URL(fileURLWithPath: stagedAppPath).standardizedFileURL.path
        let fm = FileManager.default
        let plistPath = (cleanPath as NSString).appendingPathComponent("Contents/Info.plist")
        guard fm.fileExists(atPath: plistPath),
              let plist = NSDictionary(contentsOfFile: plistPath),
              (plist["CFBundleIdentifier"] as? String) == "com.careyclash.mac" else {
            return (false, "暂存应用包校验失败（缺少 com.careyclash.mac Info.plist）")
        }
        let verify = Self.runQuickCommand("/usr/bin/codesign", ["--verify", "--deep", "--strict", cleanPath])
        guard verify != nil else {
            return (false, "暂存应用包代码签名核验失败")
        }
        let upgradeScript = (cleanPath as NSString).appendingPathComponent("Contents/Resources/Scripts/install_daemon.sh")
        guard fm.isExecutableFile(atPath: upgradeScript) else {
            return (false, "暂存包缺少 install_daemon.sh")
        }
        _ = apiPrepareUpgrade()
        let daemonSrc = (cleanPath as NSString).appendingPathComponent("Contents/MacOS/CareyClashDaemon")
        let cliSrc = (cleanPath as NSString).appendingPathComponent("Contents/MacOS/careyclash-cli")
        let coreSrc = (cleanPath as NSString).appendingPathComponent("Contents/Resources/Core")
        workQueue.asyncAfter(deadline: .now() + 0.35) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [upgradeScript, "upgrade", cleanPath, daemonSrc, cliSrc, coreSrc]
            try? p.run()
        }
        log("Scheduled root zero-downtime self-upgrade from \(cleanPath)")
        return (true, "已启动无感热升级")
    }

    private func startCoreInternal(_ settings: AppSettings) throws {
        coreLock.lock(); defer { coreLock.unlock() }
        let coreBin = AppPaths.coreBinPath
        guard FileManager.default.isExecutableFile(atPath: coreBin) else {
            throw NSError(domain: "CareyClash", code: 1, userInfo: [NSLocalizedDescriptionKey: "未找到 Mihomo 内核：\(coreBin)"])
        }
        AppPaths.ensureOfflineGeoAssets()
        if !FileManager.default.fileExists(atPath: AppPaths.runtimeConfigPath) {
            var s = settings
            ConfigBuilder.rebuildFromSaved(&s)
        }
        stopCoreUnlocked()

        if let attrs = try? FileManager.default.attributesOfItem(atPath: AppPaths.coreLogPath),
           let sz = attrs[.size] as? NSNumber, sz.intValue > 524288 {
            try? "".write(toFile: AppPaths.coreLogPath, atomically: true, encoding: .utf8)
        }
        appendCoreLog("=== CAREYCLASH_CORE_SESSION_START ===")

        let p = Process()
        p.executableURL = URL(fileURLWithPath: coreBin)
        p.arguments = ["-d", AppPaths.dataDir, "-f", AppPaths.runtimeConfigPath]
        p.currentDirectoryURL = URL(fileURLWithPath: AppPaths.dataDir)

        // Direct file handles prevent SIGPIPE on live mihomo when daemon exits during zero-downtime upgrade handoff
        if !FileManager.default.fileExists(atPath: AppPaths.coreLogPath) {
            FileManager.default.createFile(atPath: AppPaths.coreLogPath, contents: nil)
        }
        if let logHandle = FileHandle(forWritingAtPath: AppPaths.coreLogPath) {
            logHandle.seekToEndOfFile()
            p.standardOutput = logHandle
            p.standardError = logHandle
        } else {
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
        }

        try p.run()
        if geteuid() == 0 {
            _ = setpriority(PRIO_PROCESS, UInt32(p.processIdentifier), -10)
        }
        coreProcess = p
        stateLock.lock()
        healthState = "ok"
        lastError = ""
        stateLock.unlock()
        log("Mihomo started, PID=\(p.processIdentifier)")
    }

    private func stopCoreInternal() {
        coreLock.lock(); defer { coreLock.unlock() }
        stopCoreUnlocked()
    }

    private func stopCoreUnlocked() {
        if let p = coreProcess {
            if p.isRunning {
                p.terminate()
                let deadline = Date().addingTimeInterval(2.5)
                while p.isRunning && Date() < deadline {
                    usleep(100_000)
                }
                if p.isRunning {
                    kill(p.processIdentifier, SIGKILL)
                }
            }
            coreProcess = nil
        }
        if adoptedCorePid > 0 {
            let pid = adoptedCorePid
            if kill(pid, 0) == 0 {
                kill(pid, SIGTERM)
                let deadline = Date().addingTimeInterval(2.5)
                while kill(pid, 0) == 0 && Date() < deadline {
                    usleep(100_000)
                }
                if kill(pid, 0) == 0 {
                    kill(pid, SIGKILL)
                }
            }
            adoptedCorePid = 0
        }
    }

    // MARK: - Mihomo Loopback REST Helpers

    private func loopbackHttp(method: String, port: Int, path: String, body: String?, secret: String?, timeoutSec: TimeInterval) -> String? {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
        req.httpMethod = method
        if let s = secret, !s.isEmpty {
            req.setValue("Bearer \(s)", forHTTPHeaderField: "Authorization")
        }
        if let b = body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = b.data(using: .utf8)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = timeoutSec
        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        var result: String?
        session.dataTask(with: req) { data, resp, err in
            if err == nil, let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                result = String(data: data ?? Data(), encoding: .utf8)
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeoutSec + 0.5)
        session.invalidateAndCancel()
        return result
    }

    private func probeController(_ settings: AppSettings) -> Bool {
        loopbackHttp(method: "GET", port: settings.controllerPort, path: "/version", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5) != nil
    }

    private func waitForControllerReady(_ settings: AppSettings, maxWaitMs: Int) -> Bool {
        var waited = 0
        while waited < maxWaitMs && !stopping {
            if probeController(settings) { return true }
            usleep(350_000)
            waited += 350
        }
        return probeController(settings)
    }

    private func flushMihomoConnections(_ settings: AppSettings) {
        _ = loopbackHttp(method: "DELETE", port: settings.controllerPort, path: "/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5)
    }

    private func setMihomoMode(_ settings: AppSettings, mode: String) {
        let body = "{\"mode\":\"\(mode)\"}"
        _ = loopbackHttp(method: "PATCH", port: settings.controllerPort, path: "/configs", body: body, secret: settings.controllerSecret, timeoutSec: 2.5)
    }

    @discardableResult
    private func selectProxyInMihomo(_ settings: AppSettings, groupName: String, nodeName: String) -> Bool {
        let enc = groupName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? groupName
        if let data = try? JSONSerialization.data(withJSONObject: ["name": nodeName]),
           let body = String(data: data, encoding: .utf8) {
            return loopbackHttp(method: "PUT", port: settings.controllerPort, path: "/proxies/\(enc)", body: body, secret: settings.controllerSecret, timeoutSec: 3.0) != nil
        }
        return false
    }

    private func fetchGroupNodes(_ settings: AppSettings, targetGroup: String) -> [String] {
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/proxies", body: nil, secret: settings.controllerSecret, timeoutSec: 3.0),
              let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let proxies = root["proxies"] as? [String: Any],
              let grp = proxies[targetGroup] as? [String: Any],
              let all = grp["all"] as? [String] else { return [] }

        var list: [String] = []
        for nm in all {
            guard let nd = proxies[nm] as? [String: Any], nd["all"] == nil,
                  let type = nd["type"] as? String, ProxyNodeInfo(name: nm, type: type).isRealNode else { continue }
            list.append(nm)
        }
        return list
    }

    private func testSingleDelay(_ settings: AppSettings, nodeName: String, url: String? = nil) -> Int {
        let enc = nodeName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? nodeName
        let probe = (url ?? NodeScorer.getProbeUrl(settings)).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let path = "/proxies/\(enc)/delay?timeout=4000&url=\(probe)"
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: path, body: nil, secret: settings.controllerSecret, timeoutSec: 5.0),
              let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let delay = (obj["delay"] as? NSNumber)?.intValue else { return 0 }
        return delay
    }

    private func probeInternetViaProxy(_ settings: AppSettings) -> Bool {
        // Dual-target cross-probe prevents false outage alerts from single endpoint hiccups
        if probeSingleUrlViaProxy(settings, urlStr: "http://cp.cloudflare.com/generate_204") { return true }
        return probeSingleUrlViaProxy(settings, urlStr: "http://www.gstatic.com/generate_204")
    }

    private func probeSingleUrlViaProxy(_ settings: AppSettings, urlStr: String) -> Bool {
        guard let url = URL(string: urlStr) else { return false }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4.5
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: settings.mixedPort
        ]
        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        session.dataTask(with: url) { _, resp, err in
            if err == nil, let http = resp as? HTTPURLResponse, http.statusCode == 204 || http.statusCode == 200 {
                ok = true
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 5.0)
        session.invalidateAndCancel()
        return ok
    }

    private func traceIp(_ settings: AppSettings, host: String) -> (ok: Bool, ip: String) {
        guard let url = URL(string: "https://\(host)/cdn-cgi/trace") else { return (false, "") }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        cfg.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: true,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: settings.mixedPort,
            kCFNetworkProxiesHTTPSEnable as String: true,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: settings.mixedPort
        ]
        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        var detectedIp = ""
        session.dataTask(with: url) { data, resp, err in
            if err == nil, let http = resp as? HTTPURLResponse, (200...399).contains(http.statusCode),
               let d = data, let txt = String(data: d, encoding: .utf8) {
                ok = true
                for line in txt.components(separatedBy: .newlines) where line.hasPrefix("ip=") {
                    detectedIp = String(line.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 6.5)
        session.invalidateAndCancel()

        return (ok, detectedIp)
    }

    private func probeAiChannelAndIpGuard(_ settings: AppSettings) {
        aiSelectionLock.lock(); defer { aiSelectionLock.unlock() }
        stateLock.lock()
        let alreadyTripped = aiIpDriftDetected
        stateLock.unlock()
        if alreadyTripped { return }
        let (ok, detectedIp) = traceIp(settings, host: "claude.ai")
        stateLock.lock()
        aiHealthy = ok
        if !detectedIp.isEmpty { aiExitIp = detectedIp }
        stateLock.unlock()

        // AI IP Drift Circuit Breaker: if locked IP changed unexpectedly, trip CareyAI -> REJECT immediately!
        let lockedIp = settings.lockedAiExitIp.trimmingCharacters(in: .whitespacesAndNewlines)
        if ok && settings.aiIpGuardEnabled && !lockedIp.isEmpty && !detectedIp.isEmpty && detectedIp != lockedIp {
            let aiGroup = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
            selectProxyInMihomo(settings, groupName: aiGroup, nodeName: "REJECT")
            flushMihomoConnections(settings)
            let msg = "AI 通道出口 IP 异常漂移！锁定 IP：\(lockedIp)，检测到新 IP：\(detectedIp)。已自动熔断 AI 通道拦截请求以保护 Claude 账号。"
            stateLock.lock()
            aiIpDriftDetected = true
            aiIpDriftMessage = msg
            stateLock.unlock()
            log("[ALERT] \(msg)")
        }
    }

    private func runDailyIdleHygieneIfDue(_ settings: AppSettings) {
        let now = Date()
        let cal = Calendar.current
        let hour = cal.component(.hour, from: now)
        let minute = cal.component(.minute, from: now)
        guard hour == 4 && minute < 15 else { return }
        let today = DateFormatting.todayUtcDateOnly()
        stateLock.lock()
        let done = (lastHygieneDateStr == today)
        stateLock.unlock()
        if done { return }

        // Only flush stale connections when NO active AI session exists
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5),
              let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let conns = root["connections"] as? [[String: Any]] else { return }

        let aiGroup = settings.aiGroupName.isEmpty ? "CareyAI" : settings.aiGroupName
        let hasActiveAi = conns.contains { cd in
            if let chains = cd["chains"] as? [String] {
                return chains.contains { $0.caseInsensitiveCompare(aiGroup) == .orderedSame }
            }
            return false
        }
        if !hasActiveAi {
            flushMihomoConnections(settings)
            stateLock.lock(); lastHygieneDateStr = today; stateLock.unlock()
            log("Daily 04:00 idle hygiene completed (flushed stale connection pool; 0 active AI sessions).")
        }
    }

    // MARK: - Sovereignty Priority Guard (5s anti-hijack; pauses automatically when user disconnects)

    private static let competingCorePatterns: [String] = [
        "flclashcore", "flclash", "nanoclash", "clash-nano", "clash-verge", "verge-mihomo",
        "clash-nyanpasu", "nyanpasu", "clashx", "clashmi", "v2rayu", "v2ray", "xray",
        "sing-box", "hiddify", "nekobox", "shadowsocksx"
    ]

    private static let competingVpnKeywords: [String] = [
        "shadowrocket", "clashmi", "clash", "surge", "loon", "quantumult", "stash",
        "flclash", "nano", "sing-box", "hiddify", "v2ray"
    ]

    private func onSovereigntyGuardTick() {
        guard !stopping, shouldRunCore, isCoreProcessAlive() else { return }
        let settings = SettingsStore.load()
        guard settings.sovereigntyGuardEnabled else { return }

        var actionTaken: [String] = []

        // 1. Anti-hijack macOS system proxy on physical interfaces when TUN is active
        if settings.disableSystemProxy && settings.tunEnabled {
            if let svcsOut = Self.runQuickCommand("/usr/sbin/networksetup", ["-listallnetworkservices"]) {
                let skip = ["tailscale", "shadowrocket", "clash", "surge", "wireguard", "vpn"]
                let services = svcsOut.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { s in
                        guard !s.isEmpty && !s.hasPrefix("*") && !s.hasPrefix("An asterisk") else { return false }
                        let l = s.lowercased()
                        return !skip.contains(where: { l.contains($0) })
                    }
                for svc in services {
                    var hijacked = false
                    for flag in ["-getwebproxy", "-getsecurewebproxy", "-getsocksfirewallproxy"] {
                        if let out = Self.runQuickCommand("/usr/sbin/networksetup", [flag, svc]),
                           out.contains("Enabled: Yes") {
                            hijacked = true
                            break
                        }
                    }
                    if hijacked {
                        _ = Self.runQuickCommand("/usr/sbin/networksetup", ["-setwebproxystate", svc, "off"])
                        _ = Self.runQuickCommand("/usr/sbin/networksetup", ["-setsecurewebproxystate", svc, "off"])
                        _ = Self.runQuickCommand("/usr/sbin/networksetup", ["-setsocksfirewallproxystate", svc, "off"])
                        _ = Self.runQuickCommand("/usr/sbin/networksetup", ["-setautoproxystate", svc, "off"])
                        actionTaken.append("已重置系统代理(\(svc))")
                    }
                }
            }
        }

        // 2. Preempt competing proxy core processes (any non-CareyClash mihomo or known competing proxy; Tailscale strictly whitelisted)
        if let psOut = Self.runQuickCommand("/bin/ps", ["-axo", "pid=,comm=,args="]) {
            let ownCorePath = URL(fileURLWithPath: AppPaths.coreBinPath).standardizedFileURL.path.lowercased()
            let selfPid = ProcessInfo.processInfo.processIdentifier
            coreLock.lock()
            let ownMihomoPid = currentLiveCorePidUnlocked()
            coreLock.unlock()

            for line in psOut.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard parts.count >= 2, let pid = Int32(parts[0]), pid != selfPid, pid != ownMihomoPid else { continue }
                let full = trimmed.lowercased()
                if full.contains("careyclash") || full.contains("tailscale") { continue }

                var shouldKill = Self.competingCorePatterns.contains { full.contains($0) }
                let comm = String(parts[1]).lowercased()
                if !shouldKill && (comm.hasSuffix("/mihomo") || comm == "mihomo" || comm.contains("clash-meta")) {
                    if !full.contains(ownCorePath) && !full.contains("/library/application support/careyclash") {
                        shouldKill = true
                    }
                }
                if shouldKill {
                    kill(pid, SIGTERM)
                    actionTaken.append("已拦截冲突进程(PID \(pid))")
                }
            }
        }

        // 3. Disconnect conflicting third-party macOS Network Extension VPNs (Shadowrocket/ClashMi/Surge; NEVER touch Tailscale!)
        if let ncOut = Self.runQuickCommand("/usr/sbin/scutil", ["--nc", "list"]) {
            for line in ncOut.components(separatedBy: .newlines) {
                guard line.contains("(Connected)") else { continue }
                if let q1 = line.firstIndex(of: "\""), let q2 = line[line.index(after: q1)...].firstIndex(of: "\"") {
                    let vpnName = String(line[line.index(after: q1)..<q2])
                    let low = vpnName.lowercased()
                    if low.contains("tailscale") || low.contains("careyclash") { continue }
                    if Self.competingVpnKeywords.contains(where: { low.contains($0) }) {
                        _ = Self.runQuickCommand("/usr/sbin/scutil", ["--nc", "stop", vpnName])
                        actionTaken.append("已断开冲突系统VPN(\(vpnName))")
                    }
                }
            }
        }

        if !actionTaken.isEmpty {
            let reason = actionTaken.joined(separator: "，")
            stateLock.lock()
            lastTakeoverReason = reason
            takeoverCount += 1
            stateLock.unlock()
            log("[SOVEREIGNTY] \(reason)")
        }
    }

    // MARK: - Agent Control Bridge Helpers

    func currentDownloadNodeForAgent(_ settings: AppSettings) -> String? {
        currentDownload(settings)
    }

    func currentGroupNodeForAgent(_ settings: AppSettings, group: String) -> String? {
        let enc = group.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? group
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/proxies/\(enc)", body: nil, secret: settings.controllerSecret, timeoutSec: 2.0),
              let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        return obj["now"] as? String
    }

    func fetchGroupNodesForAgent(_ settings: AppSettings, group: String) -> [String] {
        fetchGroupNodes(settings, targetGroup: group)
    }

    func testNodeDelayForAgent(_ settings: AppSettings, nodeName: String) -> Int {
        testSingleDelay(settings, nodeName: nodeName)
    }

    func selectProxyForAgent(_ settings: AppSettings, group: String, node: String) -> Bool {
        selectProxyInMihomo(settings, groupName: group, nodeName: node)
    }

    func fetchMihomoRulesForAgent(_ settings: AppSettings) -> [[String: Any]] {
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/rules", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5),
              let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let rules = obj["rules"] as? [[String: Any]] else { return [] }
        return rules
    }

    func fetchConnectionsForAgent(_ settings: AppSettings, limit: Int, failuresOnly: Bool) -> [[String: Any]] {
        guard let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5),
              let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let conns = obj["connections"] as? [[String: Any]] else { return [] }
        var out: [[String: Any]] = []
        for c in conns {
            let meta = c["metadata"] as? [String: Any] ?? [:]
            let chains = c["chains"] as? [String] ?? []
            let host = (meta["host"] as? String ?? "").isEmpty ? (meta["destinationIP"] as? String ?? "") : (meta["host"] as? String ?? "")
            let rule = c["rule"] as? String ?? ""
            let isRejected = chains.contains(where: { $0.uppercased().contains("REJECT") })
            if failuresOnly && !isRejected { continue }
            out.append([
                "id": c["id"] as? String ?? "",
                "host": host,
                "port": meta["destinationPort"] as? String ?? "",
                "network": meta["network"] as? String ?? "",
                "process": meta["process"] as? String ?? "",
                "rule": rule,
                "chains": chains,
                "upload": (c["upload"] as? NSNumber)?.int64Value ?? 0,
                "download": (c["download"] as? NSNumber)?.int64Value ?? 0
            ])
            if out.count >= limit { break }
        }
        return out
    }

    func readRecentLogsForAgent(limit: Int) -> [String] {
        let serviceLines = (try? String(contentsOfFile: AppPaths.serviceLogPath, encoding: .utf8))?.components(separatedBy: .newlines).filter { !$0.isEmpty } ?? []
        let coreLines = (try? String(contentsOfFile: AppPaths.coreLogPath, encoding: .utf8))?.components(separatedBy: .newlines).filter { !$0.isEmpty } ?? []
        let combined = Array(serviceLines.suffix(limit / 2)) + Array(coreLines.suffix(limit - limit / 2))
        return combined.map { AgentRedactor.redact($0) }
    }

    func dnsLookupForAgent(_ settings: AppSettings, domain: String) -> [String: Any] {
        let enc = domain.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? domain
        if let json = loopbackHttp(method: "GET", port: settings.controllerPort, path: "/dns/query?name=\(enc)&type=A", body: nil, secret: settings.controllerSecret, timeoutSec: 3.0),
           let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
            return ["domain": domain, "source": "mihomo", "result": obj]
        }
        return ["domain": domain, "source": "unavailable", "result": [:]]
    }

    func httpProbeForAgent(_ settings: AppSettings, urlStr: String) -> [String: Any] {
        guard let url = URL(string: urlStr) else {
            return ["url": urlStr, "ok": false, "statusCode": 0, "elapsedMs": 0]
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6.0)
        req.httpMethod = "HEAD"
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        let started = Date()
        var statusCode = 0
        var errMsg = ""
        session.dataTask(with: req) { _, resp, err in
            if let http = resp as? HTTPURLResponse { statusCode = http.statusCode }
            if let err = err { errMsg = err.localizedDescription }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 7.0)
        session.invalidateAndCancel()
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        return ["url": urlStr, "ok": statusCode >= 200 && statusCode < 400, "statusCode": statusCode, "elapsedMs": ms, "error": errMsg]
    }

    func closeAllConnectionsForAgent(_ settings: AppSettings) {
        flushMihomoConnections(settings)
    }

    func setModeForAgent(_ settings: AppSettings, mode: String) {
        setMihomoMode(settings, mode: mode)
    }

    func verifyPostChangeHealth(_ settings: AppSettings) -> Bool {
        guard isCoreProcessAlive() else { return false }
        return probeController(settings)
    }

    // MARK: - Logging

    func log(_ msg: String) {
        logLock.lock(); defer { logLock.unlock() }
        let line = "\(DateFormatting.nowLocalFullString()) [SVC] \(msg)\n"
        appendFile(AppPaths.serviceLogPath, text: line)
    }

    private func appendCoreLog(_ msg: String) {
        logLock.lock(); defer { logLock.unlock() }
        appendFile(AppPaths.coreLogPath, text: msg + "\n")
    }

    private func appendFile(_ path: String, text: String) {
        guard let data = text.data(using: .utf8) else { return }
        logWriteCounter += 1
        if logWriteCounter % 150 == 0 {
            rotateIfOversized(path, maxBytes: 2 * 1024 * 1024)
        }
        if FileManager.default.fileExists(atPath: path) {
            if let fh = FileHandle(forWritingAtPath: path) {
                fh.seekToEndOfFile()
                fh.write(data)
                fh.closeFile()
            }
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    private func rotateIfOversized(_ path: String, maxBytes: Int) {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              let sz = attrs[.size] as? NSNumber,
              sz.intValue > maxBytes else { return }
        let backup = path + ".1"
        try? fm.removeItem(atPath: backup)
        try? fm.moveItem(atPath: path, toPath: backup)
    }
}
