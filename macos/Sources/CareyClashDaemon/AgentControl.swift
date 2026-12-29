import Foundation
import Darwin
import CareyClashShared

// MARK: - Token Manager (Local CLI/stdio + Remote Tailscale MCP)

final class AgentTokenManager {
    private let lock = NSLock()
    private var localTokenCache: String = ""
    private var remoteTokenCache: String = ""

    private var remoteTokenPath: String {
        if geteuid() == 0 {
            return "/var/db/com.careyclash.mcp-token"
        }
        return (AppPaths.dataDir as NSString).appendingPathComponent(".mcp-remote-token")
    }

    func localToken() -> String {
        lock.lock(); defer { lock.unlock() }
        if localTokenCache.count == 64 { return localTokenCache }
        let path = AppPaths.localAgentTokenPath
        if let existing = readStrictToken(path: path) {
            localTokenCache = existing
            return existing
        }
        let fresh = generateHex64()
        writeStrictToken(path: path, value: fresh, mode: 0o644)
        localTokenCache = fresh
        return fresh
    }

    func remoteToken() -> String {
        lock.lock(); defer { lock.unlock() }
        if remoteTokenCache.count == 64 { return remoteTokenCache }
        let path = remoteTokenPath
        if let existing = readStrictToken(path: path) {
            remoteTokenCache = existing
            return existing
        }
        let fresh = generateHex64()
        writeStrictToken(path: path, value: fresh, mode: 0o600)
        remoteTokenCache = fresh
        return fresh
    }

    func rotate(scope: String) -> (local: String, remote: String) {
        lock.lock(); defer { lock.unlock() }
        if scope == "local" || scope == "all" {
            let fresh = generateHex64()
            writeStrictToken(path: AppPaths.localAgentTokenPath, value: fresh, mode: 0o644)
            localTokenCache = fresh
        }
        if scope == "remote" || scope == "all" {
            let fresh = generateHex64()
            writeStrictToken(path: remoteTokenPath, value: fresh, mode: 0o600)
            remoteTokenCache = fresh
        }
        return (localTokenCache, remoteTokenCache)
    }

    private func generateHex64() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        arc4random_buf(&bytes, bytes.count)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func readStrictToken(path: String) -> String? {
        guard let txt = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let clean = txt.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.count == 64 ? clean : nil
    }

    private func writeStrictToken(path: String, value: String, mode: mode_t) {
        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, mode)
        guard fd >= 0 else { return }
        defer { close(fd) }
        _ = value.withCString { write(fd, $0, 64) }
        fchmod(fd, mode)
    }
}

// MARK: - Agent Control Engine (6 MCP Tools + 3 Resources + Guardrails)

final class AgentControlEngine {
    unowned let engine: DaemonEngine
    let tokens = AgentTokenManager()
    private let mutationLock = NSLock()
    private var pendingRollbackWorkItem: DispatchWorkItem?
    private let rollbackQueue = DispatchQueue(label: "com.careyclash.agent.rollback")

    init(engine: DaemonEngine) {
        self.engine = engine
    }

    // MARK: - Desktop Metadata (Loopback Only)

    func desktopMeta() -> [String: Any] {
        let s = SettingsStore.load()
        let tsEndpoint = EmergencyEndpoint.tunnel()
        let remoteTok = tokens.remoteToken()
        let localEff = AgentPermission.effective(configured: s.agentLocalPermission, leaseExpiresAt: s.agentLocalLeaseExpiresAt)
        let remoteEff = AgentPermission.effective(configured: s.agentRemotePermission, leaseExpiresAt: s.agentRemoteLeaseExpiresAt)
        let tailUrl = tsEndpoint != nil ? "http://\(tsEndpoint!.ip):29093/mcp" : "http://127.0.0.1:29093/mcp"
        return [
            "ok": true,
            "version": AppSettings.appVersion,
            "cliPath": AppPaths.cliBinPath,
            "localEnabled": s.agentLocalEnabled,
            "localEffectivePermission": localEff.effective.rawValue,
            "localLeaseExpired": localEff.leaseExpired,
            "remoteEnabled": s.agentRemoteEnabled,
            "remoteEffectivePermission": remoteEff.effective.rawValue,
            "remoteLeaseExpired": remoteEff.leaseExpired,
            "tailscaleIp": tsEndpoint?.ip ?? "",
            "remoteMcpUrl": tailUrl,
            "remoteTokenMasked": String(remoteTok.prefix(6)) + "••••••••" + String(remoteTok.suffix(4)),
            "remoteToken": remoteTok,
            "mcpConfigJson": AgentSkillTemplate.mcpConfigJson(cliPath: AppPaths.cliBinPath),
            "snapshotsCount": SnapshotStore.list(limit: 20).count,
            "recentAuditCount": AuditStore.list(limit: 30).count
        ]
    }

    // MARK: - MCP JSON-RPC 2.0 Entry Point

