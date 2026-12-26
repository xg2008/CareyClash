import AppKit
import SwiftUI
import CareyClashShared

// MARK: - 7-Color Calligraphy C Menu Bar Icon Generator (12-frame rising water-fill wave animation!)

final class MenuBarIconRenderer {
    private var colorCG: CGImage?
    private var grayCG: CGImage?
    private(set) var iconDisconnected: NSImage
    private(set) var iconConnected: NSImage
    private(set) var iconConnectingFrames: [NSImage] = []

    init() {
        let logoPath = AppPaths.logoPngPath
        if let nsImg = NSImage(contentsOfFile: logoPath),
           let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            self.colorCG = cg
            self.grayCG = Self.makeDesaturatedCG(cg)
        }
        self.iconDisconnected = NSImage()
        self.iconConnected = NSImage()
        self.iconDisconnected = renderIcon(state: 0, frame: 0)
        self.iconConnected = renderIcon(state: 2, frame: 0)
        for f in 0..<12 {
            iconConnectingFrames.append(renderIcon(state: 1, frame: f))
        }
    }

    private static func makeDesaturatedCG(_ src: CGImage) -> CGImage? {
        let w = src.width
        let h = src.height
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let ptr = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let r = Double(ptr[i])
            let g = Double(ptr[i + 1])
            let b = Double(ptr[i + 2])
            let a = Double(ptr[i + 3])
            let gray = UInt8(max(0, min(255, 0.28 * r + 0.56 * g + 0.14 * b)))
            ptr[i] = gray
            ptr[i + 1] = gray
            ptr[i + 2] = gray
            ptr[i + 3] = UInt8(max(0, min(255, a * 0.85)))
        }
        return ctx.makeImage()
    }

    private func renderIcon(state: Int, frame: Int) -> NSImage {
        let px = 44 // 22pt @2x Retina
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(systemSymbolName: "network", accessibilityDescription: "CareyClash") ?? NSImage()
        }

        ctx.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: px, height: px)

        if let col = colorCG, let gray = grayCG {
            if state == 2 {
                ctx.draw(col, in: rect)
            } else if state == 0 {
                ctx.draw(gray, in: rect)
            } else {
                // Connecting: gray base + rising rainbow liquid wave + glowing crest + leaping droplets
                ctx.draw(gray, in: rect)

                let pad = CGFloat(px) * 0.03
                let w = CGFloat(px) - pad * 2
                let radius = w * 0.23
                let tilePath = CGPath(roundedRect: CGRect(x: pad, y: pad, width: w, height: w), cornerWidth: radius, cornerHeight: radius, transform: nil)

                ctx.saveGState()
                ctx.addPath(tilePath)
                ctx.clip()

                let fillRatio = 0.14 + 0.80 * (CGFloat(frame) / 11.0)
                // CoreGraphics origin is bottom-left!
                let waterY = pad + w * fillRatio
                let phase = Double(frame) * 0.85

                let wavePath = CGMutablePath()
                var crestPts: [CGPoint] = []
                for xi in stride(from: 0, through: px, by: 2) {
                    let wy = waterY + CGFloat(sin(Double(xi) * 0.30 + phase) * 2.4 + cos(Double(xi) * 0.18 - phase * 0.7) * 0.9)
                    let pt = CGPoint(x: CGFloat(xi), y: wy)
                    crestPts.append(pt)
                    if xi == 0 { wavePath.move(to: pt) } else { wavePath.addLine(to: pt) }
                }
                wavePath.addLine(to: CGPoint(x: CGFloat(px), y: 0))
                wavePath.addLine(to: CGPoint(x: 0, y: 0))
                wavePath.closeSubpath()

                ctx.saveGState()
                ctx.addPath(wavePath)
                ctx.clip()
                ctx.draw(col, in: rect)
                ctx.setFillColor(CGColor(red: 56/255, green: 206/255, blue: 232/255, alpha: 0.18))
                ctx.fill(rect)
                ctx.restoreGState()

                // Luminous cyan-white foam crest
                if crestPts.count > 1 {
                    let crest = CGMutablePath()
                    crest.addLines(between: crestPts)
                    ctx.setStrokeColor(CGColor(red: 72/255, green: 202/255, blue: 245/255, alpha: 0.65))
                    ctx.setLineWidth(2.6)
                    ctx.addPath(crest)
                    ctx.strokePath()

                    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
                    ctx.setLineWidth(1.1)
                    ctx.addPath(crest)
                    ctx.strokePath()
                }

                // Sparkling droplets leaping above wave
                let d1x = CGFloat(9 + ((frame * 4) % 22))
                let d1y = waterY + 3.5 + CGFloat(abs(sin(phase * 1.4))) * 3.5
                let d2x = CGFloat(30 - ((frame * 3) % 18))
                let d2y = waterY + 2.8 + CGFloat(abs(cos(phase * 1.2))) * 3.0
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.92))
                ctx.fillEllipse(in: CGRect(x: d1x, y: d1y, width: 2.6, height: 2.6))
                ctx.fillEllipse(in: CGRect(x: d2x, y: d2y, width: 2.2, height: 2.2))

                ctx.restoreGState()
            }
        } else {
            // Fallback vector rainbow circle
            let fillCol: CGColor = state == 2
                ? CGColor(red: 0, green: 122/255, blue: 1, alpha: 1)
                : (state == 1 ? CGColor(red: 245/255, green: 158/255, blue: 11/255, alpha: 1) : CGColor(red: 142/255, green: 142/255, blue: 147/255, alpha: 0.85))
            ctx.setFillColor(fillCol)
            ctx.fillEllipse(in: rect.insetBy(dx: 4, dy: 4))
        }

        if let outCG = ctx.makeImage() {
            let img = NSImage(cgImage: outCG, size: NSSize(width: 20, height: 20))
            img.isTemplate = false
            return img
        }
        return NSImage()
    }
}

