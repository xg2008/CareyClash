import Foundation
import CareyClashShared

// MARK: - careyclash-cli & stdio MCP Server (v1.06)

struct CliApp {
    static func run(_ args: [String]) -> Int32 {
        let cmdArgs = Array(args.dropFirst())
        if cmdArgs.isEmpty || cmdArgs.contains("--help") || cmdArgs.contains("-h") {
            printHelp()
            return 0
        }
        if cmdArgs.contains("--version") || cmdArgs.first == "version" {
            print("CareyClash CLI v\(AppSettings.appVersion)")
            return 0
        }

        let sub = cmdArgs[0].lowercased()
        switch sub {
        case "mcp":
            return runStdioMcp()
        case "schema":
            return runSchema(Array(cmdArgs.dropFirst()))
        case "skill":
            return runSkill(Array(cmdArgs.dropFirst()))
        case "status":
            return callDaemonTool(tool: "careyclash_status", arguments: ["action": "status"])
        case "nodes":
            return runNodes(Array(cmdArgs.dropFirst()))
        case "route":
            return runRoute(Array(cmdArgs.dropFirst()))
        case "rule":
            return runRule(Array(cmdArgs.dropFirst()))
        case "diag":
            return runDiag(Array(cmdArgs.dropFirst()))
        case "control":
            return runControl(Array(cmdArgs.dropFirst()))
        case "audit":
            return runAudit(Array(cmdArgs.dropFirst()))
        case "rollback":
            return runRollback(Array(cmdArgs.dropFirst()))
        case "mobile":
            return runMobile(Array(cmdArgs.dropFirst()))
        case "warp":
            return runWarp(Array(cmdArgs.dropFirst()))
        default:
            printJsonError(code: "invalid_argument", message: "Unknown command: \(sub)")
            return 2
        }
    }

    // MARK: - Subcommands

    private static func runNodes(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "list"
        var payload: [String: Any] = ["action": action, "dryRun": args.contains("--dry-run")]
        if let g = flagValue(args, "--group") { payload["group"] = g }
        if let n = flagValue(args, "--node") { payload["node"] = n }
        return callDaemonTool(tool: "careyclash_nodes", arguments: payload)
    }

    private static func runRoute(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "explain"
        guard action == "explain" else {
            printJsonError(code: "invalid_argument", message: "Usage: careyclash-cli route explain --host <h> [--ip <i>] [--port <p>] [--process <proc>] --json")
            return 2
        }
        var payload: [String: Any] = ["action": "explain"]
        if let h = flagValue(args, "--host") { payload["host"] = h }
        if let ip = flagValue(args, "--ip") { payload["ip"] = ip }
        if let p = flagValue(args, "--port"), let pi = Int(p) { payload["port"] = pi }
        if let pr = flagValue(args, "--process") { payload["process"] = pr }
        return callDaemonTool(tool: "careyclash_routing", arguments: payload)
    }

