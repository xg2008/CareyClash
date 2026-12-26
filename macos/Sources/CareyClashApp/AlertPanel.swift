import SwiftUI
import AppKit
import CareyClashShared

struct UnstableAlertView: View {
    let message: String
    let defaultTaiwanNode: String
    let defaultTaiwanDelay: Int
    let top5: [RecommendedNode]
    let isDark: Bool
    let onChoice: (String) -> Void

    var theme: CCTheme { CCTheme(dark: isDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(CCTheme.amber)
                        .frame(width: 24, height: 24)
                    Text("!").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                }
                Text("当前节点不稳定 · 请选择切换方案")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(theme.textPrimary)
            }

            Text(message.isEmpty ? "检测到连接波动，未擅自切换。以下按自定义地区排序并结合近 10 日稳定性加权推荐：" : message)
                .font(.system(size: 11.5))
                .foregroundColor(theme.textSub)

            if !defaultTaiwanNode.isEmpty {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("★ 首选节点配置 · \(defaultTaiwanDelay > 0 ? "\(defaultTaiwanDelay) ms" : "默认置顶")")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(CCTheme.emerald)
                        Text(defaultTaiwanNode)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(theme.textPrimary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { onChoice("taiwan") } label: {
                        Text("切回首选")
                            .font(.system(size: 11.2, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(CCTheme.emerald)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(CCTheme.emerald.opacity(isDark ? 0.16 : 0.1))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(CCTheme.emerald.opacity(0.35), lineWidth: 1))
                .cornerRadius(12)
            }

            VStack(alignment: .leading, spacing: 4) {
                if let first = top5.first {
                    let rel = first.reliabilityText.isEmpty ? "" : " · \(first.reliabilityText)"
                    Text("推荐首选：\(first.name)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(CCTheme.iosBlue)
                        .lineLimit(1)
                    Text("\(first.tag) · \(first.delay) ms\(rel)（另有 \(max(0, top5.count - 1)) 个备选已置顶）")
                        .font(.system(size: 10.8))
                        .foregroundColor(CCTheme.iosBlue.opacity(0.85))
                } else {
                    Text("暂未测到可用备选节点，请点「手动切换」进入节点页排查。")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(CCTheme.iosBlue)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(11)
            .background(CCTheme.iosBlue.opacity(isDark ? 0.15 : 0.08))
            .cornerRadius(12)

            HStack(spacing: 8) {
                actionBtn("一键切换", primary: true) { onChoice("quick") }
                actionBtn("手动切换", primary: false) { onChoice("manual") }
                actionBtn("暂不", primary: false) { onChoice("ignore") }
            }
        }
        .padding(16)
        .frame(width: 360)
        .background(theme.card)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(theme.divider, lineWidth: 1))
        .cornerRadius(18)
        .shadow(color: .black.opacity(0.24), radius: 18, y: 6)
        .padding(10)
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private func actionBtn(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(primary ? .white : theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(primary ? CCTheme.iosBlue : theme.bg)
                .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }
}

final class AlertPanelController {
    private var panel: NSPanel?

    func show(
        message: String,
        defaultTaiwanNode: String,
        defaultTaiwanDelay: Int,
        top5: [RecommendedNode],
        isDark: Bool,
        onChoice: @escaping (String) -> Void
    ) {
        close()
        let view = UnstableAlertView(
            message: message,
            defaultTaiwanNode: defaultTaiwanNode,
            defaultTaiwanDelay: defaultTaiwanDelay,
            top5: top5,
            isDark: isDark
        ) { [weak self] choice in
            self?.close()
            onChoice(choice)
        }

        let hosting = NSHostingView(rootView: view)
        let fitting = hosting.fittingSize
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: max(380, fitting.width), height: max(240, fitting.height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .floating
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = hosting

        if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            let x = vf.maxX - p.frame.width - 16
            let y = vf.maxY - p.frame.height - 16
            p.setFrameOrigin(NSPoint(x: x, y: y))
        }
        p.orderFrontRegardless()
        panel = p
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}
