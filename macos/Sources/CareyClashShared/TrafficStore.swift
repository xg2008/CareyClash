import Foundation
import Darwin

public struct TrafficSourceStat: Codable, Identifiable, Equatable {
    public var id: String { "\(channel)|\(source.lowercased())" }
    public var source: String = ""
    public var channel: String = "download" // "ai", "download", "direct"
    public var bytes: Int64 = 0

    enum CodingKeys: String, CodingKey {
        case source = "Source"
        case channel = "Channel"
        case bytes = "Bytes"
    }

    public init(source: String = "", channel: String = "download", bytes: Int64 = 0) {
        self.source = source
        self.channel = channel
        self.bytes = bytes
    }
}

public struct TrafficStatsDatabase: Codable {
    public var bootId: String = ""
    public var totalProxyBytes: Int64 = 0
    public var aiProxyBytes: Int64 = 0
    public var downloadProxyBytes: Int64 = 0
    public var directBytes: Int64 = 0
    public var sources: [String: TrafficSourceStat] = [:]
    public var lastUpdatedUtc: String = ""

    enum CodingKeys: String, CodingKey {
        case bootId = "BootId"
        case totalProxyBytes = "TotalProxyBytes"
        case aiProxyBytes = "AiProxyBytes"
        case downloadProxyBytes = "DownloadProxyBytes"
        case directBytes = "DirectBytes"
        case sources = "Sources"
        case lastUpdatedUtc = "LastUpdatedUtc"
    }

    public init(bootId: String = "") {
        self.bootId = bootId
    }
}

public enum TrafficStore {
    private static let lock = NSLock()

    public static func getCurrentBootId() -> String {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        if sysctl(&mib, 2, &tv, &size, nil, 0) == 0 && tv.tv_sec > 0 {
            let bucket = tv.tv_sec / 600
            return String(bucket)
        }
        return DateFormatting.todayUtcDateOnly()
    }

    public static func load() -> TrafficStatsDatabase {
        lock.lock(); defer { lock.unlock() }
        return loadUnlocked()
    }

    private static func loadUnlocked() -> TrafficStatsDatabase {
        let curBoot = getCurrentBootId()
        if let data = try? Data(contentsOf: URL(fileURLWithPath: AppPaths.trafficStatsPath)),
           let db = try? JSONDecoder().decode(TrafficStatsDatabase.self, from: data),
           db.bootId == curBoot {
            return db
        }
        return TrafficStatsDatabase(bootId: curBoot)
    }

    public static func addDeltaBatch(_ deltas: [TrafficSourceStat]) {
        guard !deltas.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var db = loadUnlocked()

        for d in deltas {
            guard d.bytes > 0, !d.source.isEmpty else { continue }
            let ch = d.channel.lowercased()
            if ch == "ai" {
                db.aiProxyBytes += d.bytes
                db.totalProxyBytes += d.bytes
            } else if ch == "direct" {
                db.directBytes += d.bytes
            } else {
                db.downloadProxyBytes += d.bytes
                db.totalProxyBytes += d.bytes
            }

            let key = "\(ch)|\(d.source.lowercased())"
            var existing = db.sources[key] ?? TrafficSourceStat(source: d.source, channel: ch, bytes: 0)
            existing.bytes += d.bytes
            db.sources[key] = existing
        }

        db.lastUpdatedUtc = DateFormatting.nowUtcString()
        if let data = try? JSONEncoder().encode(db) {
            try? data.write(to: URL(fileURLWithPath: AppPaths.trafficStatsPath), options: .atomic)
        }
    }

    public static func formatBytes(_ raw: Int64) -> String {
        let bytes = max(0, raw)
        let kb = 1024.0
        let mb = kb * 1024.0
        let gb = mb * 1024.0
        let tb = gb * 1024.0
        let val = Double(bytes)
        if val >= tb { return String(format: "%.2f TB", val / tb) }
        if val >= gb { return String(format: "%.2f GB", val / gb) }
        return String(format: "%.2f MB", val / mb)
    }
}