    private static func runRule(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "list"
        let mapped: String
        switch action {
        case "list": mapped = "rule-list"
        case "add": mapped = "rule-add"
        case "remove": mapped = "rule-remove"
        case "toggle": mapped = "rule-toggle"
        case "reorder": mapped = "rule-reorder"
        default: mapped = action
        }
        var payload: [String: Any] = ["action": mapped, "dryRun": args.contains("--dry-run")]
        if let id = flagValue(args, "--id") { payload["id"] = id }
        if let idsStr = flagValue(args, "--ids") {
            payload["ids"] = idsStr.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if let t = flagValue(args, "--type") { payload["matchType"] = t }
        if let v = flagValue(args, "--value") { payload["value"] = v }
        if let tgt = flagValue(args, "--target") { payload["target"] = tgt }
        if let note = flagValue(args, "--note") { payload["note"] = note }
        if let en = flagValue(args, "--enabled") { payload["enabled"] = (en.lowercased() == "true" || en == "1") }
        return callDaemonTool(tool: "careyclash_routing", arguments: payload)
    }

    private static func runDiag(_ args: [String]) -> Int32 {
        let raw = args.first?.lowercased() ?? "egress"
        let mapped: String
        switch raw {
        case "dns": mapped = "dns-lookup"
        case "close-all": mapped = "close-all-conns"
        case "netwatch": mapped = "netwatch-snapshot"
        case "ai-check", "ai-health": mapped = "ai-health"
        case "diagnose", "full-diagnose": mapped = "full-diagnose"
        default: mapped = raw
        }
        var payload: [String: Any] = ["action": mapped, "dryRun": args.contains("--dry-run")]
        if let d = flagValue(args, "--domain") { payload["domain"] = d }
        if let u = flagValue(args, "--url") { payload["url"] = u }
        if let h = flagValue(args, "--host") { payload["host"] = h }
        if let cid = flagValue(args, "--id") { payload["id"] = cid }
        if args.contains("--traceroute") { payload["includeTraceroute"] = true }
        if let l = flagValue(args, "--limit"), let li = Int(l) { payload["limit"] = li }
        return callDaemonTool(tool: "careyclash_diagnostics", arguments: payload)
    }

    private static func runControl(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "reload"
        var payload: [String: Any] = ["action": action, "dryRun": args.contains("--dry-run")]
        if let m = flagValue(args, "--mode") { payload["mode"] = m }
        return callDaemonTool(tool: "careyclash_control", arguments: payload)
    }

    private static func runAudit(_ args: [String]) -> Int32 {
        var payload: [String: Any] = ["action": "audit-list"]
        if let l = flagValue(args, "--limit"), let li = Int(l) { payload["limit"] = li }
        return callDaemonTool(tool: "careyclash_audit", arguments: payload)
    }

    private static func runRollback(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "list"
        let mapped = action == "apply" ? "rollback-apply" : "snapshot-list"
        var payload: [String: Any] = ["action": mapped, "dryRun": args.contains("--dry-run")]
        if let s = flagValue(args, "--snapshot") {
            payload["snapshotId"] = s
        } else if action == "apply" && args.count >= 2 && !args[1].hasPrefix("--") {
            payload["snapshotId"] = args[1]
        }
        if let l = flagValue(args, "--limit"), let li = Int(l) { payload["limit"] = li }
        return callDaemonTool(tool: "careyclash_audit", arguments: payload)
    }

    private static func runMobile(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "export"
        guard action == "export" else {
            printJsonError(code: "invalid_argument", message: "Usage: careyclash-cli mobile export --format shadowrocket|stash [--out <path>]")
            return 2
        }
        let format = (flagValue(args, "--format") ?? "shadowrocket").lowercased()
        guard format == "shadowrocket" || format == "stash" else {
            printJsonError(code: "invalid_argument", message: "format 仅支持 shadowrocket 或 stash")
            return 2
        }
        let settings = SettingsStore.load()
        let exported = MobileSyncExporter.export(settings: settings, format: format)
        if let outPath = flagValue(args, "--out") {
            do {
                try exported.content.write(toFile: outPath, atomically: true, encoding: .utf8)
                printJson(["ok": true, "format": format, "filename": exported.filename, "path": outPath, "bytes": exported.content.utf8.count])
                return 0
            } catch {
                printJsonError(code: "write_failed", message: error.localizedDescription)
                return 1
            }
        }
        if args.contains("--json") {
            printJson(["ok": true, "format": format, "filename": exported.filename, "content": exported.content])
        } else {
            print(exported.content)
        }
        return 0
    }

    private static func runWarp(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "status"
        var payload: [String: Any] = ["action": action, "dryRun": args.contains("--dry-run")]
        if let m = flagValue(args, "--mode") { payload["mode"] = m }
        if let ep = flagValue(args, "--endpoint") { payload["endpoint"] = ep }
        return callDaemonTool(tool: "careyclash_warp", arguments: payload)
    }

    private static func runSchema(_ args: [String]) -> Int32 {
        let filter = args.first(where: { !$0.hasPrefix("--") })
        let allTools: [[String: Any]] = [
            ["name": "careyclash_status", "actions": ["status"]],
            ["name": "careyclash_nodes", "actions": ["list", "test", "select-download", "select-relay", "select-ai", "refresh-sub"]],
            ["name": "careyclash_routing", "actions": ["explain", "rule-list", "rule-add", "rule-remove", "rule-toggle", "rule-reorder"]],
            ["name": "careyclash_diagnostics", "actions": ["connections", "recent-failures", "logs", "dns-lookup", "http-probe", "egress", "heal", "close-all-conns", "netwatch-snapshot", "ai-health", "full-diagnose", "traceroute", "close-conn"]],
            ["name": "careyclash_control", "actions": ["start", "stop", "reload", "mode-set", "confirm-config", "rollback-pending"]],
            ["name": "careyclash_audit", "actions": ["audit-list", "snapshot-list", "rollback-apply"]],
            ["name": "careyclash_warp", "actions": ["status", "test", "register", "enable", "disable"]]
        ]
        let selected = filter == nil ? allTools : allTools.filter { ($0["name"] as? String ?? "").contains(filter!) }
        printJson(["ok": true, "version": AppSettings.appVersion, "tools": selected])
        return 0
    }

    private static func runSkill(_ args: [String]) -> Int32 {
        let action = args.first?.lowercased() ?? "print"
        let cliPath = AppPaths.cliBinPath
        if action == "print" {
            print(AgentSkillTemplate.renderSkillMarkdown(cliPath: cliPath))
            return 0
        }
        guard action == "install", args.count >= 2 else {
            printJsonError(code: "invalid_argument", message: "Usage: careyclash-cli skill install <codex|claude|cursor|antigravity|t3|generic> [--dry-run]")
            return 2
        }
        let target = args[1].lowercased()
        let dryRun = args.contains("--dry-run")
        let home = NSHomeDirectory()
        let destDir: String
        switch target {
        case "codex": destDir = (home as NSString).appendingPathComponent(".codex/skills/careyclash")
        case "claude": destDir = (home as NSString).appendingPathComponent(".claude/skills/careyclash")
        case "cursor": destDir = (home as NSString).appendingPathComponent(".cursor/skills/careyclash")
        case "antigravity": destDir = (home as NSString).appendingPathComponent(".gemini/config/skills/careyclash")
        case "t3": destDir = (home as NSString).appendingPathComponent(".t3/skills/careyclash")
        case "generic": destDir = (home as NSString).appendingPathComponent(".agents/skills/careyclash")
        default:
            printJsonError(code: "invalid_argument", message: "Unsupported target: \(target)")
            return 2
        }
        let destFile = (destDir as NSString).appendingPathComponent("SKILL.md")
        let content = AgentSkillTemplate.renderSkillMarkdown(cliPath: cliPath)
        if dryRun {
            printJson([
                "ok": true, "dryRun": true, "target": target,
                "path": destFile, "mcpConfig": AgentSkillTemplate.mcpConfigJson(cliPath: cliPath)
            ])
            return 0
        }
        do {
            try FileManager.default.createDirectory(atPath: destDir, withIntermediateDirectories: true)
            try content.write(toFile: destFile, atomically: true, encoding: .utf8)
            printJson([
                "ok": true, "target": target, "installedPath": destFile,
                "mcpConfig": AgentSkillTemplate.mcpConfigJson(cliPath: cliPath)
            ])
            return 0
        } catch {
            printJsonError(code: "write_failed", message: error.localizedDescription)
            return 1
        }
    }

    // MARK: - Stdio MCP Server (JSON-RPC 2.0 over stdin/stdout)

    private static func runStdioMcp() -> Int32 {
        let stdin = FileHandle.standardInput
        var buffer = Data()
        while true {
            let chunk = stdin.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let nlRange = buffer.range(of: Data([0x0A])) {
                let lineData = buffer.subdata(in: 0..<nlRange.lowerBound)
                buffer.removeSubrange(0...nlRange.lowerBound)
                let trimmed = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                guard let reqData = trimmed.data(using: .utf8),
                      let reqObj = (try? JSONSerialization.jsonObject(with: reqData)) as? [String: Any] else {
                    writeStdioJson(["jsonrpc": "2.0", "error": ["code": -32700, "message": "Parse error"]])
                    continue
                }
                if let resp = forwardMcpToDaemon(reqObj) {
                    writeStdioJson(resp)
                }
            }
        }
        return 0
    }

    private static func forwardMcpToDaemon(_ reqObj: [String: Any]) -> [String: Any]? {
        let method = reqObj["method"] as? String ?? ""
        let id = reqObj["id"]
        if method.hasPrefix("notifications/") && id == nil { return nil }

        // Try live daemon first
        if let (status, data) = postDaemonRpc(reqObj) {
            if status == 202 { return nil }
            if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return obj
            }
        }
        // Fallback offline handshake so MCP clients can initialize/discover even when daemon is stopped
        if method == "initialize" {
            let reqVer = ((reqObj["params"] as? [String: Any])?["protocolVersion"] as? String) ?? "2024-11-05"
            var r: [String: Any] = [
                "jsonrpc": "2.0",
                "result": [
                    "protocolVersion": reqVer,
                    "capabilities": ["tools": ["listChanged": false], "resources": ["subscribe": false, "listChanged": false]],
                    "serverInfo": ["name": "careyclash", "version": AppSettings.appVersion]
                ]
            ]
            if let id = id { r["id"] = id }
            return r
        }
        if method == "ping" {
            var r: [String: Any] = ["jsonrpc": "2.0", "result": [:]]
            if let id = id { r["id"] = id }
            return r
        }
        var err: [String: Any] = [
            "jsonrpc": "2.0",
            "error": ["code": -32000, "message": "CareyClashDaemon unreachable on 127.0.0.1:\(SettingsStore.load().servicePort). Ensure CareyClash is running and Local CLI/MCP is enabled."]
        ]
        if let id = id { err["id"] = id }
        return err
    }

