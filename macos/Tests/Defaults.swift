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
check(settings.versionLabel == (AppSettings.isPrivateEdition ? "v1.04 · 私有配置" : "v1.04 · 公开版"))
check(settings.defaultAiNode.isEmpty && settings.defaultDownloadNode.isEmpty)
let legacy = try decode(#"{"DefaultTaiwanNode":"legacy","SubscriptionUrl":"primary","GoogleLandingSubUrl":"secondary","UsQuotaExhaustedMonth":"2020-03"}"#)
check(legacy.defaultDownloadNode == "legacy" && legacy.privateProfileEnabled)
check(legacy.usQuotaExhaustedMonth == "2020-03")
check(try decode(#"{"DefaultTaiwanNode":"old","DefaultDownloadNode":""}"#).defaultDownloadNode == "old")
check(try decode(#"{"DefaultTaiwanNode":"old","DefaultDownloadNode":"new"}"#).defaultTaiwanNode == "new")
check(try decode(#"{"DefaultAiNode":"demo","PrivateProfileEnabled":false}"#).privateProfileEnabled == false)
let windows = try decode(#"{"DefaultAiNode":"A","DefaultDownloadNode":"B","PrivateProfileEnabled":true,"SubscriptionUrl":"primary","GoogleLandingSubUrl":"secondary","GitHubRepo":"obsolete"}"#)
check(windows.versionLabel == "v1.04 · 私有配置" && windows.gitHubRepo == "xg2008/CareyClash")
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
print("PASS \(count) checks, \(AppSettings.editionTag)")
