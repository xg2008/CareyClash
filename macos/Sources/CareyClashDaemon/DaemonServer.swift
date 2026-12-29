import Foundation
import Darwin
import CareyClashShared

final class DaemonServer {
    private let engine: DaemonEngine
    private let port: UInt16
    private var serverFd: Int32 = -1
    private var running = false
    private let acceptQueue = DispatchQueue(label: "com.careyclash.daemon.http", attributes: .concurrent)

    let endpoint: EmergencyEndpoint?
    private let token: String
    private let isRemoteMcp: Bool

    init(engine: DaemonEngine, port: Int, endpoint: EmergencyEndpoint? = nil, token: String = "", isRemoteMcp: Bool = false) {
        self.endpoint = endpoint
        self.token = token
        self.isRemoteMcp = isRemoteMcp
        self.engine = engine
        self.port = UInt16(clamping: port)
    }

    func start() throws {
        serverFd = socket(AF_INET, SOCK_STREAM, 0)
        guard serverFd >= 0 else {
            throw NSError(domain: "CareyClashDaemon", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to create socket"])
        }
        var yes: Int32 = 1
        setsockopt(serverFd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        let ip = endpoint?.ip ?? "127.0.0.1"
        addr.sin_addr = in_addr(s_addr: inet_addr(ip))
        if var index = endpoint?.index, index > 0,
           setsockopt(serverFd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) != 0 {
            close(serverFd); serverFd = -1
            throw NSError(domain: "CareyClashDaemon", code: Int(errno))
        }

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(serverFd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            close(serverFd)
            serverFd = -1
            throw NSError(domain: "CareyClashDaemon", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to bind 127.0.0.1:\(port)"])
        }
        guard listen(serverFd, 32) == 0 else {
            close(serverFd)
            serverFd = -1
            throw NSError(domain: "CareyClashDaemon", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "Failed to listen on port \(port)"])
        }

        running = true
        engine.log("Listener active on \(ip):\(port)")

        acceptQueue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    func stop() {
        running = false
        if serverFd >= 0 {
            shutdown(serverFd, SHUT_RDWR)
            close(serverFd)
            serverFd = -1
        }
    }

    private func acceptLoop() {
        while running && serverFd >= 0 {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(serverFd, $0, &clientLen)
                }
            }
            if clientFd < 0 {
                let err = errno
                if !running || err == EBADF || err == EINVAL || err == ENOTSOCK { break }
                usleep(50_000)
                continue
            }
            let source = String(cString: inet_ntoa(clientAddr.sin_addr))
            acceptQueue.async { [weak self] in
                guard let self else { close(clientFd); return }
                if let endpoint = self.endpoint {
                    if self.isRemoteMcp {
                        self.handleRemoteMcp(clientFd, source: source, endpoint: endpoint)
                    } else {
                        self.handleEmergency(clientFd, source: source, endpoint: endpoint)
                    }
                    return
                }
                self.handleClient(clientFd)
            }
        }
    }

    private func handleEmergency(_ fd: Int32, source: String, endpoint: EmergencyEndpoint) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        func reply(_ status: Int, _ object: [String: Any] = [:]) {
            sendJson(fd, status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
        }
        guard endpoint.allows(source) else { reply(403); return }
        var input = Data(), buf = [UInt8](repeating: 0, count: 2048)
        let limit = ProcessInfo.processInfo.systemUptime + 4
        while input.count < 8192 && ProcessInfo.processInfo.systemUptime < limit {
            let n = recv(fd, &buf, buf.count, 0)
            guard n > 0 else { return }
            input.append(contentsOf: buf.prefix(n))
            guard let boundary = input.range(of: Data("\r\n\r\n".utf8)) else { continue }
            let lines = String(decoding: input[..<boundary.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let parts = lines[0].split(separator: " ")
            var headers = [String: String]()
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { reply(400); return }
                let key = line[..<colon].lowercased()
                guard headers[key] == nil, key != "transfer-encoding" else { reply(400); return }
                headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            guard EmergencyEndpoint.matches(headers["authorization"] ?? "", token: token) else { reply(401); return }
            guard parts.count == 3, let size = Int(headers["content-length"] ?? "0"), (0...4096).contains(size) else { reply(400); return }
            let data = input[boundary.upperBound...]
            if data.count < size { continue }
            guard data.count == size else { reply(400); return }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] ?? [:]
            let result = engine.emergency(method: String(parts[0]), path: String(parts[1]), body: body)
            reply(result.0, result.1)
            return
        }
        reply(400)
    }

    private func readFullHttpRequest(_ fd: Int32, maxBodyBytes: Int = 262144) -> (method: String, rawPath: String, headers: [String: String], body: Data)? {
        var input = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var headerEnd: Data.Index?
        var contentLength = 0
        var method = "GET"
        var rawPath = "/"
        var headers: [String: String] = [:]

        while input.count < maxBodyBytes + 16384 && ProcessInfo.processInfo.systemUptime < deadline {
            if let end = headerEnd {
                let bodySlice = input[end...]
                if bodySlice.count >= contentLength {
                    return (method, rawPath, headers, Data(bodySlice.prefix(contentLength)))
                }
            }
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            input.append(contentsOf: buf.prefix(n))
            if headerEnd == nil, let boundary = input.range(of: Data("\r\n\r\n".utf8)) {
                headerEnd = boundary.upperBound
                let headStr = String(decoding: input[..<boundary.lowerBound], as: UTF8.self)
                let lines = headStr.components(separatedBy: "\r\n")
                let parts = (lines.first ?? "").split(separator: " ")
                guard parts.count >= 2 else { return nil }
                method = String(parts[0]).uppercased()
                rawPath = String(parts[1])
                for line in lines.dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        let k = line[..<colon].lowercased().trimmingCharacters(in: .whitespaces)
                        let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        headers[k] = v
                    }
                }
                contentLength = min(max(0, Int(headers["content-length"] ?? "0") ?? 0), maxBodyBytes)
                if input[boundary.upperBound...].count >= contentLength {
                    return (method, rawPath, headers, Data(input[boundary.upperBound...].prefix(contentLength)))
                }
            }
        }
        if let end = headerEnd {
            return (method, rawPath, headers, Data(input[end...]))
        }
        return nil
    }

