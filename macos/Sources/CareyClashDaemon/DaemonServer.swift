import Foundation
import Darwin
import CareyClashShared

final class DaemonServer {
    private let engine: DaemonEngine
    private let port: UInt16
    private var serverFd: Int32 = -1
    private var running = false
    private let acceptQueue = DispatchQueue(label: "com.careyclash.daemon.http", attributes: .concurrent)

    init(engine: DaemonEngine, port: Int) {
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
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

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
        engine.log("Control API listening on 127.0.0.1:\(port)")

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
                if !running { break }
                continue
            }
            acceptQueue.async { [weak self] in
                self?.handleClient(clientFd)
            }
        }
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
