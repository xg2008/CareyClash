import SwiftUI
import CareyClashShared

struct HomeView: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    private var conflict: Bool { vm.pipeline.competingProxyDetected }
    private var busy: Bool { vm.isBusy || vm.status.healthState == "healing" }
    private var connected: Bool { vm.status.coreRunning && !conflict && vm.pipeline.appToCoreOk }

    private var orbStateLabel: String {
        if vm.isBusy { return vm.status.coreRunning ? "处理中..." : "连接中..." }
        if vm.status.coreRunning && conflict { return "失效中" }
        if vm.status.coreRunning {
            if vm.status.wifiBypassActive { return "信任直连" }
            if vm.status.healthState == "healing" { return "巡检中" }
            if !vm.pipeline.coreToProxyOk { return "链路异常" }
            if vm.status.isUnstable { return "波动" }
            return I18n.t(vm.settings.language, "connected", fallbackZh: "已连接")
        }
        return I18n.t(vm.settings.language, "disconnected", fallbackZh: "未连接")
    }

    private var heroNodeText: String {
        if vm.status.coreRunning && conflict {
            let who = vm.pipeline.competingProxyName.isEmpty ? "其他代理" : vm.pipeline.competingProxyName
            return "被 \(who) 顶掉 · 点击接管"
        }
        if vm.status.coreRunning {
            if !vm.currentAiNode.isEmpty { return "AI: \(vm.currentAiNode)" }
            return vm.currentNode.isEmpty ? "已连接节点" : vm.currentNode
        }
        return FileManager.default.isExecutableFile(atPath: AppPaths.coreBinPath) ? "点击按钮一键稳连" : "缺少 Mihomo 内核"
    }

    private var skylineRegion: SkylineRegion {
        let hero = !vm.currentAiNode.isEmpty ? vm.currentAiNode : vm.currentNode
        return SkylineRegion.classify(nodeName: hero, connected: vm.status.coreRunning)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("CareyClash")
                    .font(.system(size: 25, weight: .bold))
                    .foregroundColor(theme.textPrimary)
                Spacer()
                if vm.settings.showCitySkyline {
                    Text(skylineRegion.cityLabelZh)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(theme.textSub)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.card.opacity(0.85))
                        .cornerRadius(9)
                }
            }
            .padding(.leading, 2)
            .padding(.bottom, 2)

            Spacer(minLength: 4)

            // Power Orb + Landmark City Skyline Backdrop
            ZStack {
                if vm.settings.showCitySkyline {
                    CitySkylineView(
                        region: skylineRegion,
                        isDark: vm.isDark,
                        isGlass: vm.settings.themeMode == "glass"
                    )
                    .frame(height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .allowsHitTesting(false)
                }

                Button { vm.onPowerClicked() } label: {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [orbHaloColor.opacity(connected ? 0.34 : 0.18), orbHaloColor.opacity(0)],
                                center: .center,
                                startRadius: 20,
                                endRadius: 65
                            )
                        )
                        .frame(width: 128, height: 128)

                    Circle()
                        .fill(orbSphereGradient)
                        .frame(width: 94, height: 94)
                        .overlay(
                            Circle()
                                .stroke(orbBorderColor, lineWidth: 1.5)
                        )
                        .shadow(color: Color.black.opacity(vm.isDark ? 0.35 : 0.12), radius: 12, y: 5)

                    VStack(spacing: 5) {
                        Image(systemName: conflict ? "exclamationmark.triangle" : "power")
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundColor(orbIconColor)
                        Text(orbStateLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(orbIconColor)
                    }
                }
            }
            .buttonStyle(.plain)
            }

            Text(heroNodeText)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundColor(theme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.top, 2)
                .padding(.bottom, 6)

            // Multi-VPN Conflict Amber Bar
            if conflict {
                Button { vm.triggerCoreTakeover() } label: {
                    HStack(spacing: 7) {
                        Circle().fill(CCTheme.amber).frame(width: 9, height: 9)
                        Text("\(vm.pipeline.competingProxyName.isEmpty ? "另一个代理进程" : vm.pipeline.competingProxyName) 已打开，CareyClash 失效中")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(vm.isDark ? Color(red: 253/255, green: 224/255, blue: 71/255) : Color(red: 180/255, green: 83/255, blue: 9/255))
                            .lineLimit(1)
                        Spacer()
                        Text("重启核心")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(CCTheme.amber)
                            .cornerRadius(8)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(vm.isDark ? CCTheme.amber.opacity(0.24) : Color(red: 255/255, green: 251/255, blue: 235/255))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(CCTheme.amber.opacity(0.55), lineWidth: 1))
                    .cornerRadius(12)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 6)
            }

            if let message = vm.status.downloadRecovery, !message.isEmpty {
                HStack {
                    Text(message).lineLimit(1).truncationMode(.middle).help(message)
                    Button("立即尝试切回") {
                        let settings = vm.settings, client = vm.client
                        DispatchQueue.global().async { client.retryDownload(settings) }
                    }
                }.font(.system(size: 11)).padding(6).background(CCTheme.amber.opacity(0.25)).cornerRadius(9)
            }
            // AI IP Drift Circuit-Breaker Alert Banner (v1.02 Zero-Leak Protection)
            if vm.status.aiIpDriftDetected {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("🛑 AI 出口 IP 漂移 · 已自动熔断保护 Claude")
                            .font(.system(size: 11.2, weight: .bold))
                            .foregroundColor(.white)
                        Spacer()
                    }
                    Text(vm.status.aiIpDriftMessage)
                        .font(.system(size: 10.2))
                        .foregroundColor(.white.opacity(0.92))
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        Button { vm.resetAiIpDrift(updateLockedIp: false) } label: {
                            Text("切回原节点重试")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(CCTheme.rose)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Color.white).cornerRadius(7)
                        }.buttonStyle(.plain)
                        Button { vm.resetAiIpDrift(updateLockedIp: true) } label: {
                            Text("信任新 IP 并恢复")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Color.white.opacity(0.22)).cornerRadius(7)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(10)
                .background(CCTheme.rose)
                .cornerRadius(12)
                .padding(.bottom, 6)
            }

            // Dual-Channel Expanded Cards (AI + Download)
            channelCard(
                roleLabel: "AI节点",
                subBadge: vm.status.killSwitchActive ? "AI通道 · pf锁" : "AI代理通道",
                accent: theme.aiAccent,
                nodeName: vm.status.coreRunning ? (vm.currentAiNode.isEmpty ? "未同步" : vm.currentAiNode) : "未连接",
                ipText: "IP：\(vm.aiIp)",
                delayMs: vm.aiDelayMs,
                fastThreshold: 250,
                showIpLock: true,
                ipLocked: vm.settings.aiIpGuardEnabled && !vm.settings.lockedAiExitIp.isEmpty,
                onToggleIpLock: { vm.toggleAiIpGuardLock() }
            ) {
                vm.activeTab = 1
                vm.nodeSubTab = 0
            }
            .padding(.bottom, 6)

            channelCard(
                roleLabel: "下载节点",
                subBadge: "下载代理通道",
                accent: theme.dlAccent,
                nodeName: vm.status.coreRunning ? (vm.currentNode.isEmpty ? "首选节点" : vm.currentNode) : "未连接",
                ipText: "IP：\(vm.dlIp)",
                delayMs: vm.dlDelayMs,
                fastThreshold: 200,
                showIpLock: false,
                ipLocked: false,
                onToggleIpLock: nil
            ) {
                vm.activeTab = 1
                vm.nodeSubTab = 1
            }
            .padding(.bottom, 8)

            // 3-Stage Pipeline Bar: 应用 -> 核心 -> 代理
            HStack(spacing: 0) {
                pipelinePill(icon: "💻", label: "应用", ok: vm.pipeline.appToCoreOk) {
                    vm.activeSheet = .pipelineFix(1)
                }
                pipelineConnector(ok: vm.pipeline.appToCoreOk) {
                    vm.activeSheet = .pipelineFix(1)
                }
                pipelinePill(icon: "⚙️", label: "核心", ok: vm.pipeline.appToCoreOk) {
                    vm.activeSheet = .pipelineFix(1)
                }
                pipelineConnector(ok: vm.pipeline.coreToProxyOk) {
                    vm.activeSheet = .pipelineFix(2)
                }
                pipelinePill(icon: "🌐", label: "代理", ok: vm.pipeline.coreToProxyOk) {
                    vm.activeSheet = .pipelineFix(2)
                }
            }
            .padding(.bottom, 10)

            Spacer(minLength: 4)

            // Bottom 3 Bento Cards: 统计 / 规则 / 代理
            HStack(spacing: 10) {
                bentoCard(
                    icon: "📊",
                    accent: CCTheme.iosBlue,
                    title: I18n.t(vm.settings.language, "card_stats", fallbackZh: "统计"),
                    value: vm.totalProxyTrafficStr,
                    valueColor: theme.textSub
                ) {
                    vm.activeSheet = .stats
                }

                bentoCard(
                    icon: "📋",
                    accent: CCTheme.indigo,
                    title: I18n.t(vm.settings.language, "card_rules", fallbackZh: "规则"),
                    value: I18n.t(vm.settings.language, "card_rules_sub", fallbackZh: "可视化分流"),
                    valueColor: theme.textSub
                ) {
                    vm.activeSheet = .rules
                }

                bentoCard(
                    icon: "⚡",
                    accent: CCTheme.emerald,
                    title: I18n.t(vm.settings.language, "card_proxy", fallbackZh: "代理"),
                    value: vm.status.wifiBypassActive ? "直连(Wi-Fi)" : vm.formatModeName(vm.settings.mode),
                    valueColor: vm.isDark ? CCTheme.emerald : CCTheme.teal
                ) {
                    vm.activeSheet = .proxyMode
                }
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 18)
    }

    private var orbHaloColor: Color {
        if busy || conflict { return CCTheme.amber }
        if connected { return Color(red: 56/255, green: 189/255, blue: 248/255) }
        return Color(red: 148/255, green: 163/255, blue: 184/255)
    }

    private var orbIconColor: Color {
        if busy || conflict { return vm.isDark ? Color(red: 251/255, green: 191/255, blue: 36/255) : CCTheme.amber }
        if connected { return vm.isDark ? Color(red: 52/255, green: 211/255, blue: 153/255) : CCTheme.teal }
        return vm.isDark ? Color(red: 203/255, green: 213/255, blue: 225/255) : theme.textSub
    }

    private var orbBorderColor: Color {
        if vm.isDark {
            if busy || conflict { return Color(red: 251/255, green: 191/255, blue: 36/255).opacity(0.45) }
            if connected { return Color(red: 52/255, green: 211/255, blue: 153/255).opacity(0.45) }
            return Color.white.opacity(0.22)
        }
        return Color.white.opacity(0.82)
    }

    private var orbSphereGradient: LinearGradient {
        if vm.isDark {
            if busy || conflict {
                return LinearGradient(colors: [Color(red: 56/255, green: 40/255, blue: 16/255), Color(red: 40/255, green: 28/255, blue: 12/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if connected {
                return LinearGradient(colors: [Color(red: 22/255, green: 52/255, blue: 48/255), Color(red: 18/255, green: 38/255, blue: 56/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            return LinearGradient(colors: [Color(red: 46/255, green: 46/255, blue: 54/255), Color(red: 34/255, green: 34/255, blue: 40/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
        } else {
            if busy || conflict {
                return LinearGradient(colors: [Color(red: 255/255, green: 251/255, blue: 235/255), Color(red: 254/255, green: 243/255, blue: 199/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            if connected {
                return LinearGradient(colors: [Color(red: 236/255, green: 253/255, blue: 245/255), Color(red: 224/255, green: 242/255, blue: 254/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            return LinearGradient(colors: [Color.white, Color(red: 241/255, green: 245/255, blue: 249/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private func channelCard(
        roleLabel: String,
        subBadge: String,
        accent: Color,
        nodeName: String,
        ipText: String,
        delayMs: Int,
        fastThreshold: Int,
        showIpLock: Bool,
        ipLocked: Bool,
        onToggleIpLock: (() -> Void)?,
        onSwap: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(roleLabel)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accent.opacity(vm.isDark ? 0.2 : 0.1))
                    .cornerRadius(6)

                Text(nodeName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if showIpLock, let toggleLock = onToggleIpLock {
                    Button(action: toggleLock) {
                        Text(ipLocked ? "🔒" : "🔓")
                            .font(.system(size: 10.5))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .background((ipLocked ? CCTheme.emerald : theme.textSub).opacity(vm.isDark ? 0.22 : 0.12))
                            .cornerRadius(7)
                    }
                    .buttonStyle(.plain)
                    .help(ipLocked ? "已锁定纯净 AI 出口 IP（点击解锁）" : "点击锁定当前 AI 出口 IP，发生漂移自动熔断防封号")
                }

                Button(action: onSwap) {
                    Text(I18n.t(vm.settings.language, "btn_swap", fallbackZh: "更换"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accent.opacity(vm.isDark ? 0.18 : 0.1))
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Text("订阅·\(subBadge)")
                    .font(.system(size: 9.8))
                    .foregroundColor(theme.textSub)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(vm.isDark ? Color.white.opacity(0.08) : Color(red: 241/255, green: 245/255, blue: 249/255))
                    .cornerRadius(5)

                Text(ipText)
                    .font(.system(size: 10.8, design: .monospaced))
                    .foregroundColor(theme.textSub)
                    .lineLimit(1)

                Spacer(minLength: 4)

                let delayStr = delayMs > 0 ? "延迟 \(delayMs) ms" : "延迟 --"
                let delayCol: Color = delayMs > 0 ? (delayMs < fastThreshold ? CCTheme.emerald : CCTheme.amber) : theme.textSub
                Text(delayStr)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(delayCol)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(vm.isDark ? Color.white.opacity(0.07) : Color(red: 241/255, green: 245/255, blue: 249/255))
                    .cornerRadius(5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.card.opacity(0.95))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(accent.opacity(vm.isDark ? 0.24 : 0.15), lineWidth: 1))
        .cornerRadius(16)
        .shadow(color: Color.black.opacity(vm.isDark ? 0.22 : 0.045), radius: 8, y: 2)
    }

    private func pipelinePill(icon: String, label: String, ok: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(icon).font(.system(size: 12.5))
                Text(label)
                    .font(.system(size: 11.8, weight: .bold))
                    .foregroundColor(theme.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(theme.card)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(ok ? CCTheme.emerald.opacity(0.45) : (vm.status.coreRunning ? CCTheme.rose.opacity(0.55) : theme.divider), lineWidth: 1)
            )
            .cornerRadius(12)
            .shadow(color: Color.black.opacity(vm.isDark ? 0.18 : 0.04), radius: 5, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func pipelineConnector(ok: Bool, onFailClick: @escaping () -> Void) -> some View {
        ZStack {
            if ok {
                HStack(spacing: 0) {
                    Rectangle().fill(CCTheme.emerald).frame(height: 2).cornerRadius(1)
                    Text("▸").font(.system(size: 12, weight: .bold)).foregroundColor(CCTheme.emerald).offset(x: -2)
                }
                .padding(.horizontal, 2)
            } else {
                Button(action: onFailClick) {
                    ZStack {
                        Rectangle().fill(CCTheme.rose).frame(height: 2).cornerRadius(1)
                        Circle()
                            .fill(CCTheme.rose)
                            .frame(width: 19, height: 19)
                            .overlay(
                                Text("×")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .offset(y: -0.5)
                            )
                    }
                }
                .buttonStyle(.plain)
                .help("检测到连接异常，点击查看原因并一键修复")
            }
        }
        .frame(width: 38, height: 28)
    }

    private func bentoCard(icon: String, accent: Color, title: String, value: String, valueColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(accent.opacity(vm.isDark ? 0.22 : 0.12))
                        .frame(width: 36, height: 36)
                    Text(icon).font(.system(size: 16))
                }
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(theme.textPrimary)
                Text(value)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(valueColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .background(theme.card)
            .cornerRadius(18)
            .shadow(color: Color.black.opacity(vm.isDark ? 0.22 : 0.05), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
    }
}