    private func handleRemoteMcp(_ fd: Int32, source: String, endpoint: EmergencyEndpoint) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        func reply(_ status: Int, _ obj: [String: Any], extraHeaders: [String: String] = [:]) {
            let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
            sendJson(fd, status: status, body: data, extraHeaders: extraHeaders)
        }

        guard endpoint.allows(source) else {
            reply(403, ["ok": false, "error": ["code": "forbidden_source", "message": "Only loopback and verified Tailscale 100.64.0.0/10 peers are allowed."]])
            return
        }
        guard let req = readFullHttpRequest(fd) else {
            reply(400, ["ok": false, "error": ["code": "bad_request", "message": "Malformed HTTP request"]])
            return
        }
        guard EmergencyEndpoint.matches(req.headers["authorization"] ?? "", token: token) else {
            reply(401, ["ok": false, "error": ["code": "unauthorized", "message": "Invalid or missing Bearer token"]])
            return
        }

        let cleanPath = req.rawPath.split(separator: "?").first.map(String.init)?.lowercased() ?? "/"
        if req.method == "GET" && cleanPath == "/health" {
            let s = SettingsStore.load()
            let eff = AgentPermission.effective(configured: s.agentRemotePermission, leaseExpiresAt: s.agentRemoteLeaseExpiresAt)
            reply(200, [
                "ok": true,
                "version": AppSettings.appVersion,
                "transport": "streamable-http",
                "permission": eff.effective.rawValue,
                "leaseExpiresAt": s.agentRemoteLeaseExpiresAt
            ])
            return
        }
        if req.method == "GET" && cleanPath == "/mcp" {
            reply(405, ["ok": false, "error": ["code": "method_not_allowed", "message": "Use POST /mcp with JSON-RPC 2.0"]])
            return
        }
        guard req.method == "POST" && cleanPath == "/mcp" else {
            reply(404, ["ok": false, "error": ["code": "not_found", "message": "Use POST /mcp or GET /health"]])
            return
        }
        guard let rpc = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
            reply(400, ["jsonrpc": "2.0", "error": ["code": -32700, "message": "Parse error"]])
            return
        }
        let sessionId = req.headers["mcp-session-id"] ?? UUID().uuidString.lowercased()
        if let response = engine.agentControl.handleMcpJsonRpc(rpc, channel: "remote_http") {
            reply(200, response, extraHeaders: ["Mcp-Session-Id": sessionId])
        } else {
            sendJson(fd, status: 202, body: Data(), extraHeaders: ["Mcp-Session-Id": sessionId])
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard let req = readFullHttpRequest(fd) else { return }
        let method = req.method
        let rawPath = req.rawPath
        let path = rawPath.split(separator: "?").first.map(String.init)?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""

        let encoder = JSONEncoder()
        do {
            switch path {
            case "", "status":
                let st = engine.getStatus()
                let data = try encoder.encode(st)
                sendJson(fd, status: 200, body: data)
            case "dismiss_alert":
                engine.apiDismissAlert()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "start":
                try engine.apiStart()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "stop":
                engine.apiStop()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "restart":
                try engine.apiRestart()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "reload":
                try engine.apiReload()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "select_ai":
                guard method == "POST", engine.apiSelectAi() else {
                    sendJson(fd, status: 409, body: Data("{}".utf8))
                    return
                }
                sendJson(fd, status: 200, body: Data("{}".utf8))
            case "ai_guard_reset":
                let updateIp = rawPath.contains("update=1")
                engine.apiAiGuardReset(updateLockedIp: updateIp)
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "retry_download" where method == "POST":
                engine.apiRetryDownload()
                sendJson(fd, status: 200, body: Data("{}".utf8))
            case "heal":
                engine.apiHeal()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "prepare_upgrade" where method == "POST":
                let handoff = engine.apiPrepareUpgrade()
                let hData = try encoder.encode(handoff)
                let hObj = (try? JSONSerialization.jsonObject(with: hData)) ?? [:]
                let resp = try JSONSerialization.data(withJSONObject: ["ok": true, "handoff": hObj])
                sendJson(fd, status: 200, body: resp)
            case "apply_upgrade" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let staged = obj["stagedAppPath"] as? String ?? ""
                let (ok, msg) = engine.apiApplyUpgrade(stagedAppPath: staged)
                let resp = try JSONSerialization.data(withJSONObject: ["ok": ok, "message": msg])
                sendJson(fd, status: ok ? 200 : 400, body: resp)
            case "agent/meta":
                let meta = engine.agentControl.desktopMeta()
                let resp = try JSONSerialization.data(withJSONObject: meta)
                sendJson(fd, status: 200, body: resp)
            case "agent/rotate_token" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let scope = obj["scope"] as? String ?? "remote"
                _ = engine.agentControl.tokens.rotate(scope: scope)
                let meta = engine.agentControl.desktopMeta()
                let resp = try JSONSerialization.data(withJSONObject: meta)
                sendJson(fd, status: 200, body: resp)
            // MARK: v1.06 NetWatch & Deep Diagnostics
            case "diag/netwatch":
                let snap = engine.netWatch.snapshot()
                let data = try encoder.encode(snap)
                sendJson(fd, status: 200, body: data)
            case "diag/close_conn" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let id = obj["id"] as? String ?? ""
                let ok = engine.netWatch.closeConnection(id: id)
                let resp = try JSONSerialization.data(withJSONObject: ["ok": ok, "id": id])
                sendJson(fd, status: ok ? 200 : 400, body: resp)
            case "diag/ai_health":
                let items = engine.netWatch.runAiHealthCheck()
                let data = try encoder.encode(items)
                sendJson(fd, status: 200, body: data)
            case "diag/full_diagnose":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let incTr = (obj["includeTraceroute"] as? Bool) ?? rawPath.contains("traceroute=1")
                let rep = engine.netWatch.runFullDiagnose(includeTraceroute: incTr)
                let data = try encoder.encode(rep)
                sendJson(fd, status: 200, body: data)
            case "diag/traceroute":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let host = (obj["host"] as? String) ?? queryValue(rawPath, key: "host") ?? "1.1.1.1"
                let tr = engine.netWatch.runTraceroute(host: host)
                let hopsData = try encoder.encode(tr.hops)
                let hopsObj = (try? JSONSerialization.jsonObject(with: hopsData)) ?? []
                var payload: [String: Any] = ["ok": tr.ok, "host": tr.host, "hops": hopsObj]
                if let err = tr.error { payload["error"] = err }
                let resp = try JSONSerialization.data(withJSONObject: payload)
                sendJson(fd, status: tr.ok ? 200 : 400, body: resp)
            // MARK: v1.06 Mobile QR Share (Shadowrocket / Stash)
            case "mobile/share_start" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let fmt = obj["format"] as? String ?? "shadowrocket"
                let ttl = TimeInterval((obj["ttlSec"] as? NSNumber)?.intValue ?? 600)
                let info = try engine.mobileShare.start(settings: SettingsStore.load(), format: fmt, ttlSec: max(30, min(ttl, 1800)))
                let resp = try JSONSerialization.data(withJSONObject: info)
                sendJson(fd, status: 200, body: resp)
            case "mobile/share_stop" where method == "POST":
                engine.mobileShare.stop()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            // MARK: v1.06 Guarded Config Apply & 60s Confirm Rollback
            case "config/apply_guarded" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let reason = obj["reason"] as? String ?? "手动更新配置"
                let timeoutSec = (obj["timeoutSec"] as? NSNumber)?.intValue ?? 60
                let newSettings: AppSettings
                if let sObj = obj["settings"], JSONSerialization.isValidJSONObject(sObj),
                   let sData = try? JSONSerialization.data(withJSONObject: sObj),
                   let decoded = try? JSONDecoder().decode(AppSettings.self, from: sData) {
                    newSettings = decoded
                } else {
                    newSettings = SettingsStore.load()
                }
                let res = engine.guardedConfig.applyGuarded(newSettings: newSettings, reason: reason, timeoutSec: timeoutSec)
                var out: [String: Any] = ["ok": res.ok]
                if let st = res.status, let stData = try? encoder.encode(st),
                   let stObj = try? JSONSerialization.jsonObject(with: stData) {
                    out["pendingConfirm"] = stObj
                }
                if let err = res.error { out["error"] = err }
                let resp = try JSONSerialization.data(withJSONObject: out)
                sendJson(fd, status: res.ok ? 200 : 400, body: resp)
            case "config/confirm" where method == "POST":
                let res = engine.guardedConfig.confirm()
                let resp = try JSONSerialization.data(withJSONObject: ["ok": res.ok, "message": res.message])
                sendJson(fd, status: res.ok ? 200 : 409, body: resp)
            case "config/rollback_pending" where method == "POST":
                let res = engine.guardedConfig.rollbackPending()
                let resp = try JSONSerialization.data(withJSONObject: ["ok": res.ok, "message": res.message])
                sendJson(fd, status: res.ok ? 200 : 409, body: resp)
            // MARK: v1.06 WARP Emergency Escape (Strict CareyAI Isolation)
            case "warp/status":
                let resp = try JSONSerialization.data(withJSONObject: engine.warpControl.status())
                sendJson(fd, status: 200, body: resp)
            case "warp/register" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let ep = obj["endpoint"] as? String ?? ""
                let res = engine.warpControl.register(endpointOverride: ep)
                let ok = (res["ok"] as? Bool) ?? false
                let resp = try JSONSerialization.data(withJSONObject: res)
                sendJson(fd, status: ok ? 200 : 500, body: resp)
            case "warp/toggle" where method == "POST":
                let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
                let enabled = (obj["enabled"] as? Bool) ?? false
                let mode = obj["mode"] as? String
                let ep = obj["endpoint"] as? String
                let res = engine.warpControl.toggle(enabled: enabled, mode: mode, endpoint: ep)
                let ok = (res["ok"] as? Bool) ?? false
                let resp = try JSONSerialization.data(withJSONObject: res)
                sendJson(fd, status: ok ? 200 : 400, body: resp)
            case "warp/test":
                let resp = try JSONSerialization.data(withJSONObject: engine.warpControl.test())
                sendJson(fd, status: 200, body: resp)
            case "agent/rpc" where method == "POST":
                let localToken = engine.agentControl.tokens.localToken()
                guard EmergencyEndpoint.matches(req.headers["authorization"] ?? "", token: localToken) else {
                    sendJson(fd, status: 401, body: Data("{\"ok\":false,\"error\":{\"code\":\"unauthorized\",\"message\":\"Invalid local agent token\"}}".utf8))
                    return
                }
                guard let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] else {
                    sendJson(fd, status: 400, body: Data("{\"ok\":false,\"error\":{\"code\":\"bad_request\",\"message\":\"Invalid JSON\"}}".utf8))
                    return
                }
                if obj["jsonrpc"] != nil {
                    if let reply = engine.agentControl.handleMcpJsonRpc(obj, channel: "local_stdio") {
                        let resp = try JSONSerialization.data(withJSONObject: reply)
                        sendJson(fd, status: 200, body: resp)
                    } else {
                        sendJson(fd, status: 202, body: Data())
                    }
                } else {
                    let tool = obj["tool"] as? String ?? ""
                    let args = obj["arguments"] as? [String: Any] ?? [:]
                    let result = engine.agentControl.invokeTool(name: tool, args: args, channel: "local_cli")
                    let resp = try JSONSerialization.data(withJSONObject: result)
                    sendJson(fd, status: 200, body: resp)
                }
            default:
                sendJson(fd, status: 404, body: Data("{\"error\":\"not_found\"}".utf8))
            }
        } catch {
            engine.log("API error: \(error.localizedDescription)")
            let errObj = ["error": error.localizedDescription]
            let data = (try? JSONSerialization.data(withJSONObject: errObj)) ?? Data("{\"error\":\"internal\"}".utf8)
            sendJson(fd, status: 500, body: data)
        }
    }

    private func queryValue(_ rawPath: String, key: String) -> String? {
        guard let qIdx = rawPath.firstIndex(of: "?") else { return nil }
        let qs = rawPath[rawPath.index(after: qIdx)...]
        for pair in qs.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 && String(kv[0]).lowercased() == key.lowercased() {
                return String(kv[1]).removingPercentEncoding
            }
        }
        return nil
    }

    private func sendJson(_ fd: Int32, status: Int, body: Data, extraHeaders: [String: String] = [:]) {
        let statusText: String
        switch status {
        case 200: statusText = "OK"
        case 202: statusText = "Accepted"
        case 400: statusText = "Bad Request"
        case 401: statusText = "Unauthorized"
        case 403: statusText = "Forbidden"
        case 404: statusText = "Not Found"
        case 405: statusText = "Method Not Allowed"
        case 409: statusText = "Conflict"
        default: statusText = "Internal Server Error"
        }
        var header = "HTTP/1.1 \(status) \(statusText)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        payload.withUnsafeBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            var sent = 0
            while sent < payload.count {
                let r = send(fd, base.advanced(by: sent), payload.count - sent, 0)
                if r <= 0 { break }
                sent += r
            }
        }
    }
}
