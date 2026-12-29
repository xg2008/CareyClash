import SwiftUI
import CareyClashShared

struct AuditView: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                HStack {
                    Text(vm.auditSubTab == 0 ? "节点质检" : "网络监测")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(theme.textPrimary)
                    Spacer()
                    if vm.auditSubTab == 0 {
                        Button { vm.runClaudeAuditAsync() } label: {
                            Text(vm.isAuditing ? "体检中..." : "重新质检")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(CCTheme.iosBlue)
                                .cornerRadius(13)
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isAuditing)
                    }
                }
                .padding(.bottom, 10)

                // Segmented Switcher: Claude 10-Point Audit | NetWatch Live Diagnostics
                HStack(spacing: 4) {
                    subTabBtn(index: 0, title: "🛡 零泄露质检", badge: 0)
                    subTabBtn(index: 1, title: "📡 网络监测 (NetWatch)", badge: vm.status.netwatchAnomalyCount)
                }
                .padding(3)
                .background(theme.segTrack)
                .cornerRadius(11)
                .padding(.bottom, 12)

                if vm.auditSubTab == 1 {
                    NetWatchView(vm: vm)
                } else {
                let r = vm.auditResult ?? ClaudeCheckResult()
                let ok1 = r.claudeReachable && r.regionAllowedForClaude
                let ok10 = r.killSwitchActive && r.privateRelayOffSafe
                let checks = [ok1, r.nodeLocked, r.tunOn, r.strictRouteOn, r.systemProxyOff, r.blockQuicOn, r.serviceRunning, r.browserDohSafe, r.ipv6DisabledSafe, ok10]
                let passed = checks.filter { $0 }.count
                let allOk = passed == 10

                // Top Summary Banner
                VStack(alignment: .leading, spacing: 5) {
                    Text(vm.auditResult == nil
                         ? "正在按 Claude 极严零泄露标准体检..."
                         : (allOk ? "完美通过 (\(passed)/10) · 极严零泄露就绪" : "发现 \(10 - passed) 项待优化 (\(passed)/10)"))
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundColor(allOk ? (vm.isDark ? Color(red: 52/255, green: 211/255, blue: 153/255) : CCTheme.teal)
                                         : (vm.isDark ? Color(red: 251/255, green: 191/255, blue: 36/255) : CCTheme.amber))
                    Text(vm.auditResult == nil
                         ? "每次开机与连接后自动质检，有问题可直接在下方拨动开关或一键修复"
                         : "出口 IP：\(r.exitIp) · 地区：\(r.exitRegion) · Claude 延迟：\(r.claudeLatencyMs > 0 ? "\(r.claudeLatencyMs)ms" : "--") · \(r.checkedAt)")
                        .font(.system(size: 11.2))
                        .foregroundColor(theme.textSub)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(bannerGradient(allOk: allOk))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke((allOk ? CCTheme.emerald : CCTheme.amber).opacity(0.35), lineWidth: 1))
                .cornerRadius(18)
                .padding(.bottom, 12)

                GroupSectionHeader(title: "Claude 极严防封号 · 10 项零泄露质检（行内可直接修复）", theme: theme)

                VStack(spacing: 0) {
                    // 1. Claude Reachability & Region
                    auditActionRow(
                        title: "Claude 官网与出口地区",
                        desc: ok1 ? "通过 (\(r.exitRegion) · \(r.claudeLatencyMs)ms)" : "异常 (\(r.exitRegion) 建议切换 AI 节点)",
                        ok: ok1,
                        btnText: "切节点",
                        divider: true
                    ) {
                        vm.activeTab = 1
                        vm.nodeSubTab = 0
                    }

                    // 2. Fixed Node Lock + AI Exit IP Guard
                    auditActionRow(
                        title: "固定节点 & AI 出口 IP 漂移锁",
                        desc: r.nodeLocked
                            ? "已锁节点 · \(r.aiIpGuardSummary)"
                            : "未锁定固定节点",
                        ok: r.nodeLocked && !vm.status.aiIpDriftDetected,
                        btnText: "去锁定",
                        divider: true
                    ) {
                        vm.activeTab = 1
                    }

                    // 3. TUN
                    auditToggleRow(title: "TUN 虚拟网卡（桌面端/CLI 全接管）", ok: r.tunOn, divider: true, binding: Binding(
                        get: { vm.settings.tunEnabled },
                        set: { v in
                            vm.settings.tunEnabled = v
                            vm.saveSettings(restartIfRunning: true)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { vm.runClaudeAuditAsync() }
                        }
                    ))

                    // 4. Strict Route
                    auditToggleRow(title: "严格路由防本地 IP 泄露", ok: r.strictRouteOn, divider: true, binding: Binding(
                        get: { vm.settings.strictRoute },
                        set: { v in
                            vm.settings.strictRoute = v
                            vm.saveSettings(restartIfRunning: true)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { vm.runClaudeAuditAsync() }
                        }
                    ))

                    // 5. macOS System Proxy Off
                    auditToggleRow(title: "关闭 macOS 系统代理（防与 TUN 冲突）", ok: r.systemProxyOff, divider: true, binding: Binding(
                        get: { vm.settings.disableSystemProxy && r.systemProxyOff },
                        set: { v in
                            vm.settings.disableSystemProxy = v
                            vm.saveSettings(restartIfRunning: false)
                            if v { vm.client.disableMacSystemProxy() }
                            vm.runClaudeAuditAsync()
                        }
                    ))

                    // 6. Block QUIC
                    auditToggleRow(title: "屏蔽 QUIC（防机场 UDP 断流）", ok: r.blockQuicOn, divider: true, binding: Binding(
                        get: { vm.settings.blockQuic },
                        set: { v in
                            vm.settings.blockQuic = v
                            vm.saveSettings(hotReloadIfRunning: true)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { vm.runClaudeAuditAsync() }
                        }
                    ))

                    // 7. LaunchDaemon Background Service
                    auditActionRow(
                        title: "macOS 后台防杀守护服务 (LaunchDaemon)",
                        desc: r.serviceRunning ? "运行中（开机优先启动 + TUN 权限就绪）" : "未安装（建议安装以获得强稳定性）",
                        ok: r.serviceRunning,
                        btnText: "一键安装",
                        divider: true
                    ) {
                        vm.installLaunchDaemon()
                    }

                    // 8. Browser DoH
                    auditActionRow(
                        title: "关闭浏览器安全 DNS（防绕过分流）",
                        desc: r.browserDohSummary,
                        ok: r.browserDohSafe,
                        btnText: "一键关闭",
                        divider: true
                    ) {
                        vm.disableAllBrowserDoh()
                    }

                    // 9. IPv6 Bypass Leak Prevention
                    auditActionRow(
                        title: "关闭网卡 IPv6（防 IPv6 旁路泄露）",
                        desc: r.ipv6Summary,
                        ok: r.ipv6DisabledSafe,
                        btnText: "一键关闭",
                        divider: true
                    ) {
                        vm.disableMacIpv6()
                    }

                    // 10. macOS pf Kernel Kill-Switch & iCloud Private Relay
                    auditActionRow(
                        title: "内核级 pf 断网锁 & Private Relay",
                        desc: r.killSwitchSummary,
                        ok: ok10,
                        btnText: r.killSwitchActive ? "已开启" : "开启断网锁",
                        divider: false
                    ) {
                        vm.setKillSwitchEnabled(true)
                    }
                }
                .background(theme.card)
                .cornerRadius(16)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .onAppear {
            if vm.auditResult == nil { vm.runClaudeAuditAsync() }
        }
    }

    private func subTabBtn(index: Int, title: String, badge: Int) -> some View {
        let active = vm.auditSubTab == index
        return Button { vm.auditSubTab = index } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11.4, weight: active ? .bold : .semibold))
                    .foregroundColor(active ? CCTheme.iosBlue : theme.textSub)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(CCTheme.rose)
                        .clipShape(Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(active ? theme.card : Color.clear)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }

    private func bannerGradient(allOk: Bool) -> LinearGradient {
        if allOk {
            return vm.isDark
                ? LinearGradient(colors: [Color(red: 20/255, green: 44/255, blue: 38/255), Color(red: 22/255, green: 34/255, blue: 52/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
                : LinearGradient(colors: [Color(red: 230/255, green: 238/255, blue: 255/255), Color(red: 236/255, green: 253/255, blue: 245/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return vm.isDark
            ? LinearGradient(colors: [Color(red: 48/255, green: 34/255, blue: 16/255), Color(red: 38/255, green: 28/255, blue: 20/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [Color(red: 255/255, green: 251/255, blue: 235/255), Color(red: 254/255, green: 243/255, blue: 199/255)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private func auditActionRow(title: String, desc: String, ok: Bool, btnText: String, divider: Bool, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(ok ? CCTheme.emerald : CCTheme.rose).frame(width: 24, height: 24)
                    Text(ok ? "✓" : "!").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.2, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Text(desc)
                        .font(.system(size: 10.6))
                        .foregroundColor(ok ? theme.textSub : CCTheme.rose)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if !ok {
                    Button(action: action) {
                        Text(btnText)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(CCTheme.iosBlue)
                            .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)

            if divider { Divider().background(theme.divider).padding(.leading, 47) }
        }
    }

    private func auditToggleRow(title: String, ok: Bool, divider: Bool, binding: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SettingSquircleIcon(text: ok ? "✓" : "!", color: ok ? CCTheme.emerald : CCTheme.amber)
                Text(title)
                    .font(.system(size: 12.2))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Spacer()
                IOSToggle(isOn: binding)
            }
            .padding(.horizontal, 13)
            .frame(height: 46)
            if divider { Divider().background(theme.divider).padding(.leading, 49) }
        }
    }
}