// MARK: - Floating Borderless Key-Capable Panel

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let vm = AppViewModel()
    private let iconRenderer = MenuBarIconRenderer()
    private let alertController = AlertPanelController()

    private var statusItem: NSStatusItem!
    private var panel: FloatingPanel!
    private var trayAnimTimer: Timer?
    private var trayAnimFrame = 0
    private var lastTrayState = -1
    private var globalClickMonitor: Any?
    private var startSilent = false

    override init() {
        super.init()
        self.startSilent = CommandLine.arguments.contains("--silent")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance check: wake existing CareyClash instance instead of duplicating
        let bundleId = Bundle.main.bundleIdentifier ?? "com.careyclash.mac"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        if running.count > 1 {
            DistributedNotificationCenter.default().post(name: Notification.Name("com.careyclash.mac.wake"), object: nil)
            NSApp.terminate(nil)
            return
        }

        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupFloatingPanel()
        setupObservers()

        vm.onTrayStateChanged = { [weak self] connected, connecting in
            DispatchQueue.main.async { self?.updateTrayIconState(connected: connected, connecting: connecting) }
        }
        vm.onShowUnstableAlert = { [weak self] st, twNode, twDelay, top5 in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.alertController.show(
                    message: st.unstableMessage,
                    defaultTaiwanNode: twNode,
                    defaultTaiwanDelay: twDelay,
                    top5: top5,
                    isDark: self.vm.isDark
                ) { choice in
                    self.vm.handleAlertChoice(choice, twNode: twNode)
                }
            }
        }
        vm.onRequestOpenPanel = { [weak self] in
            DispatchQueue.main.async { self?.showPanel() }
        }

        vm.startPolling()

        if !startSilent {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.showPanel()
            }
        }
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = statusItem.button {
            btn.image = iconRenderer.iconDisconnected
            btn.toolTip = "CareyClash · 双通道稳连守护"
            btn.target = self
            btn.action = #selector(onStatusItemClicked(_:))
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupFloatingPanel() {
        let p = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 408, height: 752),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Keep false so AppKit never intercepts SwiftUI button clicks as background drags;
        // dragging is handled cleanly via the top header bar only.
        p.isMovableByWindowBackground = false
        p.hidesOnDeactivate = false

        let rootView = MainPanelView(vm: vm) { [weak self] in
            self?.hidePanel()
        }
        p.contentView = NSHostingView(rootView: rootView)
        panel = p
    }

    private func setupObservers() {
        // Wake existing panel if another instance was launched
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.careyclash.mac.wake"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.showPanel()
        }

        // Auto-hide when clicking anywhere outside (unless pinned or a modal sheet is open)
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self else { return }
            if self.panel.isVisible && !self.vm.isPinned && self.vm.activeSheet == nil {
                self.hidePanel()
            }
        }

        // macOS sleep/wake auto-heal hook
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self = self else { return }
            if self.vm.settings.autoHealEnabled && self.vm.status.coreRunning {
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
                    self.vm.client.triggerHeal(self.vm.settings)
                    self.vm.refreshStateAsync()
                }
            }
        }
    }

    @objc private func onStatusItemClicked(_ sender: AnyObject?) {
        guard let event = NSApp.currentEvent else {
            togglePanel()
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePanel()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 CareyClash", action: #selector(menuOpenMain), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let auditItem = NSMenuItem(title: "打开 Claude 节点质检", action: #selector(menuOpenAudit), keyEquivalent: "")
        auditItem.target = self
        menu.addItem(auditItem)

        let healItem = NSMenuItem(title: "立即网络巡检", action: #selector(menuTriggerHeal), keyEquivalent: "")
        healItem.target = self
        menu.addItem(healItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出菜单栏界面", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuOpenMain() { showPanel() }
    @objc private func menuOpenAudit() {
        vm.activeTab = 2
        showPanel()
        vm.runClaudeAuditAsync()
    }
    @objc private func menuTriggerHeal() {
        DispatchQueue.global().async {
            self.vm.client.triggerHeal(self.vm.settings)
            self.vm.refreshStateAsync()
        }
    }
    @objc private func menuQuit() {
        vm.stopPolling()
        if !vm.status.serviceReachable {
            vm.client.stopLocalCore()
        }
        NSApp.terminate(nil)
    }

    private func togglePanel() {
        if panel.isVisible { hidePanel() } else { showPanel() }
    }

    private func showPanel() {
        positionPanelUnderStatusItem()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        vm.refreshStateAsync()
    }

    private func hidePanel() {
        panel.orderOut(nil)
    }

    private func positionPanelUnderStatusItem() {
        let panelW = panel.frame.width
        let panelH = panel.frame.height
        if let btn = statusItem.button, let btnWin = btn.window {
            let rectInScreen = btnWin.convertToScreen(btn.frame)
            let screen = btnWin.screen ?? NSScreen.main
            let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            var x = rectInScreen.midX - panelW / 2
            x = max(vf.minX + 8, min(x, vf.maxX - panelW - 8))
            let y = max(vf.minY + 8, rectInScreen.minY - panelH - 4)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else if let vf = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: vf.maxX - panelW - 16, y: vf.maxY - panelH - 16))
        }
    }

    private func updateTrayIconState(connected: Bool, connecting: Bool) {
        let state = connecting ? 1 : (connected ? 2 : 0)
        if state == lastTrayState { return }
        lastTrayState = state
        if state == 1 {
            trayAnimFrame = 0
            statusItem.button?.image = iconRenderer.iconConnectingFrames.first ?? iconRenderer.iconDisconnected
            trayAnimTimer?.invalidate()
            trayAnimTimer = Timer.scheduledTimer(withTimeInterval: 0.095, repeats: true) { [weak self] _ in
                guard let self = self, self.lastTrayState == 1 else {
                    self?.trayAnimTimer?.invalidate()
                    return
                }
                self.trayAnimFrame = (self.trayAnimFrame + 1) % self.iconRenderer.iconConnectingFrames.count
                self.statusItem.button?.image = self.iconRenderer.iconConnectingFrames[self.trayAnimFrame]
            }
        } else {
            trayAnimTimer?.invalidate()
            trayAnimTimer = nil
            statusItem.button?.image = (state == 2) ? iconRenderer.iconConnected : iconRenderer.iconDisconnected
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        vm.stopPolling()
        if !vm.status.serviceReachable {
            vm.client.stopLocalCore()
        }
    }
}

// MARK: - Main Entry

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
