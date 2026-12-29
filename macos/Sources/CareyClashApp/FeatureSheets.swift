import SwiftUI
import AppKit
import CareyClashShared

struct SheetOverlayContainer: View {
    @ObservedObject var vm: AppViewModel
    let sheet: ActiveSheet
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        ZStack {
            Color.black.opacity(vm.isDark ? 0.55 : 0.28)
                .ignoresSafeArea()
                .onTapGesture { vm.activeSheet = nil }

            VStack(spacing: 0) {
                // Sheet Header
                HStack {
                    Text(sheetTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Button { vm.activeSheet = nil } label: {
                        ZStack {
                            Circle()
                                .fill(vm.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                                .frame(width: 26, height: 26)
                            Text("✕").font(.system(size: 11.5)).foregroundColor(theme.textSub)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .frame(height: 46)

                ScrollView(showsIndicators: false) {
                    sheetBody
                        .padding(.horizontal, 15)
                        .padding(.bottom, 16)
                }
            }
            .frame(maxWidth: 364, maxHeight: 580)
            .background(theme.bg)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(vm.isDark ? 0.16 : 0.7), lineWidth: 1))
            .cornerRadius(20)
            .shadow(color: .black.opacity(vm.isDark ? 0.45 : 0.22), radius: 22, y: 6)
            .padding(14)
        }
    }

    private var sheetTitle: String {
        switch sheet {
        case .stats: return "流量统计（开机至今）"
        case .rules: return "分流规则管理"
        case .proxyMode: return "选择代理模式"
        case .subscription: return "双通道订阅配置"
        case .pipelineFix(let stage):
            let ok = stage == 1 ? vm.pipeline.appToCoreOk : vm.pipeline.coreToProxyOk
            return ok ? "链路状态正常" : "链路异常诊断"
        case .wifiOnDemand: return "Wi-Fi 按需情景模式"
        case .quickRules: return "最近域名 · 指令 & 每周建议"
        case .language: return "选择界面语言（32 种语言）"
        case .nodePriority: return "自定义节点地区排序优先级"
        case .backupRestore: return "备份与恢复"
        case .disclaimer: return "免责声明"
        case .agentControl: return "AI 接管（CLI / MCP）与审计回滚"
        case .mobileQr: return "扫码同步到 iPhone（小火箭 / Stash）"
        case .warpEscape: return "WARP 应急逃生通道（默认关闭）"
        }
    }

    @ViewBuilder
    private var sheetBody: some View {
        switch sheet {
        case .stats: StatsSheetBody(vm: vm)
        case .rules: RulesSheetBody(vm: vm)
        case .proxyMode: ProxyModeSheetBody(vm: vm)
        case .subscription: SubscriptionSheetBody(vm: vm)
        case .pipelineFix(let stage): PipelineFixSheetBody(vm: vm, stage: stage)
        case .wifiOnDemand: WifiOnDemandSheetBody(vm: vm)
        case .quickRules: QuickRulesSheetBody(vm: vm)
        case .language: LanguageSheetBody(vm: vm)
        case .nodePriority: NodePrioritySheetBody(vm: vm)
        case .backupRestore: BackupRestoreSheetBody(vm: vm)
        case .disclaimer: DisclaimerSheetBody(vm: vm)
        case .agentControl: AgentControlSheetBody(vm: vm)
        case .mobileQr: MobileQrSheetBody(vm: vm)
        case .warpEscape: WarpEscapeSheetBody(vm: vm)
        }
    }
}

// MARK: - 1. Traffic Stats Sheet

private struct StatsSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedTab = 0
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    private let tabKeys = ["all", "ai", "download", "direct"]
    private let tabTitles = ["全部", "AI通道", "下载通道", "直连"]

    var body: some View {
        let db = TrafficStore.load()
        let totalProxy = db.totalProxyBytes
        let aiPct = totalProxy > 0 ? Double(db.aiProxyBytes) * 100.0 / Double(totalProxy) : 0
        let dlPct = totalProxy > 0 ? Double(db.downloadProxyBytes) * 100.0 / Double(totalProxy) : 0

        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("自开机至今代理总流量").font(.system(size: 11.2)).foregroundColor(theme.textSub)
                Text(TrafficStore.formatBytes(totalProxy))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(theme.textPrimary)

                GeometryReader { geo in
                    let w = geo.size.width
                    let aiW = totalProxy > 0 ? max(6, w * CGFloat(aiPct / 100.0)) : w * 0.5
                    HStack(spacing: 0) {
                        Rectangle().fill(CCTheme.indigo).frame(width: aiW)
                        Rectangle().fill(CCTheme.emerald)
                    }
                    .cornerRadius(5)
                }
                .frame(height: 10)
                .padding(.vertical, 4)

                HStack {
                    Text(String(format: "● AI：%@ (%.1f%%)", TrafficStore.formatBytes(db.aiProxyBytes), aiPct))
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(CCTheme.indigo)
                    Spacer()
                    Text(String(format: "● 下载：%@ (%.1f%%)", TrafficStore.formatBytes(db.downloadProxyBytes), dlPct))
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(CCTheme.emerald)
                }
                Text("本地直连流量（不占代理）：\(TrafficStore.formatBytes(db.directBytes))")
                    .font(.system(size: 10.8)).foregroundColor(theme.textSub)
            }
            .padding(14)
            .background(theme.card)
            .cornerRadius(15)

            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { idx in
                    Button { selectedTab = idx } label: {
                        Text(tabTitles[idx])
                            .font(.system(size: 11.2, weight: selectedTab == idx ? .bold : .semibold))
                            .foregroundColor(selectedTab == idx ? CCTheme.iosBlue : theme.textSub)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(selectedTab == idx ? theme.card : Color.clear)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(theme.segTrack)
            .cornerRadius(11)

            let filter = tabKeys[selectedTab]
            let items = db.sources.values
                .filter { filter == "all" || $0.channel.caseInsensitiveCompare(filter) == .orderedSame }
                .sorted { $0.bytes > $1.bytes }
                .prefix(40)

            VStack(spacing: 0) {
                if items.isEmpty {
                    Text("该分类暂无流量记录（连接后自动累计）")
                        .font(.system(size: 11.8))
                        .foregroundColor(theme.textSub)
                        .padding(24)
                } else {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, it in
                        HStack {
                            let tag = it.channel == "ai" ? "[AI] " : (it.channel == "direct" ? "[直连] " : "[下载] ")
                            Text(tag + it.source)
                                .font(.system(size: 11.8))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(TrafficStore.formatBytes(it.bytes))
                                .font(.system(size: 11.8, weight: .semibold))
                                .foregroundColor(it.channel == "ai" ? CCTheme.indigo : (it.channel == "direct" ? theme.textSub : CCTheme.emerald))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        if idx < items.count - 1 { Divider().background(theme.divider).padding(.leading, 12) }
                    }
                }
            }
            .background(theme.card)
            .cornerRadius(15)
        }
    }
}

// MARK: - 2. Rules Manager Sheet

private struct RulesSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var newDomain = ""
    @State private var newTarget = "{AI}"
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    private struct RuleRow: Identifiable {
        var id: String { "\(domain)|\(isCustom)" }
        let domain: String
        let target: String
        let isCustom: Bool
        let rawLine: String
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                TextField("输入域名，如 claude.ai", text: $newDomain)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Picker("", selection: $newTarget) {
                    Text("AI通道").tag("{AI}")
                    Text("下载通道").tag("{PROXY}")
                    Text("直连").tag("DIRECT")
                    Text("屏蔽").tag("REJECT")
                }
                .labelsHidden()
                .frame(width: 82)
                Button("添加") {
                    let clean = newDomain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !clean.isEmpty else { return }
                    setDomainRule(clean, target: newTarget)
                    newDomain = ""
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .background(theme.card)
            .cornerRadius(13)

            // Locked Sovereignty Direct Protection Header (Cannot be reordered above)
            HStack(spacing: 6) {
                Text("🔒 主权直连保护已置顶（Tailscale / 局域网 / T3 中继永久最高优先级）")
                    .font(.system(size: 10.2, weight: .semibold))
                    .foregroundColor(CCTheme.emerald)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CCTheme.emerald.opacity(vm.isDark ? 0.14 : 0.10))
            .cornerRadius(10)

            let rows = buildRows()
            let customCount = vm.settings.customRules.count
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { idx, item in
                    HStack(spacing: 6) {
                        let accent: Color = item.target == "{AI}" ? CCTheme.indigo : (item.target == "DIRECT" ? CCTheme.iosBlue : CCTheme.emerald)
                        BrandFaviconBadge(domain: item.domain, accent: accent)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.domain)
                                .font(.system(size: 11.4, weight: .semibold))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            let lbl = item.target == "{AI}" ? "AI代理" : (item.target == "DIRECT" ? "直连" : (item.target == "REJECT" ? "屏蔽" : "下载代理"))
                            Text("\(item.isCustom ? "自定义 #\(idx + 1)" : "内置") · \(lbl)")
                                .font(.system(size: 9.8))
                                .foregroundColor(theme.textSub)
                        }
                        Spacer(minLength: 3)
                        HStack(spacing: 3) {
                            if item.isCustom && customCount > 1 {
                                if idx > 0 {
                                    miniPill("↑", active: false, col: theme.textSub) { moveCustomRule(from: idx, to: idx - 1) }
                                }
                                if idx < customCount - 1 {
                                    miniPill("↓", active: false, col: theme.textSub) { moveCustomRule(from: idx, to: idx + 1) }
                                }
                            }
                            miniPill("AI", active: item.target == "{AI}", col: CCTheme.indigo) { setDomainRule(item.domain, target: "{AI}") }
                            miniPill("下载", active: item.target == "{PROXY}", col: CCTheme.emerald) { setDomainRule(item.domain, target: "{PROXY}") }
                            miniPill("直连", active: item.target == "DIRECT", col: CCTheme.iosBlue) { setDomainRule(item.domain, target: "DIRECT") }
                            if item.isCustom {
                                miniPill("删", active: false, col: CCTheme.rose) {
                                    vm.settings.customRules.removeAll { $0 == item.rawLine }
                                    vm.applyGuardedSettings(reason: "删除自定义规则 \(item.domain)")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 46)
                    if idx < rows.count - 1 { Divider().background(theme.divider).padding(.leading, 40) }
                }
            }
            .background(theme.card)
            .cornerRadius(15)
        }
    }

    private func moveCustomRule(from: Int, to: Int) {
        guard from >= 0, to >= 0, from < vm.settings.customRules.count, to < vm.settings.customRules.count else { return }
        let item = vm.settings.customRules.remove(at: from)
        vm.settings.customRules.insert(item, at: to)
        vm.applyGuardedSettings(reason: "调整自定义规则顺序")
    }

    private func setDomainRule(_ dom: String, target: String) {
        vm.settings.customRules.removeAll { $0.lowercased().contains(",\(dom),") }
        vm.settings.customRules.insert("DOMAIN-SUFFIX,\(dom),\(target)", at: 0)
        vm.applyGuardedSettings(reason: "更新分流规则 \(dom) -> \(target)")
    }

    private func buildRows() -> [RuleRow] {
        var rows: [RuleRow] = []
        var seen = Set<String>()
        for r in vm.settings.customRules {
            let parts = r.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count >= 3 {
                seen.insert(parts[1].lowercased())
                rows.append(RuleRow(domain: parts[1], target: parts[2], isCustom: true, rawLine: r))
            }
        }
        let builtInAi = ["claude.ai", "gemini.google.com", "chatgpt.com", "openai.com", "antigravity.google", "cursor.com", "perplexity.ai", "grok.com", "github.com", "youtube.com", "netflix.com", "tiktok.com", "docker.io"]
        let builtInDl = vm.settings.moduleVideoAirport ? ConfigBuilder.downloadHosts : []
        let builtInCn = ["baidu.com", "qq.com", "taobao.com", "bilibili.com", "jd.com", "feishu.cn"]
        for d in builtInAi where seen.insert(d).inserted { rows.append(RuleRow(domain: d, target: "{AI}", isCustom: false, rawLine: "")) }
        for d in builtInDl where seen.insert(d).inserted { rows.append(RuleRow(domain: d, target: "{PROXY}", isCustom: false, rawLine: "")) }
        for d in builtInCn where seen.insert(d).inserted { rows.append(RuleRow(domain: d, target: "DIRECT", isCustom: false, rawLine: "")) }
        return rows
    }

    private func miniPill(_ title: String, active: Bool, col: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.8, weight: .semibold))
                .foregroundColor(active ? .white : col)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(active ? col : col.opacity(0.14))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 3. Proxy Mode Sheet

private struct ProxyModeSheetBody: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    private let modes: [(key: String, title: String, desc: String)] = [
        ("rule", "规则模式（推荐）", "外网默认走固定出口，专用下载可临时切换"),
        ("global", "全局模式", "全部流量统一经由当前选定代理节点发出"),
        ("direct", "直连模式", "暂停分流，所有网站直接走本地宽带")
    ]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(modes.enumerated()), id: \.element.key) { idx, m in
                let sel = vm.settings.mode.caseInsensitiveCompare(m.key) == .orderedSame
                Button {
                    vm.setProxyMode(m.key)
                    vm.activeSheet = nil
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(sel ? CCTheme.iosBlue : theme.textPrimary)
                            Text(m.desc)
                                .font(.system(size: 10.8))
                                .foregroundColor(theme.textSub)
                        }
                        Spacer()
                        if sel {
                            Text("✓").font(.system(size: 15, weight: .bold)).foregroundColor(CCTheme.iosBlue)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(sel ? CCTheme.iosBlue.opacity(0.1) : Color.clear)
                }
                .buttonStyle(.plain)
                if idx < modes.count - 1 { Divider().background(theme.divider).padding(.leading, 14) }
            }
        }
        .background(theme.card)
        .cornerRadius(16)
    }
}

