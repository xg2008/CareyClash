import SwiftUI
import CareyClashShared

struct SettingsView: View {
    @ObservedObject var vm: AppViewModel
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Text(I18n.t(vm.settings.language, "tab_settings", fallbackZh: "设置"))
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(theme.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 2)
                    .padding(.bottom, 6)

                // Group 1: General, Appearance & System
                GroupSectionHeader(title: "通用、外观与系统（\(vm.settings.versionLabel)）", theme: theme)
                VStack(spacing: 0) {
                    actionRow(icon: "🌍", color: CCTheme.iosBlue, title: "语言 / Language", rightText: "\(I18n.getDisplayName(vm.settings.language)) ›", rightColor: theme.textSub, divider: true) {
                        vm.activeSheet = .language
                    }

                    // Theme switcher
                    HStack(spacing: 10) {
                        SettingSquircleIcon(text: "🌗", color: Color(red: 88/255, green: 86/255, blue: 214/255))
                        Text("主题（macOS 风格）").font(.system(size: 12.3)).foregroundColor(theme.textPrimary)
                        Spacer()
                        HStack(spacing: 6) {
                            themeBtn(label: "浅色", active: !vm.isDark) {
                                vm.settings.themeMode = "light"
                                vm.saveSettings()
                            }
                            themeBtn(label: "透明", active: vm.settings.themeMode == "glass") {
                                vm.settings.themeMode = "glass"
                                vm.saveSettings()
                            }
                            themeBtn(label: "黑夜", active: vm.settings.themeMode == "dark") {
                                vm.settings.themeMode = "dark"
                                vm.saveSettings()
                            }
                        }
                    }
                    .padding(.horizontal, 13).frame(height: 46)
                    Divider().background(theme.divider).padding(.leading, 49)

                    toggleRow(icon: "🏙", color: CCTheme.indigo, title: "地区城市天际线剪影（按出口自动切换）", divider: true, isOn: Binding(
                        get: { vm.settings.showCitySkyline },
                        set: { v in vm.settings.showCitySkyline = v; vm.saveSettings() }
                    ))

                    actionRow(icon: "↕", color: Color(red: 14/255, green: 165/255, blue: 233/255), title: "自定义节点地区排序", rightText: "\(vm.settings.nodePriorityOrder) ›", rightColor: theme.textSub, divider: true) {
                        vm.activeSheet = .nodePriority
                    }

                    toggleRow(icon: "▶", color: Color(red: 50/255, green: 173/255, blue: 230/255), title: "开机静默自启到菜单栏", divider: true, isOn: Binding(
                        get: { vm.settings.autoStartEnabled },
                        set: { v in
                            vm.settings.autoStartEnabled = v
                            vm.saveSettings()
                            vm.ensureLoginAutoStart(v)
                        }
                    ))

                    toggleRow(icon: "🖥️", color: CCTheme.teal, title: "Mac mini 7×24 永不休眠服务器模式", divider: true, isOn: Binding(
                        get: { vm.settings.macMiniServerMode },
                        set: { v in vm.setMacMiniServerMode(v) }
                    ))

                    actionRow(icon: "🔋", color: CCTheme.emerald, title: "一键防休眠断网优化 (pmset)", rightText: "优化 ›", rightColor: CCTheme.iosBlue, divider: true) {
                        vm.optimizeMacNetworkPower()
                    }

                    actionRow(icon: "📁", color: Color(red: 175/255, green: 82/255, blue: 222/255), title: "打开配置与运行日志目录", rightText: "查看 ›", rightColor: theme.textSub, divider: true) {
                        vm.openDataFolder()
                    }

                    actionRow(icon: "💾", color: CCTheme.emerald, title: "备份与恢复（兼容 Windows）", rightText: "导出 / 还原 ›", rightColor: CCTheme.iosBlue, divider: true) {
                        vm.activeSheet = .backupRestore
                    }

                    actionRow(icon: "📱", color: CCTheme.iosBlue, title: "扫码同步到 iPhone（小火箭 / Stash）", rightText: "生成二维码 ›", rightColor: CCTheme.iosBlue, divider: true) {
                        vm.activeSheet = .mobileQr
                    }

                    toggleRow(icon: "🔄", color: CCTheme.amber, title: "自动更新（检查 GitHub 新版本）", divider: true, isOn: Binding(
                        get: { vm.settings.autoUpdateEnabled },
                        set: { v in
                            vm.settings.autoUpdateEnabled = v
                            vm.saveSettings()
                            if v { vm.checkForUpdatesAsync(interactive: false) }
                        }
                    ))

                    actionRow(icon: "⬆", color: Color(red: 59/255, green: 130/255, blue: 246/255), title: "立即检查更新（当前 \(vm.settings.versionLabel)）", rightText: "检查 ›", rightColor: CCTheme.iosBlue, divider: true) {
                        vm.checkForUpdatesAsync(interactive: true)
                    }

                    actionRow(icon: "📜", color: Color(red: 100/255, green: 116/255, blue: 139/255), title: "免责声明", rightText: "查看 ›", rightColor: theme.textSub, divider: false) {
                        vm.activeSheet = .disclaimer
                    }
                }
                .background(theme.card)
                .cornerRadius(16)