    // MARK: - Daemon HTTP RPC Client

    private static func callDaemonTool(tool: String, arguments: [String: Any]) -> Int32 {
        let req: [String: Any] = ["tool": tool, "arguments": arguments]
        guard let (status, data) = postDaemonRpc(req) else {
            printJsonError(code: "daemon_unreachable", message: "无法连接本地 CareyClashDaemon（127.0.0.1:\(SettingsStore.load().servicePort)）")
            return 3
        }
        if let txt = String(data: data, encoding: .utf8) {
            print(txt)
        }
        if status == 401 || status == 403 { return 4 }
        if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let ok = obj["ok"] as? Bool, !ok {
            let code = (obj["error"] as? [String: Any])?["code"] as? String ?? ""
            if ["permission_denied", "lease_expired", "agent_disabled", "ai_node_locked", "sovereignty_protected"].contains(code) {
                return 4
            }
            return 1
        }
        return 0
    }

    private static func postDaemonRpc(_ payload: [String: Any]) -> (Int, Data)? {
        let settings = SettingsStore.load()
        let token = (try? String(contentsOfFile: AppPaths.localAgentTokenPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: "http://127.0.0.1:\(settings.servicePort)/agent/rpc"),
              let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = body

        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: cfg)
        let sem = DispatchSemaphore(value: 0)
        var outStatus = 0
        var outData: Data?
        session.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse {
                outStatus = http.statusCode
                outData = data ?? Data()
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 16)
        session.invalidateAndCancel()
        guard outStatus > 0, let d = outData else { return nil }
        return (outStatus, d)
    }