// MARK: - 4. Dual-Channel Subscription Sheet

private struct SubscriptionSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var primaryUrl: String = ""
    @State private var aiUrl: String = ""
    @State private var feedback: String = ""
    @State private var isErr: Bool = false
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("下载代理通道订阅（专用文件下载）")
                    .font(.system(size: 11.2, weight: .semibold)).foregroundColor(theme.textSub)
                TextEditor(text: $primaryUrl)
                    .font(.system(size: 11.5))
                    .frame(height: 52)
                    .padding(4)
                    .background(theme.bg)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.divider, lineWidth: 1))
                    .cornerRadius(8)

                Text("AI 代理通道订阅（AI 工具与纯净落地专属）")
                    .font(.system(size: 11.2, weight: .semibold)).foregroundColor(theme.textSub)
                    .padding(.top, 4)
                TextEditor(text: $aiUrl)
                    .font(.system(size: 11.5))
                    .frame(height: 52)
                    .padding(4)
                    .background(theme.bg)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.divider, lineWidth: 1))
                    .cornerRadius(8)

                Text("只有 1 条订阅？留空第二栏即可自动复用双通道，AI 与下载可分别锁定不同节点，并自动关闭链式代理防自环。")
                    .font(.system(size: 10.6))
                    .foregroundColor(theme.textSub)
                    .padding(.top, 2)

                if !feedback.isEmpty {
                    Text(feedback)
                        .font(.system(size: 11.2, weight: .medium))
                        .foregroundColor(isErr ? CCTheme.rose : CCTheme.emerald)
                        .padding(.top, 4)
                }

                HStack(spacing: 8) {
                    Button {
                        vm.importSubscriptions(primaryUrl: primaryUrl, aiUrl: aiUrl) { ok, msg in
                            isErr = !ok
                            feedback = msg
                            if ok { vm.showToast(msg) }
                        }
                    } label: {
                        Text(vm.isImportingSub ? "同步中..." : "同步双订阅")
                            .font(.system(size: 12.2, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(CCTheme.iosBlue)
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isImportingSub)

                    Button {
                        let panel = NSOpenPanel()
                        panel.allowsMultipleSelection = false
                        panel.canChooseDirectories = false
                        if panel.runModal() == .OK, let url = panel.url {
                            primaryUrl = url.path
                            vm.importSubscriptions(primaryUrl: primaryUrl, aiUrl: aiUrl) { ok, msg in
                                isErr = !ok
                                feedback = msg
                                if ok { vm.showToast(msg) }
                            }
                        }
                    } label: {
                        Text("导入本地 YAML")
                            .font(.system(size: 12.2, weight: .semibold))
                            .foregroundColor(theme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(theme.bg)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.divider, lineWidth: 1))
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)
            }
            .padding(14)
            .background(theme.card)
            .cornerRadius(16)
        }
        .onAppear {
            primaryUrl = vm.settings.subscriptionUrl
            aiUrl = vm.settings.googleLandingSubUrl
        }
    }
}