                // Group 1.5: AI Agent Control (v1.05 CLI / Local stdio MCP / Tailscale Remote HTTP MCP)
                GroupSectionHeader(title: "AI 接管（CLI / MCP · 默认关闭）", theme: theme)
                VStack(spacing: 0) {
                    toggleRow(icon: "🤖", color: CCTheme.indigo, title: "本地 CLI / stdio MCP（本机 AI 接入）", divider: true, isOn: Binding(
                        get: { vm.settings.agentLocalEnabled },
                        set: { v in vm.settings.agentLocalEnabled = v; vm.saveSettings(); vm.refreshAgentControlState() }
                    ))
                    toggleRow(icon: "📡", color: CCTheme.teal, title: "Tailscale 远程 HTTP MCP（:29093）", divider: true, isOn: Binding(
                        get: { vm.settings.agentRemoteEnabled },
                        set: { v in vm.settings.agentRemoteEnabled = v; vm.saveSettings(); vm.refreshAgentControlState() }
                    ))
                    actionRow(
                        icon: "🔐",
                        color: CCTheme.emerald,
                        title: "AI 权限租约、防风控硬锁与审计回滚",
                        rightText: "\(AgentPermission.parse(vm.settings.agentLocalPermission).displayNameZh) ›",
                        rightColor: CCTheme.iosBlue,
                        divider: false
                    ) {
                        vm.refreshAgentControlState()
                        vm.activeSheet = .agentControl
                    }
                }
                .background(theme.card)
                .cornerRadius(16)

