import Foundation
import CareyClashShared

var count = 0
func check(_ condition: Bool, line: Int = #line) {
    guard condition else { print("FAIL at line \(line)"); exit(1) }
    count += 1
}

func decode(_ json: String) throws -> AppSettings {
    try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
}

guard ProcessInfo.processInfo.environment["CAREYCLASH_DATA_DIR"]?.contains("/.build/test-defaults.") == true else {
    fatalError("Run via Scripts/test_defaults.sh in isolated test data")
}
var settings = try decode("{}")
check(settings.privateProfileEnabled == AppSettings.isPrivateEdition)
check(settings.versionLabel == (AppSettings.isPrivateEdition ? "v1.05 · 私有配置" : "v1.05 · 公开版"))
check(settings.defaultAiNode.isEmpty && settings.defaultDownloadNode.isEmpty)
let legacy = try decode(#"{"DefaultTaiwanNode":"legacy","SubscriptionUrl":"primary","GoogleLandingSubUrl":"secondary","UsQuotaExhaustedMonth":"2020-03"}"#)
check(legacy.defaultDownloadNode == "legacy" && legacy.privateProfileEnabled)
check(legacy.usQuotaExhaustedMonth == "2020-03")
check(try decode(#"{"DefaultTaiwanNode":"old","DefaultDownloadNode":""}"#).defaultDownloadNode == "old")
check(try decode(#"{"DefaultTaiwanNode":"old","DefaultDownloadNode":"new"}"#).defaultTaiwanNode == "new")
check(try decode(#"{"DefaultAiNode":"demo","PrivateProfileEnabled":false}"#).privateProfileEnabled == false)
let windows = try decode(#"{"DefaultAiNode":"A","DefaultDownloadNode":"B","PrivateProfileEnabled":true,"SubscriptionUrl":"primary","GoogleLandingSubUrl":"secondary","GitHubRepo":"obsolete"}"#)
check(windows.versionLabel == "v1.05 · 私有配置" && windows.gitHubRepo == "xg2008/CareyClash")
check(SettingsStore.save(windows))
check(SettingsStore.load() == windows)
try #"{"defaultAiNode":"x","defaultTaiwanNode":"y","privateProfileEnabled":true,"subscriptionUrl":"z"}"#.write(toFile: AppPaths.settingsPath, atomically: true, encoding: .utf8)
let oldMac = SettingsStore.load()
check(oldMac.privateProfileEnabled && oldMac.defaultAiNode == "x" && oldMac.defaultDownloadNode == "y" && oldMac.subscriptionUrl == "z")
let encoded = try JSONEncoder().encode(windows)
let object = try JSONSerialization.jsonObject(with: encoded) as! [String:Any]
check(object["DefaultAiNode"] as? String == "A" && object["DefaultDownloadNode"] as? String == "B")
check(object["DefaultTaiwanNode"] as? String == "B" && object["PrivateProfileEnabled"] as? Bool == true)
let backup = try JSONEncoder().encode(["settings.json": String(decoding: encoded, as: UTF8.self)])
let imported = try JSONDecoder().decode([String:String].self, from: backup)
check(try decode(imported["settings.json"]!) == windows)

settings.setDefaultNode("node-C", ai: true)
settings.setDefaultNode("node-B", ai: false)
check(settings.defaultAiNode == settings.aiSelectedNode && settings.aiSelectedNode == "node-C")
check(settings.defaultDownloadNode == settings.lastSelectedNode && settings.defaultTaiwanNode == "node-B")
check(!ProxyNodeInfo(name: "DIRECT").isRealNode && !ProxyNodeInfo(name: "REJECT").isRealNode)
check(!ProxyNodeInfo(name: "group", type: "LoadBalance").isRealNode && !ProxyNodeInfo(name: "剩余流量").isRealNode)
settings.tunEnabled = false
settings.googleLandingSubUrl = ""
let base = """
proxies:
  - {name: node-A, type: http, server: 192.0.2.1, port: 8001}
  - {name: node-B, type: http, server: 192.0.2.2, port: 8002}
  - {name: node-C, type: http, server: 192.0.2.3, port: 8003}
proxy-groups:
"""
func render(_ group: String) throws -> String {
    let raw = base + "\n" + group + "\nrules:\n  - MATCH,CareyProxy\n"
    _ = try ConfigBuilder.buildRuntimeConfig(raw, settings: &settings)
    return try String(contentsOfFile: AppPaths.runtimeConfigPath, encoding: .utf8)
}
let flow = "  - {name: CareyProxy, type: select, proxies: [node-A, node-B, node-C]}"
let block = "  - name: CareyProxy\n    type: select\n    proxies:\n      - node-A\n      - node-B\n      - node-C"
let inline = "  - name: CareyProxy\n    type: select\n    proxies: [node-A, node-B, node-C]"
let yaml = try render(flow)
check(yaml.contains("proxies: [node-B, node-A, node-C]"))
check(yaml.contains("name: \"CareyAI\"\n    type: select\n    proxies:\n      - \"node-C\""))
check(try render(block).contains("proxies:\n      - node-B\n      - node-A"))
check(try render(inline).contains("proxies: [node-B, node-A, node-C]"))
let offline = CoreClient().readOfflineNodesFromYaml(settings)
check(offline.ai.count == 3 && offline.airport.count == 3)
_ = try render("  - {name: CareyProxy, type: select, proxies: [node-A, node-B, DIRECT]}")
let limited = CoreClient().readOfflineNodesFromYaml(settings)
check(limited.airport.map(\.name) == ["node-A", "node-B"] && limited.ai.count == 3)
settings.defaultDownloadNode = "missing"
check(try render(block).contains("proxies:\n      - node-A"))
settings.aiIpGuardEnabled = true
settings.lockedAiExitIp = "192.0.2.11"
let guarded = try render(flow)
check(guarded.contains("proxies:\n      - REJECT\n      - \"node-C\"") && guarded.contains("store-selected: false"))
check(guarded.contains("DOMAIN,speed.cloudflare.com,CareyGuardProbe"))
var operations: [String] = []
func attempt(ip: String, tripped: Bool = false) -> AiNodeSwitch.Result {
    operations = []
    return AiNodeSwitch.apply(settings, target: "node-C", tripped: tripped,
        select: { operations.append("\($0)/\($1)"); return true },
        flush: { operations.append("flush") }, probe: { operations.append("probe"); return ip })
}
check(attempt(ip: "192.0.2.11") == .selected)
check(operations.first == "CareyAI/REJECT" && operations.last == "CareyAI/node-C")
check(attempt(ip: "192.0.2.12") == .blocked("192.0.2.12") && !operations.contains("CareyAI/node-C"))
check(attempt(ip: "") == .blocked("") && !operations.contains("CareyAI/node-C"))
check(attempt(ip: "", tripped: true) == .blocked("") && operations == ["CareyAI/REJECT", "flush"])
let unavailable = AiNodeSwitch.apply(settings, target: "node-C", tripped: false,
    select: { $0 == "CareyAI" && $1 == "REJECT" }, flush: {}, probe: { fatalError("Probe unavailable") })
check(unavailable == .blocked(""))
settings.aiIpGuardEnabled = false
settings.defaultDownloadNode = "node-B"
let uri = "trojan://test@192.0.2.1:443#node-A\ntrojan://test@192.0.2.2:443#node-B\ntrojan://test@192.0.2.3:443#node-C"
_ = try ConfigBuilder.buildRuntimeConfig(uri, settings: &settings)
let rendered = try String(contentsOfFile: AppPaths.runtimeConfigPath, encoding: .utf8)
check(rendered.contains("name: CareyProxy\n    type: select\n    proxies:\n      - \"node-B\""))
check(rendered.contains("name: \"CareyAI\"\n    type: select\n    proxies:\n      - \"node-C\""))
for config in [yaml, rendered] {
    check(config.contains("MATCH,CareyAI") && !config.contains("MATCH,CareyProxy"))
    check(config.contains("release-assets.githubusercontent.com,CareyProxy") && config.contains("docker.io,CareyProxy") && config.contains("cdn-lfs.hf.co,CareyProxy"))
    check(!config.contains("youtube.com,CareyProxy") && !config.contains("tiktok.com,CareyProxy") && config.contains("huggingface.co,CareyAI"))
    check(config.contains("DOMAIN-SUFFIX,t3coderelay.com,DIRECT") && config.contains("+.t3coderelay.com"))
    check(config.contains("fd7a:115c:a1e0::/48") && config.contains("dns-query#CareyAutoFailover"))
    check(config.contains("interval: 20\n    timeout: 3000\n    lazy: false"))
    check(config.range(of: "100.64.0.0/10,DIRECT")!.lowerBound < config.range(of: "DST-PORT,443")!.lowerBound)
}
settings.defaultAiNode = "missing"
check(try render(flow).contains("name: \"CareyAI\"\n    type: select\n    proxies:\n      - REJECT"))
settings.googleLandingSubUrl = "https://example.invalid"
do { _ = try render(flow); check(false) } catch { check(true) }
settings.defaultAiNode = "SG-1"
settings.enableHighAvailRelay = true
settings.enableAiChainRelay = true
try "proxies:\n  - {name: SG-1, type: http, server: 192.0.2.4, port: 8004}\n".write(toFile: AppPaths.googleSubPath, atomically: true, encoding: .utf8)
let dual = try render(block)
check(dual.contains("dialer-proxy: \"CareyRelay\"") && dual.contains("dns-query#CareyRelay"))
check(dual.contains("MATCH,CareyAI") && dual.contains("      - \"SG-1\"\n      - REJECT"))
check(DownloadRecovery.rank("TW 02", relativeTo: "TW 01") < DownloadRecovery.rank("HK 01", relativeTo: "TW 01"))
check(DownloadRecovery.rank("HK 01", relativeTo: "TW 01") < DownloadRecovery.rank("JP 01", relativeTo: "TW 01"))
check(DownloadRecovery.rank("JP 01", relativeTo: "TW 01") < DownloadRecovery.rank("SG 01", relativeTo: "TW 01"))
check(DownloadRecovery.rank("SG 01", relativeTo: "TW 01") < DownloadRecovery.rank("US 01", relativeTo: "TW 01"))
check(NodeScorer.isHongKongNode("香港 01") && !NodeScorer.isClaudeFriendly("香港 01"))
var recovery = DownloadRecovery()
func tick(_ t: Double, _ ok: Bool, _ current: String = "TW 01", manual: Bool = false) -> DownloadRecovery.Action {
    recovery.tick(current: current, pin: "TW 01", now: t, manual: manual, healthy: { $0 == "TW 01" ? ok : true })
}
check(tick(0, false) == .wait && tick(20, false) == .wait)
check(tick(40, true) == .wait && tick(60, false) == .wait && tick(80, false) == .wait)
check(tick(100, false) == .findBackup)
recovery.switched(from: "TW 01", to: "TW 02", pin: "TW 01", at: 100)
for t in [159,160,219,220,280,340,400] { check(tick(Double(t), t != 280, "TW 02") == .wait) }
check(tick(460, true, "TW 02") == .restore)
check(tick(461, false, "TW 02", manual: true) == .wait)
check(tick(462, true, "TW 02", manual: true) == .restore)
check(tick(463, true, "JP 01") == .wait && recovery.temporary.isEmpty)
recovery.switched(from: "TW 01", to: "TW 02", pin: "TW 01", at: 500)
recovery.switched(from: "TW 02", to: "JP 01", pin: "TW 01", at: 560)
check(recovery.origin == "TW 01")
check(recovery.tick(current: "JP 01", pin: "JP 01", now: 800, manual: false, healthy: { _ in true }) == .wait && recovery.origin.isEmpty)

// v1.05 Shared Unit Assertions (Skyline, Permissions/Leases, Sovereignty, Redaction, Snapshots, Upgrade Handoff, Route Explainer)
check(!settings.agentLocalEnabled && !settings.agentRemoteEnabled && !settings.agentAllowAiNodeChange && settings.showCitySkyline)
check(SkylineRegion.classify(nodeName: "🇸🇬 Carey-新加坡（主力）") == .sg)
check(SkylineRegion.classify(nodeName: "🇯🇵日本高速04|BGP|CUCM") == .jp)
check(SkylineRegion.classify(nodeName: "🇭🇰香港高速01") == .hk)
check(SkylineRegion.classify(nodeName: "🇹🇼台湾台北") == .tw)
check(SkylineRegion.classify(nodeName: "🇺🇸洛杉矶") == .us)
check(SkylineRegion.classify(nodeName: "🇬🇧London-01") == .gb)
check(SkylineRegion.classify(nodeName: "🇩🇪法兰克福") == .de)
check(SkylineRegion.classify(nodeName: "🇰🇷首尔") == .kr)
check(SkylineRegion.classify(nodeName: "🇸🇬 Singapore", connected: false) == .direct)

let now = Date()
let futureLease = AgentPermission.formatIsoDate(now.addingTimeInterval(1800))
let pastLease = AgentPermission.formatIsoDate(now.addingTimeInterval(-60))
check(AgentPermission.effective(configured: "proxy_control", leaseExpiresAt: futureLease, now: now) == (.proxyControl, false))
check(AgentPermission.effective(configured: "proxy_control", leaseExpiresAt: pastLease, now: now) == (.readOnly, true))
check(AgentPermission.effective(configured: "admin", leaseExpiresAt: "", now: now) == (.admin, false))

check(SovereigntyRuleGuard.validateRule(matchType: "DOMAIN-SUFFIX", value: "t3coderelay.com", target: "REJECT")?.code == "sovereignty_protected")
check(SovereigntyRuleGuard.validateRule(matchType: "IP-CIDR", value: "100.64.0.0/10", target: "CareyAI")?.code == "sovereignty_protected")
check(SovereigntyRuleGuard.validateRule(matchType: "DOMAIN-SUFFIX", value: "tailscale.com", target: "DIRECT") == nil)
check(SovereigntyRuleGuard.validateRule(matchType: "DOMAIN-SUFFIX", value: "example.org", target: "DIRECT") == nil)

let fakeSubUrl = "https://" + "sub.example.invalid" + "/api/v1/client/subscribe" + "?token=dummy123"
let redacted = AgentRedactor.redact("Bearer abcdefgh12345678 \(fakeSubUrl) trojan://pw@192.0.2.9:443#n")
check(!redacted.contains("abcdefgh12345678") && !redacted.contains("dummy123") && !redacted.contains("pw@192.0.2.9"))

settings.customAgentRules = [CustomAgentRule(id: "r1", matchType: "DOMAIN-SUFFIX", value: "openai.example.test", target: "DIRECT")]
let withAgentRule = try render(flow)
check(withAgentRule.contains("DOMAIN-SUFFIX,openai.example.test,DIRECT"))
check(withAgentRule.range(of: "100.64.0.0/10,DIRECT")!.lowerBound < withAgentRule.range(of: "openai.example.test,DIRECT")!.lowerBound)

let explainCustom = RouteExplainer.explain(host: "api.openai.example.test", ip: "", port: 443, process: "", settings: settings, activeRules: [], activeAiNode: "SG-1", activeDownloadNode: "JP-4")
check((explainCustom["outbound"] as? String) == "DIRECT" && (explainCustom["source"] as? String) == "custom_agent_rule")
let explainTs = RouteExplainer.explain(host: "foo.t3coderelay.com", ip: "", port: 443, process: "", settings: settings, activeRules: [], activeAiNode: "SG-1", activeDownloadNode: "JP-4")
check((explainTs["outbound"] as? String) == "DIRECT" && (explainTs["source"] as? String) == "sovereignty")
let explainDl = RouteExplainer.explain(host: "release-assets.githubusercontent.com", ip: "", port: 443, process: "", settings: settings, activeRules: [], activeAiNode: "SG-1", activeDownloadNode: "JP-4")
check((explainDl["outbound"] as? String) == settings.primaryGroupName && (explainDl["resolvedNode"] as? String) == "JP-4")

for i in 0..<23 {
    _ = SnapshotStore.create(settings: settings, reason: "test-\(i)")
    usleep(2000)
}
check(SnapshotStore.list(limit: 30).count == 20)

let handoff = UpgradeHandoff(version: "1.05", createdAtUtc: AgentPermission.formatIsoDate(now), ttlSec: 120, preserveCore: true, mihomoPid: 4242, mihomoSha256: "abc123", controllerPort: 29090, tunActive: true, systemProxyActive: false, activeAiNode: "SG-1", activeDownloadNode: "JP-4", activeRelayNode: "HK-1")
check(handoff.save() && UpgradeHandoff.load() == handoff && handoff.isFresh(now: now))
let staleHandoff = UpgradeHandoff(version: "1.05", createdAtUtc: pastLease, ttlSec: 30, preserveCore: true, mihomoPid: 4242, mihomoSha256: "abc123")
check(!staleHandoff.isFresh(now: now))
UpgradeHandoff.clear()
check(UpgradeHandoff.load() == nil)

print("PASS \(count) checks, \(AppSettings.editionTag)")