// MARK: - 5. Pipeline Fix Sheet

private struct PipelineFixSheetBody: View {
    @ObservedObject var vm: AppViewModel
    let stage: Int
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        let h = vm.pipeline
        let isOk = stage == 1 ? h.appToCoreOk : h.coreToProxyOk
        let title = stage == 1
            ? (isOk ? "应用 → 核心：连接正常" : (h.appToCoreIssueTitle.isEmpty ? "应用到核心连接异常" : h.appToCoreIssueTitle))
            : (isOk ? "核心 → 代理：链路正常" : (h.coreToProxyIssueTitle.isEmpty ? "核心到代理连接异常" : h.coreToProxyIssueTitle))
        let detail = stage == 1
            ? (isOk ? "CareyClash 已稳定连接到本地 Mihomo 核心，端口与 TUN 虚拟网卡工作正常，无其他 VPN 冲突。" : h.appToCoreIssueDetail)
            : (isOk ? "本地核心已通过当前节点稳定连通外网，AI 通道与下载通道正常运行。" : h.coreToProxyIssueDetail)
        let action = stage == 1 ? h.appToCoreFixAction : h.coreToProxyFixAction

        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("\(isOk ? "✅" : "⚠️") \(title)")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(isOk ? CCTheme.emerald : CCTheme.rose)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(theme.textSub)
                    .lineSpacing(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(theme.card)
            .cornerRadius(14)

            HStack {
                Spacer()
                if !isOk {
                    Button {
                        vm.activeSheet = nil
                        vm.executePipelineFix(action)
                    } label: {
                        Text(action == "install_daemon" ? "安装守护服务" : "一键修复")
                            .font(.system(size: 12.2, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(CCTheme.iosBlue)
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
                Button { vm.activeSheet = nil } label: {
                    Text("关闭")
                        .font(.system(size: 12.2, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(theme.divider)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 6. Wi-Fi On-Demand Sheet

private struct WifiOnDemandSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var ssidInput = ""
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SettingSquircleIcon(text: "📶", color: Color(red: 56/255, green: 189/255, blue: 248/255))
                Text("信任 Wi-Fi 自动直连（离网恢复）")
                    .font(.system(size: 12.2))
                    .foregroundColor(theme.textPrimary)
                Spacer()
                IOSToggle(isOn: Binding(
                    get: { vm.settings.onDemandWifiDirect },
                    set: { v in vm.settings.onDemandWifiDirect = v; vm.saveSettings() }
                ))
            }
            .padding(13)
            Divider().background(theme.divider)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(vm.currentWifiSsid.isEmpty ? "当前 Wi-Fi：未连接（有线网）" : "当前 Wi-Fi：\(vm.currentWifiSsid)")
                        .font(.system(size: 11.5)).foregroundColor(theme.textSub)
                    Spacer()
                    Button("信任当前 Wi-Fi") {
                        vm.trustCurrentWifi()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            ssidInput = vm.settings.trustedWifiSsids
                        }
                    }
                    .controlSize(.small)
                }

                HStack(spacing: 8) {
                    TextField("如 HomeWiFi,Office5G", text: $ssidInput)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Button("保存") {
                        vm.settings.trustedWifiSsids = ssidInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        vm.saveSettings()
                        vm.showToast("已保存信任 Wi-Fi 列表")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(13)
        }
        .background(theme.card)
        .cornerRadius(15)
        .onAppear { ssidInput = vm.settings.trustedWifiSsids }
    }
}

// MARK: - 7. Quick Rules, Recent Domains & Weekly Habit Suggestions Sheet

private struct QuickRulesSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var ruleCmd = ""
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    TextField("直连 baidu.com / AI落地 cursor.sh", text: $ruleCmd)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    Button("执行") {
                        let c = ruleCmd
                        vm.executeRuleCommand(c) { ok, msg in
                            if ok { ruleCmd = "" }
                            vm.showToast(msg, isError: !ok)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                Text("指令：「直连 域名」「AI落地 域名」「机场 域名」「屏蔽 域名」")
                    .font(.system(size: 10.5)).foregroundColor(theme.textSub)

                Button { vm.loadRecentDomains() } label: {
                    Text("刷新最近访问域名（点选一键分流）")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(theme.bg)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)

                if vm.recentDomains.isEmpty {
                    Text("暂无最近访问记录，浏览网页后点击刷新即可。")
                        .font(.system(size: 11)).foregroundColor(theme.textSub)
                } else {
                    ForEach(vm.recentDomains) { item in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.host).font(.system(size: 11.5, weight: .semibold)).foregroundColor(theme.textPrimary).lineLimit(1)
                                Text("当前：\(item.route)").font(.system(size: 10)).foregroundColor(theme.textSub)
                            }
                            Spacer()
                            quickBtn("直连", col: CCTheme.emerald) { apply("直连 \(item.host)") }
                            quickBtn("AI落地", col: CCTheme.iosBlue) { apply("AI落地 \(item.host)") }
                            quickBtn("机场", col: CCTheme.amber) { apply("机场 \(item.host)") }
                        }
                        .padding(8)
                        .background(theme.bg)
                        .cornerRadius(9)
                    }
                }

                Button { vm.loadRuleSuggestions() } label: {
                    Text("查看 / 生成每周习惯规则建议")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(theme.bg)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)

                ForEach(vm.ruleSuggestions) { sug in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sug.ruleLine).font(.system(size: 11.2, weight: .semibold)).foregroundColor(theme.textPrimary)
                            Text(sug.reason).font(.system(size: 10.2)).foregroundColor(theme.textSub)
                        }
                        Spacer()
                        Button("应用") { apply(sug.ruleLine) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.mini)
                    }
                    .padding(8)
                    .background(theme.bg)
                    .cornerRadius(9)
                }
            }
            .padding(12)
            .background(theme.card)
            .cornerRadius(15)
        }
    }

    private func apply(_ cmd: String) {
        vm.executeRuleCommand(cmd) { ok, msg in
            vm.showToast(msg, isError: !ok)
            if ok { vm.loadRuleSuggestions() }
        }
    }

    private func quickBtn(_ title: String, col: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(col)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(col.opacity(0.15))
                .cornerRadius(6)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 8. Language Picker Sheet (32 Languages)

private struct LanguageSheetBody: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(I18n.allLanguages.enumerated()), id: \.element.id) { idx, lang in
                let sel = vm.settings.language.caseInsensitiveCompare(lang.code) == .orderedSame
                Button {
                    vm.settings.language = lang.code
                    vm.saveSettings()
                    vm.activeSheet = nil
                } label: {
                    HStack {
                        Text("\(lang.nativeName)  (\(lang.chineseName))")
                            .font(.system(size: 12.2))
                            .foregroundColor(sel ? CCTheme.iosBlue : theme.textPrimary)
                        Spacer()
                        if sel { Text("✓").font(.system(size: 14, weight: .bold)).foregroundColor(CCTheme.iosBlue) }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .background(sel ? CCTheme.iosBlue.opacity(0.1) : Color.clear)
                }
                .buttonStyle(.plain)
                if idx < I18n.allLanguages.count - 1 { Divider().background(theme.divider).padding(.leading, 14) }
            }
        }
        .background(theme.card)
        .cornerRadius(15)
    }
}