                // Group 2: Independent Routing Modules (Zero-downtime hot reload!)
                GroupSectionHeader(title: "独立分流模块（热重载零断流·不覆盖）", theme: theme)
                VStack(spacing: 0) {
                    toggleRow(icon: "🔗", color: CCTheme.indigo, title: "AI 链式代理（中转 → AI 静态落地）", divider: true, isOn: Binding(
                        get: { vm.settings.enableAiChainRelay },
                        set: { v in vm.settings.enableAiChainRelay = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                    toggleRow(icon: "🔁", color: Color(red: 14/255, green: 165/255, blue: 233/255), title: "CareyRelay 自动高可用中转（IP 永不变）", divider: true, isOn: Binding(
                        get: { vm.settings.enableHighAvailRelay },
                        set: { v in vm.settings.enableHighAvailRelay = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                    toggleRow(icon: "🤖", color: CCTheme.emerald, title: "AI 工具与风控校验域走 AI 通道", divider: true, isOn: Binding(
                        get: { vm.settings.moduleAiGoogle },
                        set: { v in vm.settings.moduleAiGoogle = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                    toggleRow(icon: "🎬", color: CCTheme.amber, title: "专用文件下载走下载通道", divider: true, isOn: Binding(
                        get: { vm.settings.moduleVideoAirport },
                        set: { v in vm.settings.moduleVideoAirport = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                    toggleRow(icon: "🇨🇳", color: CCTheme.iosBlue, title: "中国网站高速直连（不扣流量）", divider: true, isOn: Binding(
                        get: { vm.settings.moduleCnDirect },
                        set: { v in vm.settings.moduleCnDirect = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                    toggleRow(icon: "🛡", color: CCTheme.rose, title: "广告与系统遥测拦截模块", divider: false, isOn: Binding(
                        get: { vm.settings.modulePrivacyBlock },
                        set: { v in vm.settings.modulePrivacyBlock = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                }
                .background(theme.card)
                .cornerRadius(16)

                // Group 3: Stability & Anti-Leak Engine
                GroupSectionHeader(title: "稳连与防 IP 泄露引擎", theme: theme)
                VStack(spacing: 0) {
                    actionRow(
                        icon: "🛡",
                        color: CCTheme.iosBlue,
                        title: "macOS 后台守护服务（开机优先拉起）",
                        rightText: vm.status.serviceReachable ? "运行中 ›" : "点击安装 ›",
                        rightColor: vm.status.serviceReachable ? CCTheme.emerald : CCTheme.amber,
                        divider: true
                    ) {
                        vm.installLaunchDaemon()
                    }

                    toggleRow(icon: "🌐", color: CCTheme.iosGreen, title: "自动开启 TUN 虚拟网卡", divider: true, isOn: Binding(
                        get: { vm.settings.tunEnabled },
                        set: { v in vm.settings.tunEnabled = v; vm.saveSettings(restartIfRunning: true) }
                    ))
                    toggleRow(icon: "🔒", color: Color(red: 88/255, green: 86/255, blue: 214/255), title: "严格防泄露路由（阻断绕过本地IP）", divider: true, isOn: Binding(
                        get: { vm.settings.strictRoute },
                        set: { v in vm.settings.strictRoute = v; vm.saveSettings(restartIfRunning: true) }
                    ))
                    toggleRow(icon: "🚫", color: Color(red: 100/255, green: 116/255, blue: 139/255), title: "自动关闭系统代理（防与 TUN 冲突）", divider: true, isOn: Binding(
                        get: { vm.settings.disableSystemProxy },
                        set: { v in
                            vm.settings.disableSystemProxy = v
                            vm.saveSettings()
                            if v { vm.client.disableMacSystemProxy() }
                        }
                    ))
                    toggleRow(icon: "⚡", color: Color(red: 255/255, green: 149/255, blue: 0/255), title: "休眠自愈（后台静默避险·零弹窗）", divider: true, isOn: Binding(
                        get: { vm.settings.autoHealEnabled },
                        set: { v in vm.settings.autoHealEnabled = v; vm.saveSettings() }
                    ))
                    actionRow(
                        icon: "🆘",
                        color: CCTheme.amber,
                        title: "WARP 应急逃生（默认关 · 隔离 CareyAI）",
                        rightText: vm.settings.warpEmergencyEnabled ? "已开启 ›" : "未开启 ›",
                        rightColor: vm.settings.warpEmergencyEnabled ? CCTheme.amber : theme.textSub,
                        divider: true
                    ) {
                        vm.refreshWarpStatusAsync()
                        vm.activeSheet = .warpEscape
                    }
                    toggleRow(icon: "👑", color: CCTheme.amber, title: "主权最高优先级防抢占（断开即放行）", divider: true, isOn: Binding(
                        get: { vm.settings.sovereigntyGuardEnabled },
                        set: { v in vm.settings.sovereigntyGuardEnabled = v; vm.saveSettings() }
                    ))

                    toggleRow(icon: "🧱", color: CCTheme.rose, title: "内核 pf 极严防泄露断网锁 (Kill-Switch)", divider: true, isOn: Binding(
                        get: { vm.status.killSwitchActive || vm.settings.killSwitchEnabled },
                        set: { v in vm.setKillSwitchEnabled(v) }
                    ))

                    actionRow(
                        icon: "🧬",
                        color: CCTheme.indigo,
                        title: "AI 出口 IP 漂移熔断锁 (IP Guard)",
                        rightText: (vm.settings.aiIpGuardEnabled && !vm.settings.lockedAiExitIp.isEmpty) ? "\(vm.settings.lockedAiExitIp) ›" : "点击锁定 ›",
                        rightColor: (vm.settings.aiIpGuardEnabled && !vm.settings.lockedAiExitIp.isEmpty) ? CCTheme.emerald : CCTheme.iosBlue,
                        divider: true
                    ) {
                        vm.toggleAiIpGuardLock()
                    }

                    actionRow(
                        icon: "6️⃣",
                        color: Color(red: 234/255, green: 88/255, blue: 12/255),
                        title: "一键关闭网卡 IPv6（防旁路泄露）",
                        rightText: "关闭 ›",
                        rightColor: CCTheme.iosBlue,
                        divider: true
                    ) {
                        vm.disableMacIpv6()
                    }

                    toggleRow(icon: "🚀", color: Color(red: 255/255, green: 45/255, blue: 85/255), title: "屏蔽 QUIC（防机场 UDP 断流）", divider: true, isOn: Binding(
                        get: { vm.settings.blockQuic },
                        set: { v in vm.settings.blockQuic = v; vm.saveSettings(hotReloadIfRunning: true) }
                    ))
                    toggleRow(icon: "📡", color: Color(red: 142/255, green: 142/255, blue: 147/255), title: "局域网共享代理（默认关更安全）", divider: true, isOn: Binding(
                        get: { vm.settings.allowLan },
                        set: { v in vm.settings.allowLan = v; vm.saveSettings(restartIfRunning: true) }
                    ))

                    actionRow(
                        icon: "📶",
                        color: Color(red: 56/255, green: 189/255, blue: 248/255),
                        title: "Wi-Fi 按需情景模式（信任网络自动直连）",
                        rightText: vm.settings.onDemandWifiDirect ? "已开启 ›" : "未开启 ›",
                        rightColor: vm.settings.onDemandWifiDirect ? CCTheme.iosGreen : theme.textSub,
                        divider: true
                    ) {
                        vm.activeSheet = .wifiOnDemand
                    }

                    actionRow(
                        icon: "🧩",
                        color: CCTheme.indigo,
                        title: "最近域名一键设规则 · 指令 & 每周建议",
                        rightText: "打开 ›",
                        rightColor: CCTheme.iosBlue,
                        divider: false
                    ) {
                        vm.loadRecentDomains()
                        vm.activeSheet = .quickRules
                    }
                }
                .background(theme.card)
                .cornerRadius(16)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
    }

    private func themeBtn(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.2, weight: active ? .bold : .regular))
                .foregroundColor(active ? .white : theme.textSub)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active ? CCTheme.iosBlue : theme.bg)
                .cornerRadius(9)
        }
        .buttonStyle(.plain)
    }

    private func actionRow(icon: String, color: Color, title: String, rightText: String, rightColor: Color, divider: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    SettingSquircleIcon(text: icon, color: color)
                    Text(title)
                        .font(.system(size: 12.2))
                        .foregroundColor(theme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(rightText)
                        .font(.system(size: 11.5))
                        .foregroundColor(rightColor)
                        .lineLimit(1)
                }
                .padding(.horizontal, 13)
                .frame(height: 46)
                if divider { Divider().background(theme.divider).padding(.leading, 49) }
            }
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(icon: String, color: Color, title: String, divider: Bool, isOn: Binding<Bool>) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SettingSquircleIcon(text: icon, color: color)
                Text(title)
                    .font(.system(size: 12.2))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                IOSToggle(isOn: isOn)
            }
            .padding(.horizontal, 13)
            .frame(height: 46)
            if divider { Divider().background(theme.divider).padding(.leading, 49) }
        }
    }
}