    private static func flagValue(_ args: [String], _ flag: String) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func writeStdioJson(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func printJson(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let txt = String(data: data, encoding: .utf8) else { return }
        print(txt)
    }

    private static func printJsonError(code: String, message: String) {
        printJson(["ok": false, "error": ["code": code, "message": message]])
    }

    private static func printHelp() {
        print("""
        CareyClash CLI v\(AppSettings.appVersion) (macOS native)
        Usage:
          careyclash-cli --version
          careyclash-cli schema [tool]
          careyclash-cli status --json
          careyclash-cli nodes list|test|select-download|select-relay|select-ai|refresh-sub [--group <g>] [--node <n>] [--dry-run] --json
          careyclash-cli route explain --host <h> [--ip <i>] [--port <p>] [--process <proc>] --json
          careyclash-cli rule list|add|remove|toggle|reorder [--id <id>] [--ids <a,b,c>] [--type <t>] [--value <v>] [--target <tgt>] [--enabled <true|false>] [--dry-run] --json
          careyclash-cli diag netwatch|ai-check|diagnose|traceroute|close-conn|connections|recent-failures|logs|dns|http-probe|egress|heal|close-all [--host <h>] [--domain <d>] [--url <u>] [--id <cid>] [--traceroute] [--limit <n>] [--dry-run] --json
          careyclash-cli control start|stop|reload|mode-set|confirm-config|rollback-pending [--mode <rule|global|direct>] [--dry-run] --json
          careyclash-cli mobile export --format shadowrocket|stash [--out <path>] [--json]
          careyclash-cli warp status|register|enable|disable|test [--mode wireguard|masque] [--endpoint <host:port>] [--dry-run] --json
          careyclash-cli audit list [--limit <n>] --json
          careyclash-cli rollback list|apply [--snapshot <id>] [--dry-run] --json
          careyclash-cli mcp
          careyclash-cli skill print | install <codex|claude|cursor|antigravity|t3|generic> [--dry-run]
        """)
    }
}

exit(CliApp.run(CommandLine.arguments))