    func handleMcpJsonRpc(_ requestObj: [String: Any], channel: String) -> [String: Any]? {
        let id = requestObj["id"]
        let method = requestObj["method"] as? String ?? ""
        let params = requestObj["params"] as? [String: Any] ?? [:]

        // Notifications have no id and expect no JSON-RPC reply
        if method.hasPrefix("notifications/") && id == nil {
            return nil
        }

        func okResp(_ result: Any) -> [String: Any] {
            var r: [String: Any] = ["jsonrpc": "2.0", "result": result]
            if let id = id { r["id"] = id }
            return r
        }
        func errResp(_ code: Int, _ msg: String) -> [String: Any] {
            var r: [String: Any] = ["jsonrpc": "2.0", "error": ["code": code, "message": msg]]
            if let id = id { r["id"] = id }
            return r
        }

        switch method {
        case "initialize":
            let reqVersion = (params["protocolVersion"] as? String) ?? "2024-11-05"
            return okResp([
                "protocolVersion": reqVersion,
                "capabilities": [
                    "tools": ["listChanged": false],
                    "resources": ["subscribe": false, "listChanged": false]
                ],
                "serverInfo": [
                    "name": "careyclash",
                    "version": AppSettings.appVersion
                ]
            ])

        case "ping":
            return okResp([:])

        case "tools/list":
            return okResp(["tools": Self.mcpToolDefinitions()])

        case "resources/list":
            return okResp([
                "resources": [
                    ["uri": "careyclash://status", "name": "CareyClash Status", "mimeType": "application/json"],
                    ["uri": "careyclash://routing", "name": "CareyClash Custom Routing", "mimeType": "application/json"],
                    ["uri": "careyclash://audit", "name": "CareyClash Agent Audit", "mimeType": "application/json"]
                ]
            ])

        case "resources/read":
            let uri = params["uri"] as? String ?? ""
            let toolCall: (String, [String: Any])
            switch uri {
            case "careyclash://status":
                toolCall = ("careyclash_status", ["action": "status"])
            case "careyclash://routing":
                toolCall = ("careyclash_routing", ["action": "rule-list"])
            case "careyclash://audit":
                toolCall = ("careyclash_audit", ["action": "audit-list", "limit": 20])
            default:
                return errResp(-32602, "Unknown resource URI: \(uri)")
            }
            let payload = invokeTool(name: toolCall.0, args: toolCall.1, channel: channel)
            let txt = jsonString(payload)
            return okResp([
                "contents": [
                    ["uri": uri, "mimeType": "application/json", "text": txt]
                ]
            ])

        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            let result = invokeTool(name: name, args: args, channel: channel)
            let isErr = (result["ok"] as? Bool) == false
            return okResp([
                "content": [
                    ["type": "text", "text": jsonString(result)]
                ],
                "isError": isErr
            ])

        default:
            return errResp(-32601, "Method not found: \(method)")
        }
    }

    // MARK: - Core Tool Dispatcher with Full Security Guardrails

    func invokeTool(name: String, args: [String: Any], channel: String) -> [String: Any] {
        let settings = SettingsStore.load()
        let action = (args["action"] as? String ?? defaultAction(for: name)).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let dryRun = (args["dryRun"] as? Bool) ?? false

        // 1. Channel enabled check
        let isRemote = (channel == "remote_http")
        let enabled = isRemote ? settings.agentRemoteEnabled : settings.agentLocalEnabled
        guard enabled else {
            return makeError(code: "agent_disabled", message: isRemote ? "Tailscale 远程 HTTP MCP 未开启（请在桌面端设置页开启）" : "本地 CLI / stdio MCP 未开启（请在桌面端设置页开启）", hint: "Open CareyClash Settings -> AI 接管（CLI / MCP）")
        }

        // 2. Effective permission & lease check
        let configuredRaw = isRemote ? settings.agentRemotePermission : settings.agentLocalPermission
        let leaseStr = isRemote ? settings.agentRemoteLeaseExpiresAt : settings.agentLocalLeaseExpiresAt
        let permState = AgentPermission.effective(configured: configuredRaw, leaseExpiresAt: leaseStr)
        let required = requiredPermission(tool: name, action: action)

        if permState.effective.rank < required.rank {
            let code = permState.leaseExpired ? "lease_expired" : "permission_denied"
            let msg = permState.leaseExpired
                ? "写入授权租约已过期，已自动降级为只读模式（需要桌面端重新续租）"
                : "当前权限 \(permState.effective.rawValue) 不足以执行 \(name).\(action)（需要 \(required.rawValue)）"
            AuditStore.append(AgentAuditEntry(channel: channel, tool: name, action: action, dryRun: dryRun, ok: false, summary: msg, errorCode: code))
            return makeError(code: code, message: msg, hint: "Adjust permission or renew temporary write lease in CareyClash desktop Settings.")
        }

        // 3. Dispatch tool
        let rawResult: [String: Any]
        switch name {
        case "careyclash_status":
            rawResult = handleStatus(settings: settings)
        case "careyclash_nodes":
            rawResult = handleNodes(action: action, args: args, settings: settings, dryRun: dryRun, channel: channel)
        case "careyclash_routing":
            rawResult = handleRouting(action: action, args: args, settings: settings, dryRun: dryRun, channel: channel)
        case "careyclash_diagnostics":
            rawResult = handleDiagnostics(action: action, args: args, settings: settings, dryRun: dryRun, channel: channel)
        case "careyclash_control":
            rawResult = handleControl(action: action, args: args, settings: settings, dryRun: dryRun, channel: channel)
        case "careyclash_audit":
            rawResult = handleAudit(action: action, args: args, settings: settings, effectivePerm: permState.effective, dryRun: dryRun, channel: channel)
        case "careyclash_warp":
            rawResult = handleWarp(action: action, args: args, settings: settings, dryRun: dryRun, channel: channel)
        default:
            rawResult = makeError(code: "unknown_tool", message: "未知工具：\(name)")
        }

        // 4. Redact unconditionally before returning
        return (AgentRedactor.redactObject(rawResult) as? [String: Any]) ?? rawResult
    }

    // MARK: - Tool 1: careyclash_status

