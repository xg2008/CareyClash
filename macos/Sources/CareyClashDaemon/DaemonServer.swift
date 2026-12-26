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

    init(engine: DaemonEngine, port: Int, endpoint: EmergencyEndpoint? = nil, token: String = "") {
        self.endpoint = endpoint
        self.token = token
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
                    self.handleEmergency(clientFd, source: source, endpoint: endpoint)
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

    private func handleClient(_ fd: Int32) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var buf = [UInt8](repeating: 0, count: 4096)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { return }
        let reqStr = String(decoding: buf[0..<n], as: UTF8.self)
        let firstLine = reqStr.components(separatedBy: "\r\n").first ?? ""
        let parts = firstLine.split(separator: " ")
        let rawPath = parts.count >= 2 ? String(parts[1]) : "/"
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
                guard parts.first == "POST", engine.apiSelectAi() else {
                    sendJson(fd, status: 409, body: Data("{}".utf8))
                    return
                }
                sendJson(fd, status: 200, body: Data("{}".utf8))
            case "ai_guard_reset":
                let updateIp = rawPath.contains("update=1")
                engine.apiAiGuardReset(updateLockedIp: updateIp)
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
            case "retry_download" where parts.first == "POST":
                engine.apiRetryDownload()
                sendJson(fd, status: 200, body: Data("{}".utf8))
            case "heal":
                engine.apiHeal()
                sendJson(fd, status: 200, body: Data("{\"ok\":true}".utf8))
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

    private func sendJson(_ fd: Int32, status: Int, body: Data) {
        let statusText = status == 200 ? "OK" : (status == 404 ? "Not Found" : "Internal Server Error")
        let header = "HTTP/1.1 \(status) \(statusText)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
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