// MARK: - 9. Node Region Priority Reorder Sheet

private struct NodePrioritySheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var list: [String] = []
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    private let names: [String: String] = [
        "JP": "🇯🇵 日本 (JP)", "SG": "🇸🇬 新加坡 (SG)", "US": "🇺🇸 美国 (US)",
        "TW": "🇹🇼 台湾 (TW)", "GB": "🇬🇧 英国 (GB)", "DE": "🇩🇪 德国 (DE)", "KR": "🇰🇷 韩国 (KR)"
    ]

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.offset) { idx, code in
                    HStack {
                        Text("\(idx + 1). \(names[code] ?? code)")
                            .font(.system(size: 12.5))
                            .foregroundColor(theme.textPrimary)
                        Spacer()
                        HStack(spacing: 4) {
                            Button("↑") {
                                if idx > 0 { list.swapAt(idx, idx - 1) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button("↓") {
                                if idx < list.count - 1 { list.swapAt(idx, idx + 1) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    if idx < list.count - 1 { Divider().background(theme.divider).padding(.leading, 14) }
                }
            }
            .background(theme.card)
            .cornerRadius(15)

            Button {
                vm.settings.nodePriorityOrder = list.joined(separator: ",")
                vm.saveSettings()
                vm.showToast("已保存节点地区排序优先级")
                vm.activeSheet = nil
            } label: {
                Text("保存排序优先级")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(CCTheme.iosBlue)
                    .cornerRadius(12)
            }
            .buttonStyle(.plain)
        }
        .onAppear {
            var parsed = vm.settings.nodePriorityOrder
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
                .filter { !$0.isEmpty }
            if parsed.isEmpty { parsed = ["JP", "SG", "US", "TW", "GB", "DE", "KR"] }
            list = parsed
        }
    }
}

// MARK: - 10. Backup & Restore Sheet

private struct BackupRestoreSheetBody: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(spacing: 10) {
            Text("一键导出将保存你的全部订阅配置、自定义分流规则、节点排序偏好与 10 日历史测速数据；支持直接导入 Windows 版导出的 .careybackup 备份包！")
                .font(.system(size: 11.8))
                .foregroundColor(theme.textSub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)

            Button { vm.exportBackup() } label: {
                Text("一键导出配置备份 (.careybackup)")
                    .font(.system(size: 12.8, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(CCTheme.iosBlue)
                    .cornerRadius(13)
            }
            .buttonStyle(.plain)

            Button {
                if vm.importBackup() { vm.activeSheet = nil }
            } label: {
                Text("一键还原配置备份（支持 Win/Mac 互通）")
                    .font(.system(size: 12.8, weight: .semibold))
                    .foregroundColor(theme.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(theme.card)
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(theme.divider, lineWidth: 1))
                    .cornerRadius(13)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 11. Disclaimer Sheet

private struct DisclaimerSheetBody: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CareyClash-Mac \(vm.settings.versionLabel)")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(theme.textPrimary)
            Text("1. 本软件为基于 Mihomo (Clash Meta) 内核打造的轻量级 macOS 双通道代理配置与分流管理工具，不包含也不提供任何网络节点服务。")
            Text("2. 本软件仅限用于合法的个人科研学习、跨境办公加速与网络稳定性测试。使用过程中请严格遵守所在国家或地区的法律法规，以及第三方平台的服务条款。")
            Text("3. 本软件按「现状」提供，作者不对任何因用户违规使用、第三方订阅失效或账号风控造成的损失承担责任。")
        }
        .font(.system(size: 11.8))
        .foregroundColor(theme.textPrimary)
        .lineSpacing(3)
        .padding(14)
        .background(theme.card)
        .cornerRadius(15)
    }
}