    private func handleStatus(settings: AppSettings) -> [String: Any] {
        let st = engine.getStatus()
        let activeDl = engine.currentDownloadNodeForAgent(settings) ?? settings.defaultDownloadNode
        let activeRelay = engine.currentGroupNodeForAgent(settings, group: "CareyRelay") ?? ""
        let heroNode = !st.activeAiNode.isEmpty ? st.activeAiNode : activeDl
        let skyline = SkylineRegion.classify(nodeName: heroNode, connected: st.coreRunning)
        let tsEndpoint = EmergencyEndpoint.tunnel()
        let localEff = AgentPermission.effective(configured: settings.agentLocalPermission, leaseExpiresAt: settings.agentLocalLeaseExpiresAt)
        let remoteEff = AgentPermission.effective(configured: settings.agentRemotePermission, leaseExpiresAt: settings.agentRemoteLeaseExpiresAt)

        return [
            "ok": true,
            "data": [
                "version": AppSettings.appVersion,
                "platform": "macos",
                "coreRunning": st.coreRunning,
                "corePid": st.corePid,
                "tunEnabled": st.tunEnabled,
                "systemProxyEnabled": !settings.disableSystemProxy,
                "mode": st.mode,
                "primaryGroup": st.primaryGroup,
                "aiGroup": st.aiGroup,
                "activeAiNode": st.activeAiNode,
                "activeRelayNode": activeRelay,
                "activeDownloadNode": activeDl,
                "aiExitIp": st.aiExitIp,
                "aiHealthy": st.aiHealthy,
                "aiIpDriftDetected": st.aiIpDriftDetected,
                "skylineRegion": skyline.rawValue,
                "skylineCity": skyline.cityLabelZh,
                "tailscaleDirectOk": tsEndpoint != nil,
                "tailscaleIp": tsEndpoint?.ip ?? "",
                "agentLocalEnabled": settings.agentLocalEnabled,
                "agentLocalPermission": localEff.effective.rawValue,
                "agentLocalLeaseExpiresAt": settings.agentLocalLeaseExpiresAt,
                "agentRemoteEnabled": settings.agentRemoteEnabled,
                "agentRemotePermission": remoteEff.effective.rawValue,
                "agentRemoteLeaseExpiresAt": settings.agentRemoteLeaseExpiresAt,
                "agentAllowAiNodeChange": settings.agentAllowAiNodeChange,
                "pendingConfirmActive": st.pendingConfirm?.active ?? false,
                "pendingConfirmRemainingSec": st.pendingConfirm?.remainingSec ?? 0,
                "warpEnabled": settings.warpEmergencyEnabled,
                "warpMode": settings.warpMode,
                "warpRegistered": WarpCredentialsStore.load()?.isValid == true,
                "netwatchAnomalyCount": st.netwatchAnomalyCount
            ]
        ]
    }

    // MARK: - Tool 2: careyclash_nodes

