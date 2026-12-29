import SwiftUI
import CareyClashShared

struct MainPanelView: View {
    @ObservedObject var vm: AppViewModel
    var onClosePanel: () -> Void
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        ZStack {
            // Main Rounded Apple Glass Shell
            ZStack(alignment: .top) {
                if vm.settings.themeMode == "glass" {
                    PanelGlass().allowsHitTesting(false)
                    theme.bg.opacity(0.52)
                } else {
                    theme.bg
                }

                // Soft Top Ambient Glow
                RadialGradient(
                    colors: [
                        Color(red: 129/255, green: 140/255, blue: 248/255).opacity(vm.isDark ? 0.14 : 0.18),
                        Color(red: 56/255, green: 189/255, blue: 248/255).opacity(vm.isDark ? 0.08 : 0.10),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.5, y: 0.08),
                    startRadius: 10,
                    endRadius: 240
                )
                .frame(height: 260)
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    // Row 0: Header Bar (drag handle for borderless window)
                    HStack {
                        Spacer()
                        Text(vm.settings.subscriptionName)
                            .font(.system(size: 11.5))
                            .foregroundColor(theme.textSub)
                            .lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .background(WindowDragHandle())
                    .overlay(alignment: .trailing) {
                        HStack(spacing: 6) {
                            headerCircleButton(
                                text: "📌",
                                active: vm.isPinned,
                                helpText: "置顶窗口（置顶后点击桌面不自动隐藏）"
                            ) {
                                vm.isPinned.toggle()
                            }
                            headerCircleButton(
                                text: "✕",
                                active: false,
                                helpText: "隐藏到菜单栏"
                            ) {
                                onClosePanel()
                            }
                        }
                        .padding(.trailing, 14)
                    }
                    .frame(height: 44)

                    // Row 0.5: Non-Modal Inline 60s Guarded Config Confirmation Banner (NEVER modal popup!)
                    if let pending = vm.status.pendingConfirm, pending.active {
                        HStack(spacing: 8) {
                            Text("⏱ 配置已生效（\(pending.remainingSec)s 后自动回滚）")
                                .font(.system(size: 10.8, weight: .semibold))
                                .foregroundColor(vm.isDark ? Color(red: 253/255, green: 230/255, blue: 138/255) : Color(red: 146/255, green: 64/255, blue: 14/255))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Button("保留") { vm.confirmPendingConfig() }
                                .font(.system(size: 10.4, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(CCTheme.emerald)
                                .cornerRadius(7)
                                .buttonStyle(.plain)
                            Button("回滚") { vm.rollbackPendingConfig() }
                                .font(.system(size: 10.4, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(CCTheme.rose)
                                .cornerRadius(7)
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(CCTheme.amber.opacity(vm.isDark ? 0.22 : 0.16))
                        .overlay(Rectangle().fill(CCTheme.amber.opacity(0.45)).frame(height: 1), alignment: .bottom)
                    } else if vm.status.warpEnabled {
                        HStack(spacing: 6) {
                            Text("🛡 WARP 应急逃生已启用（仅下载通道 · CareyAI 隔离保护）")
                                .font(.system(size: 10.4, weight: .semibold))
                                .foregroundColor(CCTheme.amber)
                                .lineLimit(1)
                            Spacer()
                            Button("管理") { vm.activeSheet = .warpEscape }
                                .font(.system(size: 10.2, weight: .bold))
                                .foregroundColor(CCTheme.iosBlue)
                                .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(CCTheme.amber.opacity(vm.isDark ? 0.14 : 0.10))
                    }

                    // Row 1: 4 Content Pages
                    Group {
                        switch vm.activeTab {
                        case 0: HomeView(vm: vm)
                        case 1: NodesView(vm: vm)
                        case 2: AuditView(vm: vm)
                        default: SettingsView(vm: vm)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Row 2: Bottom 4-Tab Bar
                    HStack(spacing: 0) {
                        tabButton(index: 0, icon: "house.fill", title: I18n.t(vm.settings.language, "tab_home", fallbackZh: "首页"))
                        tabButton(index: 1, icon: "circle.dashed.inset.filled", title: I18n.t(vm.settings.language, "tab_nodes", fallbackZh: "节点"))
                        tabButton(index: 2, icon: "checkmark.shield.fill", title: I18n.t(vm.settings.language, "tab_audit", fallbackZh: "质检"))
                        tabButton(index: 3, icon: "gearshape.fill", title: I18n.t(vm.settings.language, "tab_settings", fallbackZh: "设置"))
                    }
                    .frame(height: 62)
                    .background(vm.isDark ? Color(red: 30/255, green: 30/255, blue: 36/255).opacity(0.97) : Color.white.opacity(0.97))
                    .overlay(alignment: .top) {
                        Rectangle().fill(theme.divider).frame(height: 1)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(vm.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(vm.isDark ? 0.42 : 0.18), radius: 18, y: 6)
            .padding(8)

            // Active Modal Sheet Overlay
            if let sheet = vm.activeSheet {
                SheetOverlayContainer(vm: vm, sheet: sheet)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }

            // Toast Notification Banner
            if let toast = vm.toastMessage {
                VStack {
                    Text(toast)
                        .font(.system(size: 11.8, weight: .semibold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background((vm.toastIsError ? CCTheme.rose : Color(red: 28/255, green: 32/255, blue: 42/255)).opacity(0.94))
                        .cornerRadius(12)
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                        .padding(.horizontal, 24)
                        .padding(.top, 52)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .frame(width: 408, height: 752)
        .animation(.easeOut(duration: 0.18), value: vm.activeSheet)
        .animation(.easeOut(duration: 0.2), value: vm.toastMessage)
        .preferredColorScheme(vm.isDark ? .dark : .light)
    }

    private func headerCircleButton(text: String, active: Bool, helpText: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(active ? CCTheme.iosBlue.opacity(0.22) : (vm.isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)))
                    .frame(width: 26, height: 26)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundColor(active ? CCTheme.iosBlue : theme.textSub)
            }
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    private func tabButton(index: Int, icon: String, title: String) -> some View {
        let active = vm.activeTab == index
        return Button {
            vm.activeTab = index
            if index == 2 { vm.runClaudeAuditAsync() }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                Text(title)
                    .font(.system(size: 10.8, weight: active ? .semibold : .regular))
            }
            .foregroundColor(active ? CCTheme.iosBlue : theme.textSub)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.plain)
    }
}

private struct PanelGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 22
        view.layer?.masksToBounds = true
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = 22
        view.layer?.masksToBounds = true
    }
}

private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableHeaderView()
    }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableHeaderView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}
