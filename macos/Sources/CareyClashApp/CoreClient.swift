import Foundation
import CoreWLAN
import CareyClashShared

final class CoreClient {
    private var localCoreProc: Process?
    private let localLock = NSLock()
    private let selectionLock = NSLock()
    private var localGuardMessage = ""
    private var localGuardIp = "--"

    // MARK: - macOS System Proxy Control (networksetup)

    private func listActiveNetworkServices() -> [String] {
        guard let out = runCmd("/usr/sbin/networksetup", ["-listallnetworkservices"]) else { return [] }
        return out.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("*") && !$0.hasPrefix("An asterisk") }
    }

    func isMacSystemProxyEnabled() -> Bool {
        for svc in listActiveNetworkServices() {
            for flag in ["-getwebproxy", "-getsecurewebproxy", "-getsocksfirewallproxy"] {
                if let out = runCmd("/usr/sbin/networksetup", [flag, svc]),
                   out.contains("Enabled: Yes") {
                    return true
                }
            }
        }
        return false
    }

    func disableMacSystemProxy() {
        for svc in listActiveNetworkServices() {
            _ = runCmd("/usr/sbin/networksetup", ["-setwebproxystate", svc, "off"])
            _ = runCmd("/usr/sbin/networksetup", ["-setsecurewebproxystate", svc, "off"])
            _ = runCmd("/usr/sbin/networksetup", ["-setsocksfirewallproxystate", svc, "off"])
            _ = runCmd("/usr/sbin/networksetup", ["-setautoproxystate", svc, "off"])
        }
    }

    // MARK: - Current Wi-Fi SSID (CoreWLAN + fallback)

    func getCurrentWifiSsid() -> String {
        if let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty {
            return ssid
        }
        for iface in ["en0", "en1"] {
            if let out = runCmd("/usr/sbin/networksetup", ["-getairportnetwork", iface]) {
                let prefix = "Current Wi-Fi Network: "
                if let r = out.range(of: prefix) {
                    let s = out[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !s.isEmpty && !s.contains("not associated") { return s }
                }
            }
            if let out = runCmd("/usr/sbin/ipconfig", ["getsummary", iface]) {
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

    // MARK: - Daemon Control

    func getDaemonStatus(_ settings: AppSettings) -> DaemonStatus {
        if let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.servicePort)/status", body: nil, secret: nil, timeoutSec: 1.5),
           var st = try? JSONDecoder().decode(DaemonStatus.self, from: data) {
            st.serviceReachable = true
            return st
        }
        var local = DaemonStatus()
        local.serviceReachable = false
        local.coreRunning = isLocalCoreAlive() || probeMihomoDirect(settings)
        local.tunEnabled = settings.tunEnabled
        local.autoHealEnabled = settings.autoHealEnabled
        local.mode = settings.mode
        local.primaryGroup = settings.primaryGroupName
        local.aiGroup = settings.aiGroupName
        selectionLock.lock()
        local.aiIpDriftDetected = !localGuardMessage.isEmpty
        local.aiIpDriftMessage = localGuardMessage
        local.aiExitIp = localGuardIp
        selectionLock.unlock()
        local.activeAiNode = local.aiIpDriftDetected ? "REJECT" : settings.aiSelectedNode
        local.healthState = local.coreRunning ? "ok" : "stopped"
        local.lastHealReason = local.coreRunning ? "本地直连模式" : "待命"
        return local
    }

    func dismissUnstableAlert(_ settings: AppSettings) {
        _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/dismiss_alert", body: "{}", secret: nil, timeoutSec: 2.0)
    }

    func fetchAgentMeta(_ settings: AppSettings) -> [String: Any]? {
        guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.servicePort)/agent/meta", body: nil, secret: nil, timeoutSec: 2.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func rotateAgentToken(_ settings: AppSettings, scope: String = "remote") -> [String: Any]? {
        let body = "{\"scope\":\"\(scope)\"}"
        guard let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/agent/rotate_token", body: body, secret: nil, timeoutSec: 3.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func applyRootSeamlessUpgrade(_ settings: AppSettings, stagedAppPath: String) -> (Bool, String) {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["stagedAppPath": stagedAppPath]),
              let body = String(data: payload, encoding: .utf8),
              let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/apply_upgrade", body: body, secret: nil, timeoutSec: 5.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (false, "守护服务未响应")
        }
        return ((obj["ok"] as? Bool) ?? false, (obj["message"] as? String) ?? "")
    }

    // MARK: - v1.06 NetWatch / Mobile QR / Guarded Config / WARP Daemon Calls

    func fetchNetWatchSnapshot(_ settings: AppSettings) -> NetWatchSnapshot? {
        guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.servicePort)/diag/netwatch", body: nil, secret: nil, timeoutSec: 3.5) else { return nil }
        return try? JSONDecoder().decode(NetWatchSnapshot.self, from: data)
    }

    func closeNetWatchConnection(_ settings: AppSettings, id: String) -> Bool {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["id": id]),
              let body = String(data: payload, encoding: .utf8) else { return false }
        return httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/diag/close_conn", body: body, secret: nil, timeoutSec: 3.0) != nil
    }

    func runAiHealthCheck(_ settings: AppSettings) -> [AiPlatformProbeResult] {
        guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.servicePort)/diag/ai_health", body: nil, secret: nil, timeoutSec: 10.0),
              let arr = try? JSONDecoder().decode([AiPlatformProbeResult].self, from: data) else { return [] }
        return arr
    }

    func runFullDiagnose(_ settings: AppSettings, includeTraceroute: Bool = false) -> FullDiagnoseReport? {
        let body = "{\"includeTraceroute\":\(includeTraceroute ? "true" : "false")}"
        guard let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/diag/full_diagnose", body: body, secret: nil, timeoutSec: 25.0) else { return nil }
        return try? JSONDecoder().decode(FullDiagnoseReport.self, from: data)
    }

    func runTraceroute(_ settings: AppSettings, host: String) -> (ok: Bool, hops: [TracerouteHop], error: String?) {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["host": host]),
              let body = String(data: payload, encoding: .utf8),
              let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/diag/traceroute", body: body, secret: nil, timeoutSec: 12.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (false, [], "守护服务未响应")
        }
        let ok = (obj["ok"] as? Bool) ?? false
        var hops: [TracerouteHop] = []
        if let rawHops = obj["hops"], let hData = try? JSONSerialization.data(withJSONObject: rawHops),
           let decoded = try? JSONDecoder().decode([TracerouteHop].self, from: hData) {
            hops = decoded
        }
        return (ok, hops, obj["error"] as? String)
    }

    func startMobileQrShare(_ settings: AppSettings, format: String) -> [String: Any]? {
        let body = "{\"format\":\"\(format)\",\"ttlSec\":600}"
        guard let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/mobile/share_start", body: body, secret: nil, timeoutSec: 4.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func stopMobileQrShare(_ settings: AppSettings) {
        _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/mobile/share_stop", body: "{}", secret: nil, timeoutSec: 2.0)
    }

    func applyConfigGuarded(_ settings: AppSettings, reason: String, timeoutSec: Int = 60) -> (ok: Bool, pending: PendingConfigConfirm?, error: String?) {
        guard let sData = try? JSONEncoder().encode(settings),
              let sObj = try? JSONSerialization.jsonObject(with: sData),
              let payload = try? JSONSerialization.data(withJSONObject: ["reason": reason, "timeoutSec": timeoutSec, "settings": sObj]),
              let body = String(data: payload, encoding: .utf8),
              let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/config/apply_guarded", body: body, secret: nil, timeoutSec: 10.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (false, nil, nil)
        }
        let ok = (obj["ok"] as? Bool) ?? false
        var pending: PendingConfigConfirm?
        if let pObj = obj["pendingConfirm"], let pData = try? JSONSerialization.data(withJSONObject: pObj) {
            pending = try? JSONDecoder().decode(PendingConfigConfirm.self, from: pData)
        }
        return (ok, pending, obj["error"] as? String)
    }

    func confirmGuardedConfig(_ settings: AppSettings) -> (Bool, String) {
        guard let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/config/confirm", body: "{}", secret: nil, timeoutSec: 3.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (false, "守护服务未响应")
        }
        return ((obj["ok"] as? Bool) ?? false, (obj["message"] as? String) ?? "")
    }

    func rollbackGuardedConfig(_ settings: AppSettings) -> (Bool, String) {
        guard let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/config/rollback_pending", body: "{}", secret: nil, timeoutSec: 5.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (false, "守护服务未响应")
        }
        return ((obj["ok"] as? Bool) ?? false, (obj["message"] as? String) ?? "")
    }

    func fetchWarpStatus(_ settings: AppSettings) -> [String: Any]? {
        guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.servicePort)/warp/status", body: nil, secret: nil, timeoutSec: 3.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func registerWarp(_ settings: AppSettings, endpoint: String) -> [String: Any]? {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["endpoint": endpoint]),
              let body = String(data: payload, encoding: .utf8),
              let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/warp/register", body: body, secret: nil, timeoutSec: 15.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func toggleWarp(_ settings: AppSettings, enabled: Bool, mode: String, endpoint: String) -> [String: Any]? {
        guard let payload = try? JSONSerialization.data(withJSONObject: ["enabled": enabled, "mode": mode, "endpoint": endpoint]),
              let body = String(data: payload, encoding: .utf8),
              let data = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/warp/toggle", body: body, secret: nil, timeoutSec: 10.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func testWarp(_ settings: AppSettings) -> [String: Any]? {
        guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.servicePort)/warp/test", body: nil, secret: nil, timeoutSec: 6.0),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return obj
    }

    func startCore(_ settings: inout AppSettings) throws {
        if settings.disableSystemProxy { disableMacSystemProxy() }
        if !FileManager.default.fileExists(atPath: AppPaths.runtimeConfigPath) {
            ConfigBuilder.ensureBuiltInSubscription(&settings)
        }
        let st = getDaemonStatus(settings)
        if st.serviceReachable {
            _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/start", body: "{}", secret: nil, timeoutSec: 15.0)
            return
        }
        if !settings.defaultAiNode.isEmpty || !settings.defaultDownloadNode.isEmpty || settings.aiIpGuardEnabled {
            ConfigBuilder.rebuildFromSaved(&settings)
        }
        try startLocalCore(settings)
        restoreLocalDefaults(settings)
    }

    func stopCore(_ settings: AppSettings) {
        let st = getDaemonStatus(settings)
        if st.serviceReachable {
            _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/stop", body: "{}", secret: nil, timeoutSec: 8.0)
            return
        }
        stopLocalCore()
    }

    func restartCore(_ settings: inout AppSettings) throws {
        if settings.disableSystemProxy { disableMacSystemProxy() }
        ConfigBuilder.rebuildFromSaved(&settings)
        let st = getDaemonStatus(settings)
        if st.serviceReachable {
            _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/restart", body: "{}", secret: nil, timeoutSec: 15.0)
            return
        }
        stopLocalCore()
        usleep(250_000)
        try startLocalCore(settings)
        restoreLocalDefaults(settings)
    }

    /// Zero-downtime hot reload (0ms TUN leak window) for rule/module/subscription updates
    func hotReloadConfig(_ settings: inout AppSettings) throws {
        ConfigBuilder.rebuildFromSaved(&settings)
        let st = getDaemonStatus(settings)
        if st.serviceReachable {
            _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/reload", body: "{}", secret: nil, timeoutSec: 8.0)
            return
        }
        if st.coreRunning {
            let bodyObj = ["path": AppPaths.runtimeConfigPath]
            if let data = try? JSONSerialization.data(withJSONObject: bodyObj),
               let body = String(data: data, encoding: .utf8),
               httpRequestData(method: "PUT", urlStr: "http://127.0.0.1:\(settings.controllerPort)/configs?force=true", body: body, secret: settings.controllerSecret, timeoutSec: 4.0) != nil {
                restoreLocalDefaults(settings)
                return
            }
        }
        try restartCore(&settings)
    }

    func resetAiIpGuard(_ settings: AppSettings, updateLockedIp: Bool) {
        let q = updateLockedIp ? "?update=1" : ""
        let st = getDaemonStatus(settings)
        if st.serviceReachable {
            _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/ai_guard_reset\(q)", body: "{}", secret: nil, timeoutSec: 25.0)
            return
        }
        var s = settings
        selectionLock.lock()
        if updateLockedIp && localGuardIp != "--" {
            s.lockedAiExitIp = localGuardIp
            SettingsStore.save(s)
        }
        localGuardMessage = ""
        selectionLock.unlock()
        restoreLocalDefaults(s)
    }

    func retryDownload(_ settings: AppSettings) {
        _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/retry_download", body: "{}", secret: nil, timeoutSec: 3)
    }

    func triggerHeal(_ settings: AppSettings) {
        let st = getDaemonStatus(settings)
        if st.serviceReachable {
            _ = httpRequestData(method: "POST", urlStr: "http://127.0.0.1:\(settings.servicePort)/heal", body: "{}", secret: nil, timeoutSec: 4.0)
            return
        }
        restoreLocalDefaults(settings)
        _ = httpRequestData(method: "DELETE", urlStr: "http://127.0.0.1:\(settings.controllerPort)/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.5)
    }

    func setMode(_ settings: inout AppSettings, mode: String) {
        settings.mode = mode
        SettingsStore.save(settings)
        let body = "{\"mode\":\"\(mode)\"}"
        _ = httpRequestData(method: "PATCH", urlStr: "http://127.0.0.1:\(settings.controllerPort)/configs", body: body, secret: settings.controllerSecret, timeoutSec: 3.0)
    }

    // MARK: - Nodes & Delay Testing

    func fetchNodes(_ settings: AppSettings) -> (nodes: [ProxyNodeInfo], activeGroup: String, currentSelected: String) {
        fetchGroupNodes(settings, targetGroup: settings.primaryGroupName, fallbackToAnySelector: true)
    }

    func fetchAiGroupNodes(_ settings: AppSettings) -> (nodes: [ProxyNodeInfo], currentAiSelected: String) {
        let res = fetchGroupNodes(settings, targetGroup: settings.aiGroupName, fallbackToAnySelector: false)
        return (res.nodes, res.currentSelected)
    }

    private func fetchGroupNodes(_ settings: AppSettings, targetGroup: String, fallbackToAnySelector: Bool) -> (nodes: [ProxyNodeInfo], activeGroup: String, currentSelected: String) {
        var resolvedGroup = targetGroup
        var currentSelected = ""
        var result: [ProxyNodeInfo] = []

        guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.controllerPort)/proxies", body: nil, secret: settings.controllerSecret, timeoutSec: 3.0),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let proxies = root["proxies"] as? [String: Any] else {
            return (result, resolvedGroup, currentSelected)
        }

        var groupObj = proxies[resolvedGroup] as? [String: Any]
        if groupObj == nil && fallbackToAnySelector {
            for (k, v) in proxies {
                if k == "CareyGuardProbe" || k.caseInsensitiveCompare(settings.aiGroupName) == .orderedSame { continue }
                if let d = v as? [String: Any], (d["type"] as? String)?.caseInsensitiveCompare("Selector") == .orderedSame, k != "GLOBAL" {
                    resolvedGroup = k
                    groupObj = d
                    break
                }
            }
            if groupObj == nil, let g = proxies["GLOBAL"] as? [String: Any] {
                resolvedGroup = "GLOBAL"
                groupObj = g
            }
        }
        guard let gObj = groupObj else { return (result, resolvedGroup, currentSelected) }
        currentSelected = (gObj["now"] as? String) ?? ""
        guard let allList = gObj["all"] as? [String] else { return (result, resolvedGroup, currentSelected) }

        for name in allList {
            if name.isEmpty || NodeScorer.isInfoNode(name) { continue }
            guard let nd = proxies[name] as? [String: Any], nd["all"] == nil,
                  let type = nd["type"] as? String else { continue }
            var info = ProxyNodeInfo(name: name, type: type)
            guard info.isRealNode else { continue }
            if let hist = nd["history"] as? [[String: Any]], let last = hist.last,
               let delay = last["delay"] as? NSNumber {
                info.delay = delay.intValue
            }
            result.append(info)
        }
        return (result, resolvedGroup, currentSelected)
    }

    func readOfflineNodesFromYaml(_ settings: AppSettings) -> (airport: [ProxyNodeInfo], ai: [ProxyNodeInfo]) {
        var airport: [ProxyNodeInfo] = []
        var ai: [ProxyNodeInfo] = []
        guard let content = try? String(contentsOfFile: AppPaths.runtimeConfigPath, encoding: .utf8) else {
            return (airport, ai)
        }

        let lines = content.components(separatedBy: .newlines)
        var allNames: [String] = []
        var memberships: [String: Set<String>] = [:]
        var section = ""
        var group = ""
        var inMembers = false
        for raw in lines {
            let trim = raw.trimmingCharacters(in: .whitespaces)
            if trim.isEmpty || trim.hasPrefix("#") { continue }
            if let first = raw.first, !first.isWhitespace {
                section = trim
                group = ""
                inMembers = false
                continue
            }
            if section == "proxies:" && trim.hasPrefix("- ") {
                let name = extractYamlNameField(trim)
                if ProxyNodeInfo(name: name).isRealNode && !allNames.contains(name) { allNames.append(name) }
            } else if section == "proxy-groups:" {
                if trim.hasPrefix("- name:") || trim.hasPrefix("- {") {
                    group = extractYamlNameField(trim)
                    inMembers = false
                }
                guard group == settings.aiGroupName || group == settings.primaryGroupName else { continue }
                if let range = trim.range(of: #"proxies\s*:"#, options: .regularExpression) {
                    let members = trim[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    inMembers = members.isEmpty
                    if members.hasPrefix("["), let end = members.lastIndex(of: "]") {
                        let items = ConfigBuilder.splitFlowYamlItems(String(members[..<end].dropFirst()))
                        for item in items {
                            memberships[group, default: []].insert(ConfigBuilder.unquoteYaml(item.trimmingCharacters(in: .whitespaces)))
                        }
                    }
                } else if inMembers && trim.hasPrefix("- ") {
                    memberships[group, default: []].insert(ConfigBuilder.unquoteYaml(String(trim.dropFirst(2))))
                }
            }
        }
        for name in allNames {
            if memberships[settings.aiGroupName]?.contains(name) == true { ai.append(ProxyNodeInfo(name: name)) }
            if memberships[settings.primaryGroupName]?.contains(name) ?? (settings.primaryGroupName == "GLOBAL") {
                airport.append(ProxyNodeInfo(name: name))
            }
        }
        return (airport, ai)
    }

    private func extractYamlNameField(_ line: String) -> String {
        let pattern = #"(?:^|[\s{,-])name\s*:\s*(?:"([^"]+)"|'([^']+)'|([^,}]+))"#
        guard let rx = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return "" }
        let ns = line as NSString
        guard let m = rx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return "" }
        for g in 1...3 {
            let r = m.range(at: g)
            if r.location != NSNotFound { return ns.substring(with: r).trimmingCharacters(in: .whitespaces) }
        }
        return ""
    }

    private func putNode(_ settings: AppSettings, group: String, name: String) -> Bool {
        guard let enc = group.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let data = try? JSONSerialization.data(withJSONObject: ["name": name]),
              let body = String(data: data, encoding: .utf8) else { return false }
        return httpRequestData(method: "PUT", urlStr: "http://127.0.0.1:\(settings.controllerPort)/proxies/\(enc)",
                               body: body, secret: settings.controllerSecret, timeoutSec: 3) != nil
    }

    func applyNode(_ settings: AppSettings, group: String, name: String, ai: Bool, status: DaemonStatus) -> String? {
        let failure = "内核未确认切换，请检查节点和服务状态"
        if ai && status.serviceReachable && (settings.aiIpGuardEnabled || status.aiIpDriftDetected) {
            let url = "http://127.0.0.1:\(settings.servicePort)/select_ai"
            guard httpRequestData(method: "POST", urlStr: url, body: "{}", secret: nil, timeoutSec: 25) != nil else {
                let current = getDaemonStatus(settings)
                return current.aiIpDriftDetected ? current.aiIpDriftMessage : failure
            }
        } else if ai && !status.serviceReachable {
            selectionLock.lock(); defer { selectionLock.unlock() }
            switch AiNodeSwitch.apply(settings, target: name, tripped: !localGuardMessage.isEmpty,
                select: { putNode(settings, group: $0, name: $1) },
                flush: {
                    _ = httpRequestData(method: "DELETE", urlStr: "http://127.0.0.1:\(settings.controllerPort)/connections",
                                        body: nil, secret: settings.controllerSecret, timeoutSec: 2.5)
                }, probe: {
                    guard let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.controllerPort)/configs",
                                                     body: nil, secret: settings.controllerSecret, timeoutSec: 2),
                          let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          (config["mode"] as? String)?.lowercased() == "rule" else { return "" }
                    return fetchTraceField(settings: settings, host: "speed.cloudflare.com", path: "/cdn-cgi/trace").ip
                }) {
            case .failed: return failure
            case .blocked(let ip):
                if localGuardMessage.isEmpty {
                    localGuardIp = ip.isEmpty ? "--" : ip
                    localGuardMessage = "AI 出口 IP 未通过校验（检测 \(localGuardIp)），已熔断。"
                }
                return localGuardMessage
            case .selected: break
            }
        } else if !putNode(settings, group: group, name: name) {
            return failure
        }
        let actual = fetchGroupNodes(settings, targetGroup: group, fallbackToAnySelector: false)
        guard actual.currentSelected == name else { return failure }
        if !ai && status.serviceReachable { dismissUnstableAlert(settings) }
        return nil
    }

    private func restoreLocalDefaults(_ settings: AppSettings) {
        guard !settings.defaultDownloadNode.isEmpty || !settings.defaultAiNode.isEmpty || settings.aiIpGuardEnabled else { return }
        for _ in 0..<40 {
            if probeMihomoDirect(settings) { break }
            usleep(150_000)
        }
        let dl = fetchNodes(settings)
        if dl.nodes.contains(where: { $0.name == settings.defaultDownloadNode }) {
            _ = putNode(settings, group: dl.activeGroup, name: settings.defaultDownloadNode)
        }
        let names = fetchAiGroupNodes(settings).nodes.map(\.name)
        let pin = settings.defaultAiNode.isEmpty ? settings.aiSelectedNode : settings.defaultAiNode
        if !pin.isEmpty && !names.contains(pin) {
            _ = putNode(settings, group: settings.aiGroupName, name: "REJECT")
            return
        }
        let target = names.contains(settings.defaultAiNode) ? settings.defaultAiNode :
            (settings.aiIpGuardEnabled ? (names.contains(settings.aiSelectedNode) ? settings.aiSelectedNode : names.first) : nil)
        if let target {
            _ = applyNode(settings, group: settings.aiGroupName, name: target, ai: true, status: DaemonStatus())
        }
    }

    func testNodeDelay(_ settings: AppSettings, nodeName: String) -> Int {
        let enc = nodeName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? nodeName
        let probe = NodeScorer.getProbeUrl(settings).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let urlStr = "http://127.0.0.1:\(settings.controllerPort)/proxies/\(enc)/delay?timeout=4500&url=\(probe)"
        guard let data = httpRequestData(method: "GET", urlStr: urlStr, body: nil, secret: settings.controllerSecret, timeoutSec: 5.5),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let val = (d["delay"] as? NSNumber)?.intValue else { return 0 }
        return val
    }

    // MARK: - Dual-Channel Exit IPs & Claude 8-Item Audit

    func fetchDualChannelIps(_ settings: AppSettings) -> (aiIp: String, downloadIp: String) {
        let aiIp = fetchTraceField(settings: settings, host: "claude.ai", path: "/cdn-cgi/trace").ip
        let dlIp = fetchTraceField(settings: settings, host: "www.cloudflare.com", path: "/cdn-cgi/trace").ip
        return (aiIp, dlIp)
    }

    private func fetchTraceField(settings: AppSettings, host: String, path: String) -> (ok: Bool, ip: String, loc: String, ms: Int) {
        guard let url = URL(string: "https://\(host)\(path)") else { return (false, "--", "--", 0) }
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
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6.0)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36", forHTTPHeaderField: "User-Agent")

        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        let t0 = Date()
        var ok = false
        var ip = "--"
        var loc = "--"
        var ms = 0

        session.dataTask(with: req) { data, resp, err in
            if err == nil, let http = resp as? HTTPURLResponse, (200...399).contains(http.statusCode),
               let d = data, let txt = String(data: d, encoding: .utf8) {
                ok = true
                ms = Int(Date().timeIntervalSince(t0) * 1000)
                for line in txt.components(separatedBy: .newlines) {
                    if line.hasPrefix("ip=") {
                        let v = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                        if !v.isEmpty { ip = v }
                    } else if line.hasPrefix("loc=") {
                        let v = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces).uppercased()
                        if !v.isEmpty { loc = v }
                    }
                }
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 6.5)
        session.invalidateAndCancel()
        return (ok, ip, loc, ms)
    }

    func runClaudeQualityCheck(_ settings: AppSettings, status st: DaemonStatus, currentNode: String) -> ClaudeCheckResult {
        var res = ClaudeCheckResult()
        res.checkedAt = DateFormatting.nowLocalTimeString()
        res.coreRunning = st.coreRunning
        res.serviceRunning = st.serviceReachable
        res.currentNodeName = !st.activeAiNode.isEmpty ? "\(st.activeAiNode) (AI 代理通道)" : currentNode
        res.tunOn = settings.tunEnabled
        res.strictRouteOn = settings.strictRoute
        res.systemProxyOff = !isMacSystemProxyEnabled()
        res.blockQuicOn = settings.blockQuic
        res.nodeLocked = !res.currentNodeName.isEmpty && !res.currentNodeName.contains("自动") && !res.currentNodeName.contains("故障")

        let doh = checkAllMacBrowsersSecureDns()
        res.browserDohSafe = doh.allSafe
        res.browserCount = doh.foundCount
        res.browserDohSummary = doh.summary

        let ipv6 = checkMacIpv6Status()
        res.ipv6DisabledSafe = ipv6.safe
        res.ipv6Summary = ipv6.summary

        let ks = checkKillSwitchAndPrivateRelay(st: st)
        res.killSwitchActive = ks.killSwitchActive
        res.privateRelayOffSafe = ks.privateRelayOff
        res.killSwitchSummary = ks.summary

        let lockedIp = settings.lockedAiExitIp.trimmingCharacters(in: .whitespacesAndNewlines)
        res.aiIpGuardSafe = settings.aiIpGuardEnabled && !lockedIp.isEmpty && !st.aiIpDriftDetected
        if st.aiIpDriftDetected {
            res.aiIpGuardSummary = "检测到 IP 漂移，已自动熔断拦截"
        } else if settings.aiIpGuardEnabled && !lockedIp.isEmpty {
            res.aiIpGuardSummary = "已锁定纯净 IP：\(lockedIp)"
        } else {
            res.aiIpGuardSummary = "未锁定出口 IP（建议在首页 AI 卡片点锁图标绑定）"
        }

        guard st.coreRunning else { return res }

        let primary = fetchTraceField(settings: settings, host: "claude.ai", path: "/cdn-cgi/trace")
        if primary.ok {
            res.claudeReachable = true
            res.claudeLatencyMs = primary.ms
            res.exitIp = primary.ip
            res.exitRegion = primary.loc
            res.regionAllowedForClaude = isClaudeAllowedCountry(primary.loc)
        } else {
            let fb = fetchTraceField(settings: settings, host: "cloudflare.com", path: "/cdn-cgi/trace")
            res.exitIp = fb.ip
            res.exitRegion = fb.loc
            res.regionAllowedForClaude = isClaudeAllowedCountry(fb.loc)
        }
        return res
    }

    private func isClaudeAllowedCountry(_ loc: String) -> Bool {
        if loc.isEmpty || loc == "--" { return false }
        let blocked: Set<String> = ["CN", "HK", "MO", "RU", "BY", "KP", "IR", "SY", "CU"]
        return !blocked.contains(loc.uppercased())
    }

    // MARK: - macOS IPv6 & pf Kill-Switch / Private Relay Check

    func checkMacIpv6Status() -> (safe: Bool, summary: String) {
        let skipKeywords = ["tailscale", "shadowrocket", "clash", "surge", "wireguard", "openvpn", "vpn", "sing-box", "hiddify", "v2ray", "mihomo"]
        let services = listActiveNetworkServices().filter { svc in
            let l = svc.lowercased()
            return !skipKeywords.contains(where: { l.contains($0) })
        }
        var risky: [String] = []
        for svc in services {
            if let info = runCmd("/usr/sbin/networksetup", ["-getinfo", svc]) {
                for line in info.components(separatedBy: .newlines) where line.hasPrefix("IPv6:") {
                    if !line.localizedCaseInsensitiveContains("Off") {
                        risky.append(svc)
                    }
                }
            }
        }
        if risky.isEmpty {
            return (true, "共 \(services.count) 个物理网卡已关闭 IPv6（零 IPv6 旁路泄露）")
        }
        return (false, "检测到物理网卡开启 IPv6：\(risky.joined(separator: "、"))（点右侧一键关闭）")
    }

    func checkKillSwitchAndPrivateRelay(st: DaemonStatus) -> (killSwitchActive: Bool, privateRelayOff: Bool, summary: String) {
        let ksFlag = "/Library/Application Support/CareyClash/data/killswitch.active"
        let ksActive = st.killSwitchActive || FileManager.default.fileExists(atPath: ksFlag)

        var privateRelayOn = false
        if let out = runCmd("/usr/bin/defaults", ["read", "com.apple.networkserviceproxy", "NSPPrivacyProxyEnabled"]),
           out.trimmingCharacters(in: .whitespacesAndNewlines) == "1" {
            privateRelayOn = true
        }
        let relaySafe = !privateRelayOn

        if ksActive && relaySafe {
            return (true, true, "内核 pf 断网锁生效中 · iCloud 专用代理已关")
        } else if !ksActive && !relaySafe {
            return (false, false, "未开 pf 断网锁，且检测到 iCloud 专用代理开启（易跳 IP）")
        } else if !relaySafe {
            return (ksActive, false, "pf 已开，但检测到 iCloud 专用代理开启（建议系统设置关闭）")
        } else {
            return (false, true, "pf 内核防泄露锁未开启（开启后核心重启零泄露）")
        }
    }

    // MARK: - macOS Browser Secure DNS (DoH) Scanner

    func checkAllMacBrowsersSecureDns() -> (allSafe: Bool, foundCount: Int, summary: String) {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var foundCount = 0
        var safeNames: [String] = []
        var riskyNames: [String] = []

        struct ChromiumSpec {
            let name: String
            let appPaths: [String]
            let domain: String
            let localState: String
        }

        let chromiumBrowsers: [ChromiumSpec] = [
            ChromiumSpec(name: "Chrome", appPaths: ["/Applications/Google Chrome.app", "\(home)/Applications/Google Chrome.app"], domain: "com.google.Chrome", localState: "\(home)/Library/Application Support/Google/Chrome/Local State"),
            ChromiumSpec(name: "Edge", appPaths: ["/Applications/Microsoft Edge.app", "\(home)/Applications/Microsoft Edge.app"], domain: "com.microsoft.edgemac", localState: "\(home)/Library/Application Support/Microsoft Edge/Local State"),
            ChromiumSpec(name: "Brave", appPaths: ["/Applications/Brave Browser.app", "\(home)/Applications/Brave Browser.app"], domain: "com.brave.Browser", localState: "\(home)/Library/Application Support/BraveSoftware/Brave-Browser/Local State"),
            ChromiumSpec(name: "Vivaldi", appPaths: ["/Applications/Vivaldi.app", "\(home)/Applications/Vivaldi.app"], domain: "com.vivaldi.Vivaldi", localState: "\(home)/Library/Application Support/Vivaldi/Local State")
        ]

        for b in chromiumBrowsers {
            let installed = b.appPaths.contains { fm.fileExists(atPath: $0) } || fm.fileExists(atPath: b.localState)
            if !installed { continue }
            foundCount += 1
            if isMacChromiumDohDisabled(domain: b.domain, localStatePath: b.localState) {
                safeNames.append(b.name)
            } else {
                riskyNames.append(b.name)
            }
        }

        let ffPaths = ["/Applications/Firefox.app", "\(home)/Applications/Firefox.app"]
        let ffProfiles = "\(home)/Library/Application Support/Firefox/Profiles"
        if ffPaths.contains(where: { fm.fileExists(atPath: $0) }) || fm.fileExists(atPath: ffProfiles) {
            foundCount += 1
            if isMacFirefoxDohDisabled(profilesDir: ffProfiles) {
                safeNames.append("Firefox")
            } else {
                riskyNames.append("Firefox")
            }
        }

        if foundCount == 0 {
            return (true, 0, "未检测到常见浏览器")
        }
        if riskyNames.isEmpty {
            return (true, foundCount, "共 \(foundCount) 个浏览器已全部安全关闭（\(safeNames.joined(separator: "、"))）")
        }
        return (false, foundCount, "检测 \(foundCount) 个浏览器，风险开启：\(riskyNames.joined(separator: "、"))（点右侧一键关闭）")
    }

    private func isMacChromiumDohDisabled(domain: String, localStatePath: String) -> Bool {
        // 1. Check Managed Preferences or User Defaults
        for plistPath in ["/Library/Managed Preferences/\(domain).plist", "\(NSHomeDirectory())/Library/Preferences/\(domain).plist"] {
            if let dict = NSDictionary(contentsOfFile: plistPath) as? [String: Any],
               let mode = dict["DnsOverHttpsMode"] as? String {
                return mode.caseInsensitiveCompare("off") == .orderedSame
            }
        }
        if let out = runCmd("/usr/bin/defaults", ["read", domain, "DnsOverHttpsMode"]) {
            let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.caseInsensitiveCompare("off") == .orderedSame
            }
        }
        // 2. Fallback to Chromium Local State JSON
        if let txt = try? String(contentsOfFile: localStatePath, encoding: .utf8),
           let range = txt.range(of: #""dns_over_https"\s*:\s*\{[^}]*"mode"\s*:\s*"([^"]+)""#, options: .regularExpression) {
            let sub = String(txt[range]).lowercased()
            return sub.contains("\"off\"")
        }
        return false
    }

    private func isMacFirefoxDohDisabled(profilesDir: String) -> Bool {
        for polPath in [
            "/Applications/Firefox.app/Contents/Resources/distribution/policies.json",
            "/Library/Application Support/Mozilla/policies.json"
        ] {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: polPath)),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let policies = obj["policies"] as? [String: Any],
               let doh = policies["DNSOverHTTPS"] as? [String: Any],
               let enabled = doh["Enabled"] as? Bool, !enabled {
                return true
            }
        }
        if let dirs = try? FileManager.default.contentsOfDirectory(atPath: profilesDir) {
            for d in dirs {
                let prefs = (profilesDir as NSString).appendingPathComponent("\(d)/prefs.js")
                if let txt = try? String(contentsOfFile: prefs, encoding: .utf8),
                   txt.contains("network.trr.mode\", 5") {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - 3-Stage Pipeline & macOS Competing Proxy Detection

    private static let competingProxyPatterns: [(pattern: String, display: String)] = [
        ("flclash", "FlClash"),
        ("nanoclash", "NanoClash"),
        ("clash-nano", "Clash Nano"),
        ("clash-verge", "Clash Verge"),
        ("verge-mihomo", "Clash Verge"),
        ("clash-nyanpasu", "Clash Nyanpasu"),
        ("nyanpasu", "Clash Nyanpasu"),
        ("clashx", "ClashX"),
        ("clashmi", "ClashMi"),
        ("v2rayu", "V2rayU"),
        ("v2ray", "v2ray"),
        ("xray", "Xray"),
        ("sing-box", "sing-box"),
        ("hiddify", "Hiddify"),
        ("nekobox", "NekoBox"),
        ("surge", "Surge"),
        ("stash", "Stash"),
        ("loon", "Loon"),
        ("shadowrocket", "Shadowrocket"),
        ("macpackettunnel", "Shadowrocket (PacketTunnel)"),
        ("shadowsocksx", "ShadowsocksX")
    ]

    func detectCompetingProxyProcess() -> String {
        guard let psOut = runCmd("/bin/ps", ["-axo", "pid=,comm=,args="]) else { return "" }
        let ownCorePath = URL(fileURLWithPath: AppPaths.coreBinPath).standardizedFileURL.path.lowercased()
        let selfPid = ProcessInfo.processInfo.processIdentifier
        var mihomoCount = 0

        for line in psOut.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count >= 2, let pid = Int32(parts[0]), pid != selfPid else { continue }
            let full = trimmed.lowercased()
            if full.contains("careyclash") || full.contains("tailscale") { continue }

            for item in Self.competingProxyPatterns {
                if full.contains(item.pattern) {
                    return item.display
                }
            }
            let comm = String(parts[1]).lowercased()
            if comm.hasSuffix("/mihomo") || comm == "mihomo" || comm.contains("clash-meta") {
                mihomoCount += 1
                if !full.contains(ownCorePath) && !full.contains("/library/application support/careyclash") {
                    return "其他 Mihomo 内核"
                }
            }
        }
        if mihomoCount > 1 { return "其他 Mihomo 内核" }
        return ""
    }

    private func checkRecentCoreLogErrors() -> (portErr: Bool, tunErr: Bool, detail: String) {
        guard let text = try? String(contentsOfFile: AppPaths.coreLogPath, encoding: .utf8) else {
            return (false, false, "")
        }
        let allLines = text.components(separatedBy: .newlines)
        var startIdx = max(0, allLines.count - 60)
        for i in stride(from: allLines.count - 1, through: max(0, allLines.count - 120), by: -1) {
            if allLines[i].contains("=== CAREYCLASH_CORE_SESSION_START ===") {
                startIdx = i + 1
                break
            }
        }
        var portErr = false
        var tunErr = false
        var detail = ""
        for i in startIdx..<allLines.count {
            let ln = allLines[i].lowercased()
            if ln.contains("address already in use") || ln.contains("bind:") {
                portErr = true
                detail = "本地混合代理端口被其他程序占用（bind error）"
            }
            if ln.contains("start tun listening error") || ln.contains("configure tun interface") || ln.contains("operation not permitted") && ln.contains("utun") {
                tunErr = true
                detail = "TUN 虚拟网卡创建失败（请先安装后台守护服务或检查端口/权限冲突）"
            }
        }
        return (portErr, tunErr, detail)
    }

    func probeProxy204(_ settings: AppSettings) -> Bool {
        guard let url = URL(string: "http://cp.cloudflare.com/generate_204") else { return false }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.5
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
        _ = sem.wait(timeout: .now() + 4.0)
        session.invalidateAndCancel()
        return ok
    }

    func inspectPipelineAndConflicts(_ settings: AppSettings, status st: DaemonStatus) -> PipelineHealth {
        var h = PipelineHealth()
        let competing = detectCompetingProxyProcess()
        let logCheck = checkRecentCoreLogErrors()

        if !st.coreRunning {
            h.appToCoreOk = false
            h.appToCoreIssueTitle = "代理核心未启动"
            h.appToCoreIssueDetail = "CareyClash 的 Mihomo 内核当前处于停止状态，本机流量尚未接入代理核心。"
            h.appToCoreFixAction = "start_core"

            h.coreToProxyOk = false
            h.coreToProxyIssueTitle = "代理通道未建立"
            h.coreToProxyIssueDetail = "请先启动代理核心，建立双通道代理链路。"
            h.coreToProxyFixAction = "start_core"
            h.competingProxyName = competing
            return h
        }

        if !competing.isEmpty || logCheck.portErr || logCheck.tunErr {
            let who = !competing.isEmpty ? competing : "其他代理程序"
            h.competingProxyDetected = !competing.isEmpty || logCheck.portErr
            h.competingProxyName = who
            h.appToCoreOk = false
            h.appToCoreIssueTitle = logCheck.tunErr && competing.isEmpty
                ? "TUN 权限不足或虚拟网卡冲突"
                : "检测到 \(who) 冲突，CareyClash 失效中"
            h.appToCoreIssueDetail = !logCheck.detail.isEmpty
                ? "检测到异常：\(logCheck.detail)。点击下方「一键修复」可清理冲突核心或安装守护服务并重启 CareyClash。"
                : "检测到本机同时运行了 \(who)，后启动的代理会接管端口或 TUN 虚拟网卡，导致 CareyClash 失效。点击「一键修复」即可重启核心并夺回接管。"
            h.appToCoreFixAction = logCheck.tunErr && competing.isEmpty ? "install_daemon" : "takeover"

            h.coreToProxyOk = false
            h.coreToProxyIssueTitle = "代理链路异常（\(who)）"
            h.coreToProxyIssueDetail = "当前流量未经过 CareyClash 节点，IP 与延迟检测已暂停。点击「一键修复」重启核心即可恢复。"
            h.coreToProxyFixAction = h.appToCoreFixAction
            return h
        }

        if settings.disableSystemProxy && isMacSystemProxyEnabled() {
            h.appToCoreOk = false
            h.appToCoreIssueTitle = "macOS 系统代理冲突"
            h.appToCoreIssueDetail = "检测到 macOS 网络设置中开启了系统代理，可能与 CareyClash 的 TUN 模式冲突并导致浏览器走错端口。点击「一键修复」立即关闭系统代理。"
            h.appToCoreFixAction = "disable_sysproxy"
        } else {
            h.appToCoreOk = true
        }

        if st.wifiBypassActive || probeProxy204(settings) {
            h.coreToProxyOk = true
        } else {
            h.coreToProxyOk = false
            h.coreToProxyIssueTitle = "代理节点无法连通外网"
            h.coreToProxyIssueDetail = "应用已连接到本地核心，但当前选中节点无法访问外网（可能是节点超时、波动或本机断网）。点击「一键修复」刷新连接并尝试恢复。"
            h.coreToProxyFixAction = "heal"
        }
        return h
    }

    func forceTakeoverAndRestartCore(_ settings: inout AppSettings) throws {
        if let psOut = runCmd("/bin/ps", ["-axo", "pid=,comm=,args="]) {
            let ownCorePath = URL(fileURLWithPath: AppPaths.coreBinPath).standardizedFileURL.path.lowercased()
            let selfPid = ProcessInfo.processInfo.processIdentifier
            for line in psOut.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard parts.count >= 2, let pid = Int32(parts[0]), pid != selfPid else { continue }
                let full = trimmed.lowercased()
                if full.contains("careyclash") || full.contains("tailscale") { continue }
                var shouldKill = Self.competingProxyPatterns.contains { full.contains($0.pattern) }
                let comm = String(parts[1]).lowercased()
                if !shouldKill && (comm.hasSuffix("/mihomo") || comm == "mihomo" || comm.contains("clash-meta")) {
                    if !full.contains(ownCorePath) && !full.contains("/library/application support/careyclash") {
                        shouldKill = true
                    }
                }
                if shouldKill {
                    kill(pid, SIGTERM)
                }
            }
        }
        disableMacSystemProxy()
        usleep(550_000)
        try restartCore(&settings)
        usleep(900_000)
    }

    // MARK: - Recent Domains, Natural Rule Commands & Weekly Suggestions

    func fetchRecentDomains(_ settings: AppSettings, limit: Int) -> [RecentDomainItem] {
        var map: [String: RecentDomainItem] = [:]

        if let data = httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.controllerPort)/connections", body: nil, secret: settings.controllerSecret, timeoutSec: 2.0),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let conns = root["connections"] as? [[String: Any]] {
            for cd in conns {
                guard let meta = cd["metadata"] as? [String: Any],
                      let host = (meta["host"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased(),
                      !host.isEmpty, host.contains(".") else { continue }
                let rootDom = extractRootDomain(host)
                var routeLabel = "代理"
                if let chains = cd["chains"] as? [String], let first = chains.first {
                    if first.caseInsensitiveCompare("DIRECT") == .orderedSame { routeLabel = "直连" }
                    else if chains.contains(where: { $0.caseInsensitiveCompare(settings.aiGroupName) == .orderedSame }) { routeLabel = "AI落地" }
                    else { routeLabel = first }
                }
                if var item = map[rootDom] {
                    item.hits += 1
                    map[rootDom] = item
                } else {
                    map[rootDom] = RecentDomainItem(host: rootDom, route: routeLabel, hits: 1)
                }
            }
        }

        let db = HabitStore.load()
        let entries = db.domains.values.sorted { $0.hits > $1.hits }
        for e in entries {
            let rootDom = extractRootDomain(e.host)
            if rootDom.isEmpty || map[rootDom] != nil { continue }
            let rt = e.directHits > e.proxyHits ? "直连" : "代理"
            map[rootDom] = RecentDomainItem(host: rootDom, route: rt, hits: e.hits)
            if map.count >= limit { break }
        }

        return Array(map.values.sorted { $0.hits > $1.hits }.prefix(limit))
    }

    func generateWeeklyRuleSuggestions(_ settings: AppSettings) -> [RuleSuggestion] {
        var suggestions: [RuleSuggestion] = []
        let db = HabitStore.load()
        var existing = Set(settings.customRules.map { $0.lowercased() })
        let entries = db.domains.values.sorted { $0.hits > $1.hits }

        let aiHints = ["claude", "anthropic", "openai", "chatgpt", "gemini", "cursor", "copilot", "huggingface", "vercel", "perplexity", "antigravity"]
        let cnHints = [".cn", "baidu.com", "qq.com", "weixin.qq.com", "taobao.com", "jd.com", "bilibili.com", "zhihu.com", "aliyun.com", "dingtalk.com", "feishu.cn"]

        for e in entries {
            if e.hits < 3 { continue }
            let rootDom = extractRootDomain(e.host)
            if rootDom.isEmpty { continue }

            if aiHints.contains(where: { rootDom.contains($0) }) && e.directHits > 0 {
                let rule = "DOMAIN-SUFFIX,\(rootDom),{AI}"
                if !existing.contains(rule.lowercased()) {
                    suggestions.append(RuleSuggestion(ruleLine: rule, reason: "高频 AI 域（访问 \(e.hits) 次），建议固化走纯净 AI 落地通道"))
                    existing.insert(rule.lowercased())
                }
            }
            if cnHints.contains(where: { rootDom.hasSuffix($0) }) && e.proxyHits > 0 {
                let rule = "DOMAIN-SUFFIX,\(rootDom),DIRECT"
                if !existing.contains(rule.lowercased()) {
                    suggestions.append(RuleSuggestion(ruleLine: rule, reason: "高频国内域（曾误走代理 \(e.proxyHits) 次），建议直连提速省流量"))
                    existing.insert(rule.lowercased())
                }
            }
            if suggestions.count >= 6 { break }
        }

        if suggestions.isEmpty {
            suggestions.append(RuleSuggestion(
                ruleLine: "DOMAIN-SUFFIX,perplexity.ai,{AI}",
                reason: "习惯数据积累中（已采集 \(db.domains.count) 个域名），可点击上方最近访问域名一键设规则"
            ))
        }
        return suggestions
    }

    func applyNaturalRuleCommand(_ settings: inout AppSettings, cmd: String) throws -> String {
        let raw = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            throw NSError(domain: "CareyClash", code: 2, userInfo: [NSLocalizedDescriptionKey: "请输入规则指令，例如：直连 baidu.com、AI落地 claude.ai 或 机场 youtube.com"])
        }
        let lower = raw.lowercased()
        let ruleLine: String
        if raw.hasPrefix("直连 ") || lower.hasPrefix("direct ") {
            let domain = String(raw[raw.index(after: raw.firstIndex(of: " ")!)...]).trimmingCharacters(in: .whitespaces)
            ruleLine = "DOMAIN-SUFFIX,\(domain),DIRECT"
        } else if lower.hasPrefix("ai落地 ") || lower.hasPrefix("ai ") {
            let domain = String(raw[raw.index(after: raw.firstIndex(of: " ")!)...]).trimmingCharacters(in: .whitespaces)
            ruleLine = "DOMAIN-SUFFIX,\(domain),{AI}"
        } else if raw.hasPrefix("代理 ") || raw.hasPrefix("机场 ") || lower.hasPrefix("proxy ") {
            let domain = String(raw[raw.index(after: raw.firstIndex(of: " ")!)...]).trimmingCharacters(in: .whitespaces)
            ruleLine = "DOMAIN-SUFFIX,\(domain),{PROXY}"
        } else if raw.hasPrefix("屏蔽 ") || raw.hasPrefix("拦截 ") || lower.hasPrefix("reject ") {
            let domain = String(raw[raw.index(after: raw.firstIndex(of: " ")!)...]).trimmingCharacters(in: .whitespaces)
            ruleLine = "DOMAIN-SUFFIX,\(domain),REJECT"
        } else if raw.contains(",") {
            ruleLine = raw
        } else {
            throw NSError(domain: "CareyClash", code: 3, userInfo: [NSLocalizedDescriptionKey: "格式示例：「直连 baidu.com」「AI落地 cursor.sh」「机场 youtube.com」「屏蔽 ads.com」"])
        }

        let parts = ruleLine.split(separator: ",")
        if parts.count >= 2 {
            let targetDom = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
            settings.customRules.removeAll { $0.lowercased().contains(",\(targetDom),") }
        }
        settings.customRules.insert(ruleLine, at: 0)
        SettingsStore.save(settings)
        if getDaemonStatus(settings).coreRunning {
            try? hotReloadConfig(&settings)
        }
        return ruleLine
    }

    private func extractRootDomain(_ host: String) -> String {
        let parts = host.split(separator: ".")
        guard parts.count >= 2 else { return host }
        return "\(parts[parts.count - 2]).\(parts[parts.count - 1])"
    }

    // MARK: - Local Fallback Core Process (when LaunchDaemon not yet installed)

    private func probeMihomoDirect(_ settings: AppSettings) -> Bool {
        httpRequestData(method: "GET", urlStr: "http://127.0.0.1:\(settings.controllerPort)/version", body: nil, secret: settings.controllerSecret, timeoutSec: 1.0) != nil
    }

    private func isLocalCoreAlive() -> Bool {
        localLock.lock(); defer { localLock.unlock() }
        return localCoreProc?.isRunning ?? false
    }

    private func startLocalCore(_ settings: AppSettings) throws {
        localLock.lock(); defer { localLock.unlock() }
        let bin = AppPaths.coreBinPath
        guard FileManager.default.isExecutableFile(atPath: bin) else {
            throw NSError(domain: "CareyClash", code: 4, userInfo: [NSLocalizedDescriptionKey: "未找到 Mihomo 内核：\(bin)"])
        }
        AppPaths.ensureOfflineGeoAssets()
        stopLocalCoreUnlocked()
        appendLocalLog("=== CAREYCLASH_CORE_SESSION_START ===")

        // In unprivileged local fallback mode, if user has TUN enabled without root, mihomo would fail on utun;
        // advise installing LaunchDaemon via PipelineHealth while still trying clean start.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-d", AppPaths.dataDir, "-f", AppPaths.runtimeConfigPath]
        p.currentDirectoryURL = URL(fileURLWithPath: AppPaths.dataDir)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if !d.isEmpty, let txt = String(data: d, encoding: .utf8) {
                for line in txt.components(separatedBy: .newlines) where !line.isEmpty {
                    self?.appendLocalLog(line)
                }
            }
        }
        try p.run()
        localCoreProc = p
    }

    func stopLocalCore() {
        localLock.lock(); defer { localLock.unlock() }
        stopLocalCoreUnlocked()
    }

    private func stopLocalCoreUnlocked() {
        guard let p = localCoreProc else { return }
        if p.isRunning {
            p.terminate()
            usleep(300_000)
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        localCoreProc = nil
    }

    private func appendLocalLog(_ line: String) {
        let data = Data((line + "\n").utf8)
        let path = AppPaths.coreLogPath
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

    // MARK: - HTTP & Process Helpers

    private func httpRequestData(method: String, urlStr: String, body: String?, secret: String?, timeoutSec: TimeInterval) -> Data? {
        guard let url = URL(string: urlStr) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSec)
        req.httpMethod = method
        if let s = secret, !s.isEmpty { req.setValue("Bearer \(s)", forHTTPHeaderField: "Authorization") }
        if let b = body {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = b.data(using: .utf8)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = timeoutSec
        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        var out: Data?
        session.dataTask(with: req) { data, resp, err in
            if err == nil, let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                out = data ?? Data()
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeoutSec + 0.5)
        session.invalidateAndCancel()
        return out
    }

    private func runCmd(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            // Read pipe BEFORE waitUntilExit to prevent 64KB kernel pipe deadlock on large `ps` output
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