    private func handleNodes(action: String, args: [String: Any], settings: AppSettings, dryRun: Bool, channel: String) -> [String: Any] {
        switch action {
        case "list":
            let groupFilter = (args["group"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let dlNodes = engine.fetchGroupNodesForAgent(settings, group: settings.primaryGroupName)
            let aiNodes = engine.fetchGroupNodesForAgent(settings, group: settings.aiGroupName)
            let relayNodes = engine.fetchGroupNodesForAgent(settings, group: "CareyRelay")
            var data: [String: Any] = [
                "primaryGroup": settings.primaryGroupName,
                "aiGroup": settings.aiGroupName,
                "activeDownloadNode": engine.currentDownloadNodeForAgent(settings) ?? "",
                "activeAiNode": engine.currentGroupNodeForAgent(settings, group: settings.aiGroupName) ?? "",
                "activeRelayNode": engine.currentGroupNodeForAgent(settings, group: "CareyRelay") ?? ""
            ]
            if groupFilter.isEmpty || groupFilter == settings.primaryGroupName || groupFilter.lowercased() == "download" {
                data["downloadNodes"] = dlNodes
            }
            if groupFilter.isEmpty || groupFilter == settings.aiGroupName || groupFilter.lowercased() == "ai" {
                data["aiNodes"] = aiNodes
            }
            if groupFilter.isEmpty || groupFilter.lowercased() == "relay" || groupFilter == "CareyRelay" {
                data["relayNodes"] = relayNodes
            }
            return ["ok": true, "data": data]

        case "test":
            let node = (args["node"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !node.isEmpty {
                let delay = engine.testNodeDelayForAgent(settings, nodeName: node)
                return ["ok": true, "data": ["node": node, "delayMs": delay, "reachable": delay > 0]]
            }
            let group = (args["group"] as? String) ?? settings.primaryGroupName
            let list = Array(engine.fetchGroupNodesForAgent(settings, group: group).prefix(12))
            var results: [[String: Any]] = []
            for n in list {
                let d = engine.testNodeDelayForAgent(settings, nodeName: n)
                results.append(["node": n, "delayMs": d, "reachable": d > 0])
            }
            return ["ok": true, "data": ["group": group, "results": results]]

        case "select-download":
            let node = (args["node"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !node.isEmpty else { return makeError(code: "invalid_argument", message: "缺少参数 node") }
            let nodes = engine.fetchGroupNodesForAgent(settings, group: settings.primaryGroupName)
            guard nodes.contains(node) else { return makeError(code: "node_not_found", message: "下载组不存在节点：\(node)") }
            let prev = engine.currentDownloadNodeForAgent(settings) ?? settings.defaultDownloadNode
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "将下载组 \(settings.primaryGroupName) 从 \(prev) 切换为 \(node)", "wouldReload": false]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "select-download -> \(node)")
            var updated = settings
            updated.setDefaultNode(node, ai: false)
            SettingsStore.save(updated)
            let switched = engine.selectProxyForAgent(updated, group: updated.primaryGroupName, node: node)
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_nodes", action: action, dryRun: false, ok: switched, summary: "下载组切换 \(prev) -> \(node)", snapshotId: snapId))
            return ["ok": switched, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["previous": prev, "current": node]]

        case "select-relay":
            let node = (args["node"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !node.isEmpty else { return makeError(code: "invalid_argument", message: "缺少参数 node") }
            let nodes = engine.fetchGroupNodesForAgent(settings, group: "CareyRelay")
            guard nodes.contains(node) else { return makeError(code: "node_not_found", message: "中转组 CareyRelay 不存在节点：\(node)") }
            let prev = engine.currentGroupNodeForAgent(settings, group: "CareyRelay") ?? ""
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": ["切换 CareyRelay 仅影响前置跳板，不改变 CareyAI 落地出口"], "diffSummary": "将中转跳板 CareyRelay 从 \(prev) 切换为 \(node)", "wouldReload": false]
            }
            let switched = engine.selectProxyForAgent(settings, group: "CareyRelay", node: node)
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_nodes", action: action, dryRun: false, ok: switched, summary: "中转跳板切换 \(prev) -> \(node)"))
            return ["ok": switched, "canUndo": false, "data": ["previous": prev, "current": node]]

        case "select-ai":
            guard settings.agentAllowAiNodeChange else {
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_nodes", action: action, dryRun: dryRun, ok: false, summary: "拒绝 AI 修改 CareyAI 固定出口", errorCode: "ai_node_locked"))
                return makeError(code: "ai_node_locked", message: "CareyAI 固定出口已被桌面端防风控红线硬锁，禁止 AI 擅自切换（需在桌面端设置显式解锁）")
            }
            let node = (args["node"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !node.isEmpty else { return makeError(code: "invalid_argument", message: "缺少参数 node") }
            let nodes = engine.fetchGroupNodesForAgent(settings, group: settings.aiGroupName)
            guard nodes.contains(node) else { return makeError(code: "node_not_found", message: "AI 组不存在节点：\(node)") }
            let prev = engine.currentGroupNodeForAgent(settings, group: settings.aiGroupName) ?? settings.defaultAiNode
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": ["高风险：修改 CareyAI 固定出口可能导致 AI 平台出口 IP 变化"], "diffSummary": "将 \(settings.aiGroupName) 从 \(prev) 切换为 \(node)", "wouldReload": false]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "select-ai -> \(node)", requiresAdmin: true)
            var updated = settings
            updated.setDefaultNode(node, ai: true)
            SettingsStore.save(updated)
            let ok = engine.apiSelectAi()
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_nodes", action: action, dryRun: false, ok: ok, summary: "AI 出口切换 \(prev) -> \(node)", snapshotId: snapId))
            return ["ok": ok, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["previous": prev, "current": node]]

        case "refresh-sub":
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": !settings.subscriptionUrl.isEmpty, "warnings": settings.subscriptionUrl.isEmpty ? ["未配置主订阅链接"] : [], "diffSummary": "重新拉取订阅并热重载运行时配置", "wouldReload": true]
            }
            guard !settings.subscriptionUrl.isEmpty else { return makeError(code: "no_subscription", message: "当前未配置订阅链接") }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "refresh-sub", requiresAdmin: true)
            var updated = settings
            do {
                let res = try ConfigBuilder.importFromTextOrUrl(updated.subscriptionUrl, settings: &updated)
                try engine.apiReload()
                let snapId = snap?.id ?? ""
                if !snapId.isEmpty { scheduleDisconnectAutoRollback(snapshotId: snapId, settings: updated, channel: channel) }
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_nodes", action: action, dryRun: false, ok: true, summary: res.summary, snapshotId: snapId))
                return ["ok": true, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["nodeCount": res.nodeCount, "summary": res.summary]]
            } catch {
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_nodes", action: action, dryRun: false, ok: false, summary: error.localizedDescription, errorCode: "refresh_failed"))
                return makeError(code: "refresh_failed", message: error.localizedDescription)
            }

        default:
            return makeError(code: "unknown_action", message: "careyclash_nodes 不支持动作：\(action)")
        }
    }

    // MARK: - Tool 3: careyclash_routing

    private func handleRouting(action: String, args: [String: Any], settings: AppSettings, dryRun: Bool, channel: String) -> [String: Any] {
        switch action {
        case "explain":
            let host = (args["host"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ip = (args["ip"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let port = (args["port"] as? NSNumber)?.intValue ?? 443
            let proc = (args["process"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty || !ip.isEmpty || !proc.isEmpty else {
                return makeError(code: "invalid_argument", message: "route explain 至少需要 host、ip 或 process 之一")
            }
            let activeRules = engine.fetchMihomoRulesForAgent(settings)
            let st = engine.getStatus()
            let activeDl = engine.currentDownloadNodeForAgent(settings) ?? settings.defaultDownloadNode
            let res = RouteExplainer.explain(
                host: host, ip: ip, port: port, process: proc,
                settings: settings, activeRules: activeRules,
                activeAiNode: st.activeAiNode, activeDownloadNode: activeDl
            )
            return ["ok": true, "data": res]

        case "rule-list":
            let rules = settings.customAgentRules.map { r -> [String: Any] in
                [
                    "id": r.id, "matchType": r.matchType, "value": r.value,
                    "target": r.target, "enabled": r.enabled, "note": r.note, "createdAt": r.createdAt
                ]
            }
            return ["ok": true, "data": ["rules": rules, "count": rules.count]]

        case "rule-add":
            let mt = (args["matchType"] as? String ?? args["type"] as? String ?? "").uppercased()
            let val = (args["value"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tgt = (args["target"] as? String ?? args["outbound"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let note = (args["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let err = SovereigntyRuleGuard.validateRule(matchType: mt, value: val, target: tgt) {
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_routing", action: action, dryRun: dryRun, ok: false, summary: err.message, errorCode: err.code))
                return makeError(code: err.code, message: err.message)
            }
            let normalizedTarget = tgt.uppercased() == "CAREYAI" ? "CareyAI" : tgt.uppercased()
            let newRule = CustomAgentRule(matchType: mt, value: val, target: normalizedTarget, enabled: true, note: note)
            let previewLine = newRule.toMihomoRuleLine(primaryGroup: settings.primaryGroupName, aiGroup: settings.aiGroupName)
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "新增自定义分流规则：\(previewLine)", "wouldReload": true]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "rule-add \(previewLine)")
            var updated = settings
            updated.customAgentRules.insert(newRule, at: 0)
            SettingsStore.save(updated)
            let reloadOk = reloadWithAutoRollback(snapshotId: snap?.id ?? "", settings: updated, channel: channel)
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_routing", action: action, dryRun: false, ok: reloadOk, summary: "新增规则 \(previewLine)", snapshotId: snapId))
            return ["ok": reloadOk, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["id": newRule.id, "ruleLine": previewLine]]

        case "rule-remove":
            let id = (args["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let idx = settings.customAgentRules.firstIndex(where: { $0.id == id }) else {
                return makeError(code: "rule_not_found", message: "未找到自定义规则 ID：\(id)")
            }
            let removed = settings.customAgentRules[idx]
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "删除自定义规则：\(removed.matchType),\(removed.value),\(removed.target)", "wouldReload": true]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "rule-remove \(removed.value)")
            var updated = settings
            updated.customAgentRules.remove(at: idx)
            SettingsStore.save(updated)
            let reloadOk = reloadWithAutoRollback(snapshotId: snap?.id ?? "", settings: updated, channel: channel)
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_routing", action: action, dryRun: false, ok: reloadOk, summary: "删除规则 \(removed.value)", snapshotId: snapId))
            return ["ok": reloadOk, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["removedId": id]]

        case "rule-toggle":
            let id = (args["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let enabled = args["enabled"] as? Bool else {
                return makeError(code: "invalid_argument", message: "缺少布尔参数 enabled")
            }
            guard let idx = settings.customAgentRules.firstIndex(where: { $0.id == id }) else {
                return makeError(code: "rule_not_found", message: "未找到自定义规则 ID：\(id)")
            }
            let rule = settings.customAgentRules[idx]
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "将规则 \(rule.value) 设为 enabled=\(enabled)", "wouldReload": true]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "rule-toggle \(rule.value) -> \(enabled)")
            var updated = settings
            updated.customAgentRules[idx].enabled = enabled
            SettingsStore.save(updated)
            let reloadOk = reloadWithAutoRollback(snapshotId: snap?.id ?? "", settings: updated, channel: channel)
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_routing", action: action, dryRun: false, ok: reloadOk, summary: "切换规则 \(rule.value) -> \(enabled)", snapshotId: snapId))
            return ["ok": reloadOk, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["id": id, "enabled": enabled]]

        case "rule-reorder":
            let ids = args["ids"] as? [String] ?? []
            guard !ids.isEmpty else {
                return makeError(code: "invalid_argument", message: "缺少规则顺序数组 ids")
            }
            var byId: [String: CustomAgentRule] = [:]
            for r in settings.customAgentRules { byId[r.id] = r }
            var reordered: [CustomAgentRule] = []
            var seen: Set<String> = []
            for id in ids {
                if let r = byId[id], !seen.contains(id) {
                    reordered.append(r)
                    seen.insert(id)
                }
            }
            for r in settings.customAgentRules where !seen.contains(r.id) {
                reordered.append(r)
            }
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "重排 \(reordered.count) 条自定义规则顺序（主权直连规则始终置顶不可越权）", "wouldReload": true]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "rule-reorder (\(reordered.count) rules)")
            var updated = settings
            updated.customAgentRules = reordered
            SettingsStore.save(updated)
            let reloadOk = reloadWithAutoRollback(snapshotId: snap?.id ?? "", settings: updated, channel: channel)
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_routing", action: action, dryRun: false, ok: reloadOk, summary: "重排 \(reordered.count) 条自定义规则", snapshotId: snapId))
            return ["ok": reloadOk, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["order": reordered.map { $0.id }]]

        default:
            return makeError(code: "unknown_action", message: "careyclash_routing 不支持动作：\(action)")
        }
    }

    // MARK: - Tool 4: careyclash_diagnostics

    private func handleDiagnostics(action: String, args: [String: Any], settings: AppSettings, dryRun: Bool, channel: String) -> [String: Any] {
        let limit = max(1, min((args["limit"] as? NSNumber)?.intValue ?? 30, 100))
        switch action {
        case "connections", "recent-failures":
            let conns = engine.fetchConnectionsForAgent(settings, limit: limit, failuresOnly: action == "recent-failures")
            return ["ok": true, "data": ["connections": conns, "count": conns.count]]

        case "logs":
            let lines = engine.readRecentLogsForAgent(limit: limit)
            return ["ok": true, "data": ["lines": lines, "count": lines.count]]

        case "dns-lookup":
            let domain = (args["domain"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !domain.isEmpty else { return makeError(code: "invalid_argument", message: "缺少参数 domain") }
            let dns = engine.dnsLookupForAgent(settings, domain: domain)
            return ["ok": true, "data": dns]

        case "http-probe":
            let urlStr = (args["url"] as? String ?? "https://cp.cloudflare.com/generate_204").trimmingCharacters(in: .whitespacesAndNewlines)
            guard urlStr.hasPrefix("http://") || urlStr.hasPrefix("https://") else {
                return makeError(code: "invalid_argument", message: "url 必须以 http:// 或 https:// 开头")
            }
            let probe = engine.httpProbeForAgent(settings, urlStr: urlStr)
            return ["ok": true, "data": probe]

        case "egress":
            let st = engine.getStatus()
            return ["ok": true, "data": [
                "aiExitIp": st.aiExitIp,
                "aiHealthy": st.aiHealthy,
                "aiIpDriftDetected": st.aiIpDriftDetected,
                "activeAiNode": st.activeAiNode,
                "skylineRegion": SkylineRegion.classify(nodeName: st.activeAiNode, connected: st.coreRunning).rawValue
            ]]

        case "heal":
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "触发后台网络自愈巡检（不修改配置与 CareyAI 节点）", "wouldReload": false]
            }
            engine.apiHeal()
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_diagnostics", action: action, dryRun: false, ok: true, summary: "触发自愈巡检"))
            return ["ok": true, "canUndo": false, "data": ["triggered": true]]

        case "close-all-conns":
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": ["会断开当前代理上的活动 TCP/UDP 连接"], "diffSummary": "关闭 Mihomo 全部活动连接", "wouldReload": false]
            }
            engine.closeAllConnectionsForAgent(settings)
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_diagnostics", action: action, dryRun: false, ok: true, summary: "关闭全部代理连接"))
            return ["ok": true, "canUndo": false, "data": ["closed": true]]

        case "netwatch-snapshot":
            let snap = engine.netWatch.snapshot()
            let data = (try? JSONEncoder().encode(snap)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
            return ["ok": true, "data": data]

        case "ai-health":
            let items = engine.netWatch.runAiHealthCheck()
            let arr = (try? JSONEncoder().encode(items)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? []
            return ["ok": true, "data": ["platforms": arr]]

        case "full-diagnose":
            let incTr = (args["includeTraceroute"] as? Bool) ?? false
            let rep = engine.netWatch.runFullDiagnose(includeTraceroute: incTr)
            let obj = (try? JSONEncoder().encode(rep)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
            return ["ok": true, "data": obj]

        case "traceroute":
            let host = (args["host"] as? String ?? "1.1.1.1").trimmingCharacters(in: .whitespacesAndNewlines)
            let tr = engine.netWatch.runTraceroute(host: host)
            if !tr.ok {
                return makeError(code: "invalid_argument", message: tr.error ?? "traceroute 失败")
            }
            let hops = (try? JSONEncoder().encode(tr.hops)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? []
            return ["ok": true, "data": ["host": tr.host, "hops": hops]]

        case "close-conn":
            let cid = (args["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cid.isEmpty else { return makeError(code: "invalid_argument", message: "缺少连接参数 id") }
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "断开单条代理连接 \(cid)", "wouldReload": false]
            }
            let ok = engine.netWatch.closeConnection(id: cid)
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_diagnostics", action: action, dryRun: false, ok: ok, summary: "断开连接 \(cid)"))
            return ["ok": ok, "data": ["id": cid, "closed": ok]]

        default:
            return makeError(code: "unknown_action", message: "careyclash_diagnostics 不支持动作：\(action)")
        }
    }

    // MARK: - Tool 5: careyclash_control

    private func handleControl(action: String, args: [String: Any], settings: AppSettings, dryRun: Bool, channel: String) -> [String: Any] {
        switch action {
        case "start":
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "启动 Mihomo 代理核心", "wouldReload": false]
            }
            do {
                try engine.apiStart()
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_control", action: action, dryRun: false, ok: true, summary: "启动核心"))
                return ["ok": true, "canUndo": false, "data": ["started": true]]
            } catch {
                return makeError(code: "start_failed", message: error.localizedDescription)
            }

        case "stop":
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": ["管理员操作：停止代理核心将断开当前代理转发（Tailscale/LAN 直连不受影响）"], "diffSummary": "停止 Mihomo 核心", "wouldReload": false]
            }
            engine.apiStop()
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_control", action: action, dryRun: false, ok: true, summary: "停止核心"))
            return ["ok": true, "canUndo": false, "data": ["stopped": true]]

        case "reload":
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "重建并热重载 Mihomo 运行配置", "wouldReload": true]
            }
            do {
                try engine.apiReload()
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_control", action: action, dryRun: false, ok: true, summary: "热重载核心配置"))
                return ["ok": true, "canUndo": false, "data": ["reloaded": true]]
            } catch {
                return makeError(code: "reload_failed", message: error.localizedDescription)
            }

        case "mode-set":
            let mode = (args["mode"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard ["rule", "global", "direct"].contains(mode) else {
                return makeError(code: "invalid_argument", message: "mode 仅支持 rule / global / direct")
            }
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "将代理模式从 \(settings.mode) 切换为 \(mode)", "wouldReload": false]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "mode-set \(settings.mode) -> \(mode)")
            var updated = settings
            updated.mode = mode
            SettingsStore.save(updated)
            engine.setModeForAgent(updated, mode: mode)
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_control", action: action, dryRun: false, ok: true, summary: "切换模式 \(settings.mode) -> \(mode)", snapshotId: snapId))
            return ["ok": true, "snapshotId": snapId, "canUndo": !snapId.isEmpty, "data": ["previous": settings.mode, "current": mode]]

        case "confirm-config":
            let res = engine.guardedConfig.confirm()
            return ["ok": res.ok, "data": ["message": res.message]]

        case "rollback-pending":
            let res = engine.guardedConfig.rollbackPending()
            return ["ok": res.ok, "data": ["message": res.message]]

        default:
            return makeError(code: "unknown_action", message: "careyclash_control 不支持动作：\(action)")
        }
    }

    // MARK: - Tool 6: careyclash_audit

    private func handleAudit(action: String, args: [String: Any], settings: AppSettings, effectivePerm: AgentPermission, dryRun: Bool, channel: String) -> [String: Any] {
        let limit = max(1, min((args["limit"] as? NSNumber)?.intValue ?? 20, 100))
        switch action {
        case "audit-list":
            let list = AuditStore.list(limit: limit).map { e -> [String: Any] in
                [
                    "id": e.id, "timestampUtc": e.timestampUtc, "channel": e.channel,
                    "tool": e.tool, "action": e.action, "dryRun": e.dryRun,
                    "ok": e.ok, "summary": e.summary, "snapshotId": e.snapshotId, "errorCode": e.errorCode
                ]
            }
            return ["ok": true, "data": ["entries": list, "count": list.count]]

        case "snapshot-list":
            let snaps = SnapshotStore.list(limit: limit).map { s -> [String: Any] in
                ["id": s.id, "createdAtUtc": s.createdAtUtc, "reason": s.reason, "requiresAdmin": s.requiresAdmin]
            }
            return ["ok": true, "data": ["snapshots": snaps, "count": snaps.count]]

        case "rollback-apply":
            let reqId = (args["snapshotId"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let targetSnap: AgentSnapshot?
            if reqId.isEmpty {
                targetSnap = SnapshotStore.list(limit: 20).first(where: { !$0.requiresAdmin || effectivePerm == .admin })
            } else {
                targetSnap = SnapshotStore.load(id: reqId)
            }
            guard let snap = targetSnap else {
                return makeError(code: "snapshot_not_found", message: reqId.isEmpty ? "没有可恢复的快照" : "未找到快照：\(reqId)")
            }
            if snap.requiresAdmin && effectivePerm != .admin {
                return makeError(code: "permission_denied", message: "该快照包含管理员变更，需要 admin 权限恢复")
            }
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": ["回滚将恢复快照 \(snap.id)（\(snap.reason)），但保留桌面端当前 AI 接管权限开关"], "diffSummary": "回滚到快照 \(snap.id)", "wouldReload": true]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let ok = applySnapshotRestoringDesktopAcl(snap, currentSettings: settings)
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_audit", action: action, dryRun: false, ok: ok, summary: "手动回滚快照 \(snap.id)", snapshotId: snap.id))
            return ["ok": ok, "data": ["restoredSnapshotId": snap.id, "reason": snap.reason]]

        default:
            return makeError(code: "unknown_action", message: "careyclash_audit 不支持动作：\(action)")
        }
    }

    // MARK: - Tool 7: careyclash_warp (Emergency Escape Hatch — Strict CareyAI Isolation)

    private func handleWarp(action: String, args: [String: Any], settings: AppSettings, dryRun: Bool, channel: String) -> [String: Any] {
        switch action {
        case "status":
            return ["ok": true, "data": engine.warpControl.status()]

        case "test":
            return ["ok": true, "data": engine.warpControl.test()]

        case "register":
            let ep = (args["endpoint"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if dryRun {
                return ["ok": true, "dryRun": true, "valid": true, "warnings": [], "diffSummary": "向 Cloudflare 注册免账号免费 WARP 设备凭据并安全落盘（0600）", "wouldReload": false]
            }
            let res = engine.warpControl.register(endpointOverride: ep)
            let ok = (res["ok"] as? Bool) ?? false
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_warp", action: action, dryRun: false, ok: ok, summary: ok ? "WARP 免费凭据注册成功" : "WARP 注册失败"))
            return res

        case "enable", "disable":
            let wantEnable = (action == "enable")
            let mode = args["mode"] as? String
            let ep = args["endpoint"] as? String
            if dryRun {
                return [
                    "ok": true, "dryRun": true, "valid": true,
                    "warnings": ["WARP 应急逃生仅用于下载与应急通道，严格隔离 CareyAI 固定出口"],
                    "diffSummary": wantEnable ? "开启 WARP 应急逃生（\(mode ?? settings.warpMode)）" : "关闭 WARP 应急逃生",
                    "wouldReload": true
                ]
            }
            mutationLock.lock(); defer { mutationLock.unlock() }
            let snap = SnapshotStore.create(settings: settings, reason: "warp-\(action)")
            let res = engine.warpControl.toggle(enabled: wantEnable, mode: mode, endpoint: ep)
            let ok = (res["ok"] as? Bool) ?? false
            let snapId = snap?.id ?? ""
            AuditStore.append(AgentAuditEntry(channel: channel, tool: "careyclash_warp", action: action, dryRun: false, ok: ok, summary: wantEnable ? "开启 WARP 应急逃生" : "关闭 WARP 应急逃生", snapshotId: snapId))
            var out = res
            if ok {
                out["snapshotId"] = snapId
                out["canUndo"] = !snapId.isEmpty
            }
            return out

        default:
            return makeError(code: "unknown_action", message: "careyclash_warp 不支持动作：\(action)")
        }
    }

    // MARK: - 10-Second Disconnect Auto-Rollback Watchdog

    private func reloadWithAutoRollback(snapshotId: String, settings: AppSettings, channel: String) -> Bool {
        do {
            try engine.apiReload()
            if !snapshotId.isEmpty {
                scheduleDisconnectAutoRollback(snapshotId: snapshotId, settings: settings, channel: channel)
            }
            return true
        } catch {
            if let snap = SnapshotStore.load(id: snapshotId) {
                _ = applySnapshotRestoringDesktopAcl(snap, currentSettings: settings)
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "watchdog", action: "auto_rollback", dryRun: false, ok: true, summary: "重载失败已自动回滚快照 \(snapshotId)", snapshotId: snapshotId, errorCode: "reload_failed"))
            }
            return false
        }
    }

    func scheduleDisconnectAutoRollback(snapshotId: String, settings: AppSettings, channel: String) {
        let waitSec = max(5, min(settings.agentAutoRollbackSec, 60))
        pendingRollbackWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            let latest = SettingsStore.load()
            let healthy = self.engine.verifyPostChangeHealth(latest)
            if !healthy, let snap = SnapshotStore.load(id: snapshotId) {
                self.engine.log("Agent post-reload health check FAILED after \(waitSec)s — auto-rolling back snapshot \(snapshotId)")
                _ = self.applySnapshotRestoringDesktopAcl(snap, currentSettings: latest)
                AuditStore.append(AgentAuditEntry(channel: channel, tool: "watchdog", action: "auto_rollback", dryRun: false, ok: true, summary: "重载后 \(waitSec) 秒失联探活失败，已自动回滚快照 \(snapshotId)", snapshotId: snapshotId, errorCode: "disconnect_auto_rollback"))
            }
        }
        pendingRollbackWorkItem = item
        rollbackQueue.asyncAfter(deadline: .now() + .seconds(waitSec), execute: item)
    }

    /// Restores a snapshot while preserving desktop-only agent access settings (AI can never elevate or alter ACLs via rollback).
    private func applySnapshotRestoringDesktopAcl(_ snap: AgentSnapshot, currentSettings: AppSettings) -> Bool {
        guard let data = snap.settingsJson.data(using: .utf8),
              var restored = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return false
        }
        restored.agentLocalEnabled = currentSettings.agentLocalEnabled
        restored.agentLocalPermission = currentSettings.agentLocalPermission
        restored.agentLocalLeaseExpiresAt = currentSettings.agentLocalLeaseExpiresAt
        restored.agentRemoteEnabled = currentSettings.agentRemoteEnabled
        restored.agentRemotePermission = currentSettings.agentRemotePermission
        restored.agentRemoteLeaseExpiresAt = currentSettings.agentRemoteLeaseExpiresAt
        restored.agentAllowAiNodeChange = currentSettings.agentAllowAiNodeChange
        restored.agentAutoRollbackSec = currentSettings.agentAutoRollbackSec
        SettingsStore.save(restored)
        do {
            try engine.apiReload()
            return true
        } catch {
            return false
        }
    }

    // MARK: - Helpers

    private func defaultAction(for tool: String) -> String {
        switch tool {
        case "careyclash_status": return "status"
        case "careyclash_nodes": return "list"
        case "careyclash_routing": return "rule-list"
        case "careyclash_diagnostics": return "egress"
        case "careyclash_control": return "reload"
        case "careyclash_audit": return "audit-list"
        case "careyclash_warp": return "status"
        default: return ""
        }
    }

    private func requiredPermission(tool: String, action: String) -> AgentPermission {
        switch (tool, action) {
        case ("careyclash_status", _),
             ("careyclash_nodes", "list"),
             ("careyclash_routing", "explain"),
             ("careyclash_routing", "rule-list"),
             ("careyclash_diagnostics", "connections"),
             ("careyclash_diagnostics", "recent-failures"),
             ("careyclash_diagnostics", "logs"),
             ("careyclash_diagnostics", "dns-lookup"),
             ("careyclash_diagnostics", "http-probe"),
             ("careyclash_diagnostics", "egress"),
             ("careyclash_diagnostics", "netwatch-snapshot"),
             ("careyclash_diagnostics", "ai-health"),
             ("careyclash_diagnostics", "full-diagnose"),
             ("careyclash_diagnostics", "traceroute"),
             ("careyclash_audit", "audit-list"),
             ("careyclash_audit", "snapshot-list"),
             ("careyclash_warp", "status"),
             ("careyclash_warp", "test"):
            return .readOnly
        case ("careyclash_nodes", "refresh-sub"),
             ("careyclash_control", "stop"):
            return .admin
        default:
            return .proxyControl
        }
    }

    private func makeError(code: String, message: String, hint: String = "") -> [String: Any] {
        var err: [String: Any] = ["code": code, "message": message]
        if !hint.isEmpty { err["hint"] = hint }
        return ["ok": false, "error": err]
    }

    private func jsonString(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let txt = String(data: data, encoding: .utf8) else { return "{}" }
        return txt
    }

    static func mcpToolDefinitions() -> [[String: Any]] {
        return [
            [
                "name": "careyclash_status",
                "description": "Inspect CareyClash runtime status, active AI/Relay/Download nodes, AI exit IP, Tailscale health, skyline region, and AI permission/lease state.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["status"], "default": "status"]
                    ]
                ]
            ],
            [
                "name": "careyclash_nodes",
                "description": "List nodes, measure latency, switch download/relay nodes (CareyAI is hard-locked unless desktop unlocked), or refresh subscriptions (Admin). Supports dryRun.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["list", "test", "select-download", "select-relay", "select-ai", "refresh-sub"]],
                        "group": ["type": "string"],
                        "node": ["type": "string"],
                        "dryRun": ["type": "boolean", "default": false]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "careyclash_routing",
                "description": "Explain which rule and outbound handles a host/IP/process, or list/add/remove/toggle/reorder custom agent routing rules with sovereignty protection and snapshot rollback.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["explain", "rule-list", "rule-add", "rule-remove", "rule-toggle", "rule-reorder"]],
                        "host": ["type": "string"],
                        "ip": ["type": "string"],
                        "port": ["type": "integer"],
                        "process": ["type": "string"],
                        "id": ["type": "string"],
                        "ids": ["type": "array", "items": ["type": "string"]],
                        "matchType": ["type": "string", "enum": ["DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "IP-CIDR", "IP-CIDR6", "PROCESS-NAME"]],
                        "value": ["type": "string"],
                        "target": ["type": "string", "enum": ["DIRECT", "CareyAI", "DOWNLOAD", "REJECT"]],
                        "enabled": ["type": "boolean"],
                        "note": ["type": "string"],
                        "dryRun": ["type": "boolean", "default": false]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "careyclash_diagnostics",
                "description": "Inspect NetWatch live bandwidth/process telemetry, AI 4-platform HTTPS health, full network diagnosis, traceroute, connections, logs, DNS lookup, HTTP probe, self-heal, or close connections.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["connections", "recent-failures", "logs", "dns-lookup", "http-probe", "egress", "heal", "close-all-conns", "netwatch-snapshot", "ai-health", "full-diagnose", "traceroute", "close-conn"]],
                        "domain": ["type": "string"],
                        "url": ["type": "string"],
                        "host": ["type": "string"],
                        "id": ["type": "string"],
                        "includeTraceroute": ["type": "boolean", "default": false],
                        "limit": ["type": "integer"],
                        "dryRun": ["type": "boolean", "default": false]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "careyclash_control",
                "description": "Start, stop (Admin), hot-reload, switch proxy mode (rule/global/direct), or confirm/rollback a pending 60s guarded manual config change.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["start", "stop", "reload", "mode-set", "confirm-config", "rollback-pending"]],
                        "mode": ["type": "string", "enum": ["rule", "global", "direct"]],
                        "dryRun": ["type": "boolean", "default": false]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "careyclash_audit",
                "description": "Inspect redacted AI operation audit logs, list saved configuration snapshots (max 20), or roll back to a previous snapshot.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["audit-list", "snapshot-list", "rollback-apply"]],
                        "snapshotId": ["type": "string"],
                        "limit": ["type": "integer"],
                        "dryRun": ["type": "boolean", "default": false]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "careyclash_warp",
                "description": "Manage the default-OFF Cloudflare WARP emergency escape hatch (WireGuard / optional MASQUE usque). Strictly isolated from CareyAI fixed exit.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["status", "test", "register", "enable", "disable"]],
                        "mode": ["type": "string", "enum": ["wireguard", "masque"]],
                        "endpoint": ["type": "string"],
                        "dryRun": ["type": "boolean", "default": false]
                    ],
                    "required": ["action"]
                ]
            ]
        ]
    }
}

// MARK: - Tailscale Remote Streamable HTTP MCP Listeners (Port 29093)

final class RemoteMcpListeners {
    private var local: DaemonServer?
    private var remote: DaemonServer?
    private var activeToken = ""
    private let engine: DaemonEngine

    init(_ engine: DaemonEngine) {
        self.engine = engine
    }

    func refresh() {
        let s = SettingsStore.load()
        guard s.agentRemoteEnabled else {
            stop()
            return
        }
        let token = engine.agentControl.tokens.remoteToken()
        guard token.count == 64 else { return }

        if token != activeToken {
            stop()
            activeToken = token
        }

        let mcpPort = Int(ProcessInfo.processInfo.environment["CAREYCLASH_REMOTE_MCP_PORT"] ?? "") ?? 29093
        func startListener(_ endpoint: EmergencyEndpoint) -> DaemonServer? {
            let server = DaemonServer(engine: engine, port: mcpPort, endpoint: endpoint, token: token, isRemoteMcp: true)
            do {
                try server.start()
                return server
            } catch {
                engine.log("Remote MCP listener unavailable on \(endpoint.ip):\(mcpPort)")
                return nil
            }
        }

        if local == nil {
            local = startListener(EmergencyEndpoint(ip: "127.0.0.1", index: 0))
        }
        let tsEndpoint = EmergencyEndpoint.tunnel()
        if tsEndpoint != remote?.endpoint {
            remote?.stop()
            remote = tsEndpoint.flatMap(startListener)
        }
    }

    func stop() {
        local?.stop(); local = nil
        remote?.stop(); remote = nil
    }
}
