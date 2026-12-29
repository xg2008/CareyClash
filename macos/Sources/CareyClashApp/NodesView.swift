import SwiftUI
import CareyClashShared

struct NodesView: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    @State private var showingDefaults = false
    private var isAi: Bool { vm.nodeSubTab == 0 }
    private var defaultName: String { isAi ? vm.settings.defaultAiNode : vm.settings.defaultDownloadNode }
    private var choices: [ProxyNodeInfo] { vm.defaultCandidates(ai: isAi) }

    private var defaultBar: some View {
        HStack {
            Text("\(isAi ? "默认 AI 节点" : "默认下载节点")：\(defaultName.isEmpty ? "未指定" : defaultName)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.textPrimary)
                .lineLimit(1).truncationMode(.middle).help(defaultName)
            Spacer(minLength: 4)
            Button("切换默认节点") { showingDefaults = true }
                .controlSize(.small).fixedSize()
                .disabled(choices.isEmpty || vm.switchingNode)
                .popover(isPresented: $showingDefaults) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(isAi ? "选择默认 AI 节点" : "选择默认下载节点").font(.headline)
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(choices) { node in
                                    nodeRow(node: node, selected: node.name == defaultName,
                                            accent: isAi ? theme.aiAccent : CCTheme.iosBlue,
                                            tagPrefix: nil, subText: "", showDivider: true) {
                                        let ai = isAi
                                        showingDefaults = false
                                        DispatchQueue.main.async {
                                            vm.confirmDefaultNode(node.name, ai: ai)
                                        }
                                    }
                                    .help(node.name)
                                }
                            }
                        }
                        .frame(width: 330, height: min(320, CGFloat(choices.count) * 47))
                        Button("取消") { showingDefaults = false }.keyboardShortcut(.cancelAction)
                    }
                    .padding(12)
                    .background(theme.card)
                }
        }
        .padding(.horizontal, 4)
    }

    var body: some View {
        VStack(spacing: 10) {
            // Header
            HStack {
                Text(I18n.t(vm.settings.language, "tab_nodes", fallbackZh: "节点"))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(theme.textPrimary)
                Spacer()
                Button {
                    vm.activeSheet = .subscription
                } label: {
                    Text(I18n.t(vm.settings.language, "btn_add_sub", fallbackZh: "增加订阅"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(vm.isDark ? Color(red: 48/255, green: 48/255, blue: 58/255) : Color(red: 230/255, green: 236/255, blue: 246/255))
                        .cornerRadius(12)
                }
                .buttonStyle(.plain)

                Button {
                    vm.runDelayTestAll()
                } label: {
                    Text(vm.isTestingAll ? "测速中..." : I18n.t(vm.settings.language, "btn_test_all", fallbackZh: "全部测速"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(CCTheme.iosBlue)
                        .cornerRadius(12)
                }
                .buttonStyle(.plain)
                .disabled(vm.isTestingAll)
            }

            // Segmented Control: AI代理通道 | 下载代理通道
            HStack(spacing: 3) {
                segButton(title: "AI代理通道", active: vm.nodeSubTab == 0) { vm.nodeSubTab = 0 }
                segButton(title: "下载代理通道", active: vm.nodeSubTab == 1) { vm.nodeSubTab = 1 }
            }
            .padding(3)
            .background(theme.segTrack)
            .cornerRadius(13)

            defaultBar

            // Node List Scroll
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if vm.nodeSubTab == 0 {
                        aiNodesContent
                    } else {
                        downloadNodesContent
                    }
                }
                .padding(.bottom, 14)
            }
        }
        .padding(.horizontal, 18)
    }

    private func segButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.2, weight: active ? .bold : .semibold))
                .foregroundColor(active ? CCTheme.iosBlue : theme.textSub)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(active ? theme.card : Color.clear)
                .cornerRadius(10)
                .shadow(color: active ? Color.black.opacity(0.06) : .clear, radius: 4, y: 1)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 0: AI Channel Nodes

    @ViewBuilder
    private var aiNodesContent: some View {
        let histDb = NodeHistoryStore.load()
        let isSingleReuse = ConfigBuilder.isSingleSubscriptionReuseMode(vm.settings)
        let realAiNodes = choices

        VStack(spacing: 0) {
            // Top hint strip
            Text(isSingleReuse
                 ? "单订阅双通道复用模式 · 已自动关闭链式防自环，可独立锁定 AI 节点"
                 : "点击节点临时切换，使用上方「切换默认节点」保存偏好")
                .font(.system(size: 10.6, weight: .semibold))
                .foregroundColor(vm.isDark ? Color(red: 199/255, green: 210/255, blue: 254/255) : Color(red: 67/255, green: 56/255, blue: 202/255))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(vm.isDark ? CCTheme.indigo.opacity(0.2) : Color(red: 238/255, green: 242/255, blue: 255/255))

            if realAiNodes.isEmpty {
                VStack(spacing: 8) {
                    Text("尚未加载 AI 代理通道节点")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                    Text("请点击右上角「增加订阅」粘贴双通道订阅，或直接粘贴 1 条订阅自动开启单订阅双通道复用。")
                        .font(.system(size: 11))
                        .foregroundColor(theme.textSub)
                        .multilineTextAlignment(.center)
                    Button {
                        vm.activeSheet = .subscription
                    } label: {
                        Text("配置双通道订阅")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(CCTheme.iosBlue)
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
                .padding(20)
            } else {
                ForEach(Array(realAiNodes.enumerated()), id: \.element.id) { idx, n in
                    let roleTag = isSingleReuse ? "AI复用" : "AI通道"
                    let st = NodeHistoryStore.getTenDayStats(histDb, nodeName: n.name)
                    nodeRow(
                        node: n,
                        selected: n.name == vm.currentAiNode,
                        accent: theme.aiAccent,
                        tagPrefix: roleTag,
                        subText: st.label,
                        showDivider: idx < realAiNodes.count - 1
                    ) {
                        vm.selectAiNode(n.name)
                    }
                }
            }
        }
        .background(theme.card)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(CCTheme.indigo.opacity(0.32), lineWidth: 1))
        .cornerRadius(16)

        // Routing hint card
        VStack(alignment: .leading, spacing: 4) {
            Text(isSingleReuse
                 ? "链路模式：单订阅自动复用双通道（已自动关闭链式代理防自环）"
                 : (vm.settings.enableAiChainRelay
                    ? (vm.settings.enableHighAvailRelay
                       ? "链路模式：CareyRelay 自动高可用中转 → AI 静态落地（中转无缝切·IP 永不变）"
                       : "链路模式：下载通道中转 → AI 代理通道落地")
                    : "链路模式：直连 AI 代理通道"))
                .font(.system(size: 11.8, weight: .semibold))
                .foregroundColor(theme.textPrimary)
            Text(isSingleReuse
                 ? "Claude、Google、Gemini、Antigravity、ChatGPT、Codex 等 AI 站点及 Cloudflare 人机验证走此处锁定节点；YouTube 与大流量下载走下载通道。"
                 : "Claude 全家桶、Cloudflare 人机验证、Stripe 支付与 Gemini/Codex 自动走纯净 AI 通道；YouTube 与大文件下载自动分流到下载通道。")
                .font(.system(size: 10.8))
                .foregroundColor(theme.textSub)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.card)
        .cornerRadius(16)
        .padding(.top, 10)
    }

    // MARK: - Tab 1: Download Channel Nodes

    @ViewBuilder
    private var downloadNodesContent: some View {
        let histDb = NodeHistoryStore.load()
        let defaultTw = vm.settings.defaultDownloadNode
        let top5 = !vm.pinnedTop5.isEmpty
            ? vm.pinnedTop5
            : NodeScorer.buildTop5FromNodes(vm.nodes, excludeDefaultTaiwanNode: defaultTw, priorityOrder: vm.settings.nodePriorityOrder)

        if !top5.isEmpty {
            GroupSectionHeader(title: "★ 备选推荐 Top 5（自定义地区排序 · 10日加权）", theme: theme)
            VStack(spacing: 0) {
                ForEach(Array(top5.enumerated()), id: \.element.id) { idx, r in
                    let st = NodeHistoryStore.getTenDayStats(histDb, nodeName: r.name)
                    let sub = st.label.isEmpty ? r.reliabilityText : st.label
                    nodeRow(
                        node: ProxyNodeInfo(name: r.name, delay: r.delay),
                        selected: r.name == vm.currentNode,
                        accent: CCTheme.iosBlue,
                        tagPrefix: r.tag,
                        subText: sub,
                        showDivider: idx < top5.count - 1
                    ) {
                        vm.selectNode(r.name)
                    }
                }
            }
            .background(theme.card)
            .cornerRadius(16)
        }

        GroupSectionHeader(title: "全部下载代理通道节点", theme: theme)
        let remaining = choices
        VStack(spacing: 0) {
            if remaining.isEmpty {
                Text("暂无节点。请点击右上角「增加订阅」导入订阅链接或本地 YAML。")
                    .font(.system(size: 12))
                    .foregroundColor(theme.textSub)
                    .multilineTextAlignment(.center)
                    .padding(24)
            } else {
                ForEach(Array(remaining.enumerated()), id: \.element.id) { idx, n in
                    let st = NodeHistoryStore.getTenDayStats(histDb, nodeName: n.name)
                    nodeRow(
                        node: n,
                        selected: n.name == vm.currentNode,
                        accent: CCTheme.iosBlue,
                        tagPrefix: nil,
                        subText: st.label,
                        showDivider: idx < remaining.count - 1
                    ) {
                        vm.selectNode(n.name)
                    }
                }
            }
        }
        .background(theme.card)
        .cornerRadius(16)
    }

    private func nodeRow(
        node: ProxyNodeInfo,
        selected: Bool,
        accent: Color,
        tagPrefix: String?,
        subText: String,
        showDivider: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(selected ? "✓" : "")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(accent)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        let title = tagPrefix != nil ? "[\(tagPrefix!)] \(node.name)" : node.name
                        Text(title)
                            .font(.system(size: 12.2, weight: selected ? .semibold : .regular))
                            .foregroundColor(selected ? accent : theme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if !subText.isEmpty {
                            Text(subText)
                                .font(.system(size: 10))
                                .foregroundColor(subText.contains("降权") ? CCTheme.rose : theme.textSub)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if node.name == defaultName {
                        Text("★ 默认")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(CCTheme.emerald)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(CCTheme.emerald.opacity(0.13))
                            .cornerRadius(6).fixedSize()
                    }

                    let delayStr = node.delay > 0 ? "\(node.delay) ms" : (node.delay == 0 ? "超时" : "--")
                    let delayCol: Color = node.delay > 0
                        ? (node.delay < 150 ? CCTheme.emerald : (node.delay < 350 ? CCTheme.amber : CCTheme.rose))
                        : (node.delay == 0 ? CCTheme.rose : theme.textSub)
                    Text(delayStr)
                        .font(.system(size: 10.8, weight: .semibold))
                        .foregroundColor(delayCol)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(delayCol.opacity(0.12))
                        .cornerRadius(7)
                }
                .padding(.horizontal, 12)
                .frame(height: subText.isEmpty ? 45 : 51)
                .background(selected ? accent.opacity(vm.isDark ? 0.16 : 0.08) : Color.clear)

                if showDivider {
                    Divider().background(theme.divider).padding(.leading, 36)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
