import SwiftUI
import AppKit
import CareyClashShared

struct AgentControlSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var activeSubTab = 0 // 0=权限租约, 1=审计与回滚
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    private var remoteUrl: String {
        (vm.agentMeta["remoteMcpUrl"] as? String) ?? "http://127.0.0.1:29093/mcp"
    }

    private var remoteTokenMasked: String {
        (vm.agentMeta["remoteTokenMasked"] as? String) ?? "（启动守护后生成）"
    }

    private var remoteTokenFull: String {
        (vm.agentMeta["remoteToken"] as? String) ?? ""
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                tabPill("权限与租约", active: activeSubTab == 0) { activeSubTab = 0 }
                tabPill("审计与快照 (\(vm.agentSnapshots.count))", active: activeSubTab == 1) {
                    vm.refreshAgentControlState()
                    activeSubTab = 1
                }
            }

            if activeSubTab == 0 {
                permissionAndLeaseSection
            } else {
                auditAndRollbackSection
            }
        }
        .onAppear { vm.refreshAgentControlState() }
    }

    private var permissionAndLeaseSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Local CLI / stdio MCP
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("本地 CLI / stdio MCP").font(.system(size: 12.5, weight: .bold)).foregroundColor(theme.textPrimary)
                    Spacer()
                    IOSToggle(isOn: Binding(
                        get: { vm.settings.agentLocalEnabled },
                        set: { v in vm.settings.agentLocalEnabled = v; vm.saveSettings(); vm.refreshAgentControlState() }
                    ))
                }
                permissionSelector(current: vm.settings.agentLocalPermission) { perm in
                    vm.settings.agentLocalPermission = perm
                    vm.saveSettings()
                    vm.refreshAgentControlState()
                }
                leaseBar(remote: false, expiresAt: vm.settings.agentLocalLeaseExpiresAt)
            }
            .padding(11)
            .background(theme.card)
            .cornerRadius(13)

            // Remote Tailscale HTTP MCP
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Tailscale 远程 HTTP MCP (:29093)").font(.system(size: 12.5, weight: .bold)).foregroundColor(theme.textPrimary)
                    Spacer()
                    IOSToggle(isOn: Binding(
                        get: { vm.settings.agentRemoteEnabled },
                        set: { v in vm.settings.agentRemoteEnabled = v; vm.saveSettings(); vm.refreshAgentControlState() }
                    ))
                }
                permissionSelector(current: vm.settings.agentRemotePermission) { perm in
                    vm.settings.agentRemotePermission = perm
                    vm.saveSettings()
                    vm.refreshAgentControlState()
                }
                leaseBar(remote: true, expiresAt: vm.settings.agentRemoteLeaseExpiresAt)

                VStack(alignment: .leading, spacing: 4) {
                    Text("端点：\(remoteUrl)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(theme.textSub)
                        .lineLimit(1)
                    Text("Token：\(remoteTokenMasked)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(theme.textSub)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        smallBtn("复制端点与 Token", color: CCTheme.iosBlue) {
                            let clip = "URL: \(remoteUrl)\nAuthorization: Bearer \(remoteTokenFull)"
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(clip, forType: .string)
                            vm.showToast("已复制远程 MCP 端点与 Bearer Token")
                        }
                        smallBtn("轮换 Token", color: CCTheme.amber) {
                            vm.rotateRemoteMcpToken()
                        }
                    }
                }
                .padding(.top, 2)
            }
            .padding(11)
            .background(theme.card)
            .cornerRadius(13)

            // CareyAI Fixed Exit Hard-Lock
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许 AI 修改 CareyAI 固定出口（高风险）")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(CCTheme.rose)
                        Text("默认硬锁关闭：即使开启写入租约，AI 也只能动分流规则、跳板与下载组，防 AI 账号出口漂移。")
                            .font(.system(size: 10.2))
                            .foregroundColor(theme.textSub)
                    }
                    Spacer()
                    IOSToggle(isOn: Binding(
                        get: { vm.settings.agentAllowAiNodeChange },
                        set: { v in vm.settings.agentAllowAiNodeChange = v; vm.saveSettings() }
                    ))
                }
            }
            .padding(11)
            .background(CCTheme.rose.opacity(vm.isDark ? 0.14 : 0.08))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(CCTheme.rose.opacity(0.35), lineWidth: 1))
            .cornerRadius(13)

            // Copy MCP JSON Config
            HStack(spacing: 8) {
                smallBtn("复制本地 MCP 配置 JSON", color: CCTheme.emerald) {
                    let json = AgentSkillTemplate.mcpConfigJson(cliPath: AppPaths.cliBinPath)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(json, forType: .string)
                    vm.showToast("已复制 stdio MCP 配置 JSON")
                }
                smallBtn("复制 SKILL 提示", color: CCTheme.indigo) {
                    let md = AgentSkillTemplate.renderSkillMarkdown(cliPath: AppPaths.cliBinPath)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(md, forType: .string)
                    vm.showToast("已复制 CareyClash SKILL.md")
                }
            }
        }
    }

    private var auditAndRollbackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("配置快照（最多保留 20 份 · 重载 10 秒失联自动回滚）")
                .font(.system(size: 11.2, weight: .semibold))
                .foregroundColor(theme.textSub)

            if vm.agentSnapshots.isEmpty {
                Text("暂无快照记录（AI 执行写入变更前会自动保存）")
                    .font(.system(size: 11))
                    .foregroundColor(theme.textSub)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.card)
                    .cornerRadius(11)
            } else {
                VStack(spacing: 6) {
                    ForEach(vm.agentSnapshots.prefix(8)) { snap in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(snap.reason)
                                    .font(.system(size: 11.2, weight: .semibold))
                                    .foregroundColor(theme.textPrimary)
                                    .lineLimit(1)
                                Text("\(snap.id) · \(snap.createdAtUtc)")
                                    .font(.system(size: 9.8, design: .monospaced))
                                    .foregroundColor(theme.textSub)
                                    .lineLimit(1)
                            }
                            Spacer()
                            smallBtn("回滚", color: CCTheme.iosBlue) {
                                vm.rollbackToSnapshot(snap)
                            }
                        }
                        .padding(9)
                        .background(theme.card)
                        .cornerRadius(10)
                    }
                }
            }

            Text("最近 AI 审计日志（自动脱敏）")
                .font(.system(size: 11.2, weight: .semibold))
                .foregroundColor(theme.textSub)
                .padding(.top, 4)

            if vm.agentAuditEntries.isEmpty {
                Text("暂无 AI 操作记录")
                    .font(.system(size: 11))
                    .foregroundColor(theme.textSub)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(theme.card)
                    .cornerRadius(11)
            } else {
                VStack(spacing: 5) {
                    ForEach(vm.agentAuditEntries.prefix(12)) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(item.ok ? "✅" : "⛔️")
                                Text("\(item.tool).\(item.action)")
                                    .font(.system(size: 10.8, weight: .semibold, design: .monospaced))
                                    .foregroundColor(theme.textPrimary)
                                Spacer()
                                Text(item.channel)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(theme.textSub)
                            }
                            Text(item.summary)
                                .font(.system(size: 10.2))
                                .foregroundColor(theme.textSub)
                                .lineLimit(2)
                        }
                        .padding(8)
                        .background(theme.card)
                        .cornerRadius(9)
                    }
                }
            }
        }
    }

    private func permissionSelector(current: String, onSelect: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(AgentPermission.allCases, id: \.rawValue) { p in
                let active = AgentPermission.parse(current) == p
                Button { onSelect(p.rawValue) } label: {
                    Text(p.displayNameZh)
                        .font(.system(size: 10.8, weight: active ? .bold : .regular))
                        .foregroundColor(active ? .white : theme.textSub)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background(active ? CCTheme.iosBlue : theme.bg)
                        .cornerRadius(8)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func leaseBar(remote: Bool, expiresAt: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(expiresAt.isEmpty ? "租约状态：常驻（或只读）" : "临时写入到期：\(expiresAt)")
                .font(.system(size: 10.2))
                .foregroundColor(theme.textSub)
            HStack(spacing: 6) {
                smallBtn("授权30分", color: CCTheme.emerald) { vm.grantAgentLease(remote: remote, minutes: 30) }
                smallBtn("授权2小时", color: CCTheme.iosBlue) { vm.grantAgentLease(remote: remote, minutes: 120) }
                smallBtn("常驻", color: CCTheme.indigo) { vm.grantAgentLease(remote: remote, minutes: nil) }
                smallBtn("收回", color: CCTheme.rose) { vm.revokeAgentLease(remote: remote) }
            }
        }
    }

    private func tabPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .bold : .medium))
                .foregroundColor(active ? .white : theme.textSub)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(active ? CCTheme.iosBlue : theme.card)
                .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }

    private func smallBtn(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.2, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color)
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }
}
