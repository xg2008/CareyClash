import Foundation
import Darwin
import CareyClashShared

struct EmergencyEndpoint: Equatable {
    let ip: String
    let index: UInt32

    static func isTailAddress(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }

    // A carrier-grade NAT address alone does not identify a Tailscale interface.
    static func tunnel() -> EmergencyEndpoint? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(first) }
        var tunnels = Set<String>(), addresses = [String: String]()
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = ptr.pointee
            let name = String(cString: item.ifa_name)
            guard name.hasPrefix("utun"), item.ifa_flags & UInt32(IFF_UP) != 0,
                  let addr = item.ifa_addr else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("fd7a:115c:a1e0:") { tunnels.insert(name) }
            if isTailAddress(ip) { addresses[name] = ip }
        }
        for name in tunnels {
            let index = if_nametoindex(name)
            if let ip = addresses[name], index != 0 { return EmergencyEndpoint(ip: ip, index: index) }
        }
        return nil
    }

    func allows(_ source: String) -> Bool {
        index == 0 ? (ip == "127.0.0.1" && source == ip) : Self.isTailAddress(source) && self == Self.tunnel()
    }

    static func matches(_ header: String, token: String) -> Bool {
        let expected = Array(("Bearer " + token).utf8), actual = Array(header.utf8)
        guard token.utf8.count == 64, expected.count == actual.count else { return false }
        var diff: UInt8 = 0
        for i in expected.indices { diff |= expected[i] ^ actual[i] }
        return diff == 0
    }
}

// Main queue only. The ordinary loopback control server is never exposed on these sockets.
final class EmergencyListeners {
    private var local: DaemonServer?
    private var remote: DaemonServer?
    private var token = ""
    private let engine: DaemonEngine
    init(_ engine: DaemonEngine) { self.engine = engine }

    private func loadToken() -> String? {
        guard geteuid() == 0 else { return nil }
        let path = "/var/db/com.careyclash.emergency-token"
        let fd = open(path, O_RDWR | O_NOFOLLOW | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == 0, info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0 else { return nil }
        if info.st_size == 0 {
            var bytes = [UInt8](repeating: 0, count: 32)
            arc4random_buf(&bytes, bytes.count)
            let value = bytes.map { String(format: "%02x", $0) }.joined()
            guard value.withCString({ write(fd, $0, 64) }) == 64 else { return nil }
            return value
        }
        var bytes = [UInt8](repeating: 0, count: 64)
        guard info.st_size == 64, read(fd, &bytes, 64) == 64 else { return nil }
        return String(bytes: bytes, encoding: .ascii)
    }

    func refresh() {
        if token.isEmpty { token = loadToken() ?? "" }
        guard !token.isEmpty else { return }
        func listen(_ endpoint: EmergencyEndpoint) -> DaemonServer? {
            let server = DaemonServer(engine: engine, port: 29092, endpoint: endpoint, token: token)
            do { try server.start(); return server }
            catch { engine.log("Emergency listener unavailable on \(endpoint.ip)"); return nil }
        }
        if local == nil { local = listen(EmergencyEndpoint(ip: "127.0.0.1", index: 0)) }
        let endpoint = EmergencyEndpoint.tunnel()
        if endpoint != remote?.endpoint {
            remote?.stop()
            remote = endpoint.flatMap(listen)
        }
    }

    func stop() { local?.stop(); remote?.stop() }
}
