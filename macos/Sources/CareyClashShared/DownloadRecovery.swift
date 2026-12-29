import Foundation

/// A process-local lease. Only the caller can commit a verified selector change.
public struct DownloadRecovery {
    public enum Action { case wait, findBackup, restore }
    public private(set) var origin = ""
    public private(set) var temporary = ""
    private var observed = ""
    public private(set) var preferred = ""
    private var failed = 0
    private var passed = 0
    private var started: TimeInterval = 0
    private var nextCheck: TimeInterval = 0
    public init() {}

    public mutating func switched(from: String, to: String, pin: String, at now: TimeInterval) {
        if origin.isEmpty { origin = from }
        preferred = pin
        temporary = to
        observed = to
        failed = 0
        passed = 0
        started = now
        nextCheck = now + 60
    }

    public mutating func tick(current: String, pin: String, now: TimeInterval, manual: Bool,
                              healthy: (String) -> Bool) -> Action {
        if current != observed || pin != preferred {
            self = DownloadRecovery()
            observed = current
            preferred = pin
        }
        if !temporary.isEmpty && (manual || now >= nextCheck) {
            let ok = healthy(origin)
            if manual && ok { return .restore }
            if !ok { passed = 0 }
            if now >= nextCheck {
                nextCheck = now + 60
                if ok { passed += 1 }
                if passed >= 3 && now - started >= 180 { return .restore }
            }
        }
        if manual { return .wait }
        failed = healthy(current) ? 0 : failed + 1
        return failed >= 3 ? .findBackup : .wait
    }

    public static func rank(_ name: String, relativeTo original: String) -> Int {
        guard let code = NodeScorer.detectRegionCode(name) else { return 6 }
        if code == NodeScorer.detectRegionCode(original) { return 0 }
        return ["HK": 1, "JP": 2, "SG": 3, "TW": 4, "US": 5][code] ?? 6
    }
}
