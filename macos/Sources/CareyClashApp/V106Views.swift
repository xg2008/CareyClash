import SwiftUI
import AppKit
import CoreImage
import CareyClashShared

// MARK: - Module A: NetWatch Live Monitor & Deep Diagnostics View

struct NetWatchView: View {
    @ObservedObject var vm: AppViewModel
    @State private var tracerouteHost = "1.1.1.1"
    @State private var expandedProcess: String? = nil
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(spacing: 10) {
            aiHealthCard
            bandwidthCard
            if !vm.netWatchSnapshot.anomalies.isEmpty {
                anomaliesCard
            }
            processesCard
            diagnoseCard
        }
        .onAppear {
            vm.startNetWatchPolling()
        }
        .onDisappear {
            vm.stopNetWatchPolling()
        }
    }

    private var aiHealthCard: some View {
            // 1. AI 4-Platform Health Check Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("AI 四大平台真实 HTTPS 体检")
                        .font(.system(size: 12.2, weight: .bold))
                        .foregroundColor(theme.textPrimary)
                    Spacer()
                    Button { vm.runAiHealthCheckAsync() } label: {
                        Text(vm.isCheckingAiHealth ? "体检中..." : "一键体检")
                            .font(.system(size: 10.8, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(CCTheme.indigo)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isCheckingAiHealth)
                }

                let platforms = vm.aiHealthResults
                if platforms.isEmpty {
                    Text("点击「一键体检」实时并发检测 Claude / Gemini / OpenAI / GitHub 连通性与出口地区")
                        .font(.system(size: 10.8))
                        .foregroundColor(theme.textSub)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(platforms) { p in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(statusColor(p.status))
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.name)
                                        .font(.system(size: 11.4, weight: .semibold))
                                        .foregroundColor(theme.textPrimary)
                                    Text(p.summary)
                                        .font(.system(size: 9.8))
                                        .foregroundColor(theme.textSub)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 2)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(theme.bg)
                            .cornerRadius(9)
                        }
                    }
                }
            }
            .padding(12)
            .background(theme.card)
            .cornerRadius(15)
    }

    private var bandwidthCard: some View {
            // 2. Real-time Bidirectional 60s Bandwidth Waveform (Download Up, Upload Down)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("实时双通道带宽（60 秒滚动）")
                        .font(.system(size: 12.2, weight: .bold))
                        .foregroundColor(theme.textPrimary)
                    Spacer()
                    let downStr = formatSpeed(vm.netWatchSnapshot.downBps)
                    let upStr = formatSpeed(vm.netWatchSnapshot.upBps)
                    Text("↓ \(downStr)  ↑ \(upStr)")
                        .font(.system(size: 10.8, weight: .semibold, design: .monospaced))
                        .foregroundColor(CCTheme.emerald)
                }

                BidirectionalWaveformCanvas(samples: vm.netWatchSnapshot.history, dark: vm.isDark)
                    .frame(height: 74)
                    .background(theme.bg.opacity(0.65))
                    .cornerRadius(10)

                HStack {
                    Text("上半区：下载（绿） · 下半区：上传（蓝）")
                        .font(.system(size: 9.8))
                        .foregroundColor(theme.textSub)
                    Spacer()
                    Text("活动连接：\(vm.netWatchSnapshot.connections.count)")
                        .font(.system(size: 9.8, weight: .semibold))
                        .foregroundColor(theme.textSub)
                }
            }
            .padding(12)
            .background(theme.card)
            .cornerRadius(15)
    }

    private var anomaliesCard: some View {
            // 3. Silent Anomaly Banner (Inline ONLY — NEVER modal popup!)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("⚠ 静默异常提醒（\(vm.netWatchSnapshot.anomalies.count)）")
                            .font(.system(size: 11.8, weight: .bold))
                            .foregroundColor(CCTheme.amber)
                        Spacer()
                        Text("不弹窗 · 仅角标提示")
                            .font(.system(size: 9.8))
                            .foregroundColor(theme.textSub)
                    }
                    ForEach(vm.netWatchSnapshot.anomalies) { a in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(a.subject) · \(a.code)")
                                .font(.system(size: 11.2, weight: .semibold))
                                .foregroundColor(a.severity == "high" ? CCTheme.rose : CCTheme.amber)
                            Text(a.message)
                                .font(.system(size: 10.2))
                                .foregroundColor(theme.textSub)
                                .fixedSize(horizontal: false, vertical: true)
                            if !a.suggestion.isEmpty {
                                Text("建议：\(a.suggestion)")
                                    .font(.system(size: 9.8))
                                    .foregroundColor(CCTheme.iosBlue)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.bg)
                        .cornerRadius(8)
                    }
                }
                .padding(12)
                .background(CCTheme.amber.opacity(vm.isDark ? 0.14 : 0.10))
                .overlay(RoundedRectangle(cornerRadius: 15).stroke(CCTheme.amber.opacity(0.35), lineWidth: 1))
                .cornerRadius(15)
    }

    private var processesCard: some View {
            // 4. Process-Aggregated Live Connections + 1-Click Route / Disconnect
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("实时进程流量与连接")
                        .font(.system(size: 12.2, weight: .bold))
                        .foregroundColor(theme.textPrimary)
                    Spacer()
                    Button("刷新") { vm.refreshNetWatchSnapshotAsync() }
                        .font(.system(size: 10.8, weight: .semibold))
                        .foregroundColor(CCTheme.iosBlue)
                        .buttonStyle(.plain)
                }

                if vm.netWatchSnapshot.processes.isEmpty {
                    Text("当前无活跃代理连接（或内核尚未运行）")
                        .font(.system(size: 11))
                        .foregroundColor(theme.textSub)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 12)
                } else {
                    ForEach(Array(vm.netWatchSnapshot.processes.prefix(15))) { proc in
                        processRowView(proc)
                    }
                }
            }
            .padding(12)
            .background(theme.card)
            .cornerRadius(15)
    }

    private func processRowView(_ proc: ProcessTrafficInfo) -> some View {
        let isExp = (expandedProcess == proc.process)
        let conns = Array(vm.netWatchSnapshot.connections.filter { $0.process == proc.process }.prefix(6))
        return VStack(spacing: 0) {
            Button {
                expandedProcess = isExp ? nil : proc.process
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(proc.process)
                                .font(.system(size: 11.6, weight: .semibold))
                                .foregroundColor(theme.textPrimary)
                                .lineLimit(1)
                            let primaryCh = proc.channels.first ?? "DIRECT"
                            Text(primaryCh)
                                .font(.system(size: 9.2, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(channelColor(primaryCh))
                                .cornerRadius(4)
                        }
                        Text("\(proc.connCount) 条连接 · \(proc.topHosts.prefix(2).joined(separator: ", "))")
                            .font(.system(size: 9.8))
                            .foregroundColor(theme.textSub)
                            .lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(TrafficStore.formatBytes(proc.totalBytes))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(theme.textPrimary)
                        Text(isExp ? "收起 ▴" : "详情 ▾")
                            .font(.system(size: 9.5))
                            .foregroundColor(CCTheme.iosBlue)
                    }
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
            }
            .buttonStyle(.plain)

            if isExp {
                VStack(spacing: 5) {
                    ForEach(conns) { c in
                        connectionRowView(c)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
        .background(theme.bg.opacity(0.45))
        .cornerRadius(9)
    }

    private func connectionRowView(_ c: ActiveConnectionInfo) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(c.host):\(c.dstPort)")
                    .font(.system(size: 10.4, weight: .medium))
                    .foregroundColor(theme.textPrimary)
                    .lineLimit(1)
                Text("\(c.channel) · \(c.rule.isEmpty ? c.network.uppercased() : c.rule)")
                    .font(.system(size: 9.4))
                    .foregroundColor(theme.textSub)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            quickBtn("AI", col: CCTheme.indigo) { vm.quickAddNetWatchRule(host: c.host, target: "{AI}") }
            quickBtn("下载", col: CCTheme.emerald) { vm.quickAddNetWatchRule(host: c.host, target: "{PROXY}") }
            quickBtn("直连", col: CCTheme.iosBlue) { vm.quickAddNetWatchRule(host: c.host, target: "DIRECT") }
            quickBtn("断", col: CCTheme.rose) { vm.closeNetWatchConnection(id: c.id) }
        }
        .padding(6)
        .background(theme.bg)
        .cornerRadius(7)
    }

    private var diagnoseCard: some View {
            // 5. One-Click Deep Diagnose & Optional Traceroute
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("一键深度诊断（抖动 / DNS / 主权 / 路由）")
                        .font(.system(size: 12.2, weight: .bold))
                        .foregroundColor(theme.textPrimary)
                    Spacer()
                    Button { vm.runFullDiagnoseAsync(includeTraceroute: false) } label: {
                        Text(vm.isRunningDiagnose ? "诊断中..." : "深度诊断")
                            .font(.system(size: 10.8, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(CCTheme.iosBlue)
                            .cornerRadius(9)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunningDiagnose)
                }

                if let rep = vm.fullDiagnoseReport {
                    Text(rep.verdict)
                        .font(.system(size: 11.4, weight: .semibold))
                        .foregroundColor(theme.textPrimary)
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.bg)
                        .cornerRadius(9)

                    if let dj = rep.directJitter, let pj = rep.proxyJitter {
                        HStack(spacing: 8) {
                            jitterBox(title: "国内直连", stats: dj)
                            jitterBox(title: "代理链路", stats: pj)
                        }
                    }

                    Text("主权直连：\(rep.sovereigntyDetail)")
                        .font(.system(size: 10.2))
                        .foregroundColor(rep.sovereigntyOk ? CCTheme.emerald : CCTheme.rose)

                    ForEach(rep.dnsChecks) { d in
                        HStack {
                            Text(d.domain).font(.system(size: 10.4, weight: .semibold)).foregroundColor(theme.textPrimary)
                            Spacer()
                            Text("\(d.latencyMs)ms · \(d.note)")
                                .font(.system(size: 9.8))
                                .foregroundColor(d.ok ? theme.textSub : CCTheme.rose)
                                .lineLimit(1)
                        }
                    }
                }

                Divider().background(theme.divider)

                HStack(spacing: 6) {
                    TextField("追踪目标，如 1.1.1.1 或 claude.ai", text: $tracerouteHost)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.2))
                    Button { vm.runTracerouteAsync(host: tracerouteHost) } label: {
                        Text(vm.isRunningTraceroute ? "追踪中..." : "路由追踪")
                            .font(.system(size: 10.8, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(CCTheme.teal)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isRunningTraceroute)
                }

                if !vm.tracerouteHops.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(vm.tracerouteHops) { h in
                            HStack {
                                Text(String(format: "#%02d", h.hop))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(theme.textSub)
                                    .frame(width: 28, alignment: .leading)
                                Text(h.ip)
                                    .font(.system(size: 10.4, design: .monospaced))
                                    .foregroundColor(h.timedOut ? theme.textSub : theme.textPrimary)
                                Spacer()
                                Text(h.timedOut ? "*" : String(format: "%.1f ms", h.rttMs))
                                    .font(.system(size: 10.2, design: .monospaced))
                                    .foregroundColor(h.timedOut ? theme.textSub : CCTheme.emerald)
                            }
                        }
                    }
                    .padding(8)
                    .background(theme.bg)
                    .cornerRadius(8)
                }
            }
            .padding(12)
            .background(theme.card)
            .cornerRadius(15)
    }

    private func jitterBox(title: String, stats: JitterSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10.2, weight: .semibold)).foregroundColor(theme.textSub)
            Text("均值 \(stats.avgMs)ms · 抖动 \(stats.jitterMs)ms")
                .font(.system(size: 10.6, weight: .bold))
                .foregroundColor(theme.textPrimary)
            Text("丢包 \(stats.lossPct)%（\(stats.minMs)–\(stats.maxMs)ms）")
                .font(.system(size: 9.8))
                .foregroundColor(stats.lossPct > 20 ? CCTheme.rose : CCTheme.emerald)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.bg)
        .cornerRadius(8)
    }

    private func quickBtn(_ title: String, col: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.4, weight: .bold))
                .foregroundColor(col)
                .padding(.horizontal, 5)
                .padding(.vertical, 2.5)
                .background(col.opacity(0.15))
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "ok": return CCTheme.emerald
        case "captcha": return CCTheme.amber
        default: return CCTheme.rose
        }
    }

    private func channelColor(_ ch: String) -> Color {
        if ch == "DIRECT" { return CCTheme.iosBlue }
        if ch == "REJECT" { return CCTheme.rose }
        if ch == vm.settings.aiGroupName { return CCTheme.indigo }
        return CCTheme.emerald
    }

    private func formatSpeed(_ bps: Int64) -> String {
        if bps < 1024 { return "\(bps) B/s" }
        let kb = Double(bps) / 1024.0
        if kb < 1024 { return String(format: "%.1f KB/s", kb) }
        return String(format: "%.2f MB/s", kb / 1024.0)
    }
}

private struct BidirectionalWaveformCanvas: View {
    let samples: [TrafficRateSample]
    let dark: Bool

    var body: some View {
        Canvas { ctx, size in
            let midY = size.height * 0.5
            var midLine = Path()
            midLine.move(to: CGPoint(x: 0, y: midY))
            midLine.addLine(to: CGPoint(x: size.width, y: midY))
            ctx.stroke(midLine, with: .color((dark ? Color.white : Color.black).opacity(0.14)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

            guard !samples.isEmpty else { return }
            let maxVal = max(16 * 1024.0, Double(samples.map { max($0.downBps, $0.upBps) }.max() ?? 1))
            let count = max(samples.count, 2)
            let stepX = size.width / CGFloat(count - 1)

            // Download area (upward, emerald)
            var downFill = Path()
            downFill.move(to: CGPoint(x: 0, y: midY))
            var downStroke = Path()
            for (i, s) in samples.enumerated() {
                let x = CGFloat(i) * stepX
                let h = CGFloat(min(1.0, Double(s.downBps) / maxVal)) * (midY - 5)
                let pt = CGPoint(x: x, y: midY - h)
                downFill.addLine(to: pt)
                if i == 0 { downStroke.move(to: pt) } else { downStroke.addLine(to: pt) }
            }
            downFill.addLine(to: CGPoint(x: CGFloat(samples.count - 1) * stepX, y: midY))
            downFill.closeSubpath()
            ctx.fill(downFill, with: .color(CCTheme.emerald.opacity(0.24)))
            ctx.stroke(downStroke, with: .color(CCTheme.emerald), lineWidth: 1.5)

            // Upload area (downward, blue)
            var upFill = Path()
            upFill.move(to: CGPoint(x: 0, y: midY))
            var upStroke = Path()
            for (i, s) in samples.enumerated() {
                let x = CGFloat(i) * stepX
                let h = CGFloat(min(1.0, Double(s.upBps) / maxVal)) * (midY - 5)
                let pt = CGPoint(x: x, y: midY + h)
                upFill.addLine(to: pt)
                if i == 0 { upStroke.move(to: pt) } else { upStroke.addLine(to: pt) }
            }
            upFill.addLine(to: CGPoint(x: CGFloat(samples.count - 1) * stepX, y: midY))
            upFill.closeSubpath()
            ctx.fill(upFill, with: .color(CCTheme.iosBlue.opacity(0.22)))
            ctx.stroke(upStroke, with: .color(CCTheme.iosBlue), lineWidth: 1.5)
        }
    }
}

// MARK: - Module B: Mobile QR Code Sync Sheet (Shadowrocket / Stash)

struct MobileQrSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var selectedFormat = "shadowrocket"
    @State private var useTailscale = false
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var activeUrl: String {
        if useTailscale && !vm.mobileShareTailscaleUrl.isEmpty {
            return vm.mobileShareTailscaleUrl
        }
        return vm.mobileShareLanUrl
    }

    var body: some View {
        VStack(spacing: 12) {
            // Format picker
            Picker("格式", selection: $selectedFormat) {
                Text("Shadowrocket (.conf)").tag("shadowrocket")
                Text("Stash (.yaml)").tag("stash")
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedFormat) { newFmt in
                vm.startMobileQrShareAsync(format: newFmt)
            }

            // Network address picker
            if !vm.mobileShareTailscaleUrl.isEmpty {
                Picker("网络地址", selection: $useTailscale) {
                    Text("同局域网 Wi-Fi").tag(false)
                    Text("Tailscale 内网").tag(true)
                }
                .pickerStyle(.segmented)
            }

            // QR Code Card
            VStack(spacing: 10) {
                if let img = generateQrImage(from: activeUrl) {
                    Image(nsImage: img)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 196, height: 196)
                        .padding(10)
                        .background(Color.white)
                        .cornerRadius(14)
                } else {
                    ProgressView("正在生成临时二维码...")
                        .frame(width: 196, height: 196)
                }

                Text(activeUrl.isEmpty ? "请确保 CareyClashDaemon 正在运行" : activeUrl)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(theme.textSub)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text("安全声明：导出内容仅含分流规则与模块策略，零订阅链接、零节点密码、零私钥；仅限本局域网 / Tailscale 10 分钟内临时读取。")
                    .font(.system(size: 10.2))
                    .foregroundColor(CCTheme.emerald)
                    .multilineTextAlignment(.center)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(theme.card)
            .cornerRadius(16)

            HStack(spacing: 8) {
                Button("复制链接") {
                    guard !activeUrl.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(activeUrl, forType: .string)
                    vm.showToast("临时配置链接已复制")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button("导出本地文件") {
                    let exported = MobileSyncExporter.export(settings: vm.settings, format: selectedFormat)
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = exported.filename
                    if panel.runModal() == .OK, let url = panel.url {
                        try? exported.content.write(to: url, atomically: true, encoding: .utf8)
                        vm.showToast("已保存 \(url.lastPathComponent)")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("停止分享") {
                    vm.stopMobileQrShareAsync()
                    vm.activeSheet = nil
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .onAppear {
            vm.startMobileQrShareAsync(format: selectedFormat)
        }
        .onDisappear {
            vm.stopMobileQrShareAsync()
        }
    }

    private func generateQrImage(from text: String) -> NSImage? {
        guard !text.isEmpty, let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: transformed)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}

// MARK: - Module D: Cloudflare WARP Emergency Escape Sheet

struct WarpEscapeSheetBody: View {
    @ObservedObject var vm: AppViewModel
    @State private var mode = "wireguard"
    @State private var endpoint = "engage.cloudflareclient.com:2408"
    var theme: CCTheme { CCTheme(dark: vm.isDark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Hard Invariant Banner
            HStack(alignment: .top, spacing: 8) {
                Text("🔒").font(.system(size: 16))
                VStack(alignment: .leading, spacing: 2) {
                    Text("CareyAI 固定出口永久隔离保护")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(CCTheme.emerald)
                    Text("WARP 应急逃生默认关闭；即便开启，也只接管下载与应急通道（CareyProxy / CareyAutoFailover），绝不会把任何 AI 平台流量切到 WARP 公共 IP。")
                        .font(.system(size: 10.4))
                        .foregroundColor(theme.textSub)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(11)
            .background(CCTheme.emerald.opacity(vm.isDark ? 0.14 : 0.10))
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(CCTheme.emerald.opacity(0.35), lineWidth: 1))
            .cornerRadius(13)

            // Mode & Endpoint Card
            VStack(alignment: .leading, spacing: 9) {
                Text("通道模式").font(.system(size: 11.4, weight: .semibold)).foregroundColor(theme.textSub)
                Picker("WARP 模式", selection: $mode) {
                    Text("内置 WireGuard（0 依赖推荐）").tag("wireguard")
                    Text("MASQUE usque（可选）").tag("masque")
                }
                .pickerStyle(.segmented)

                Text("Cloudflare Endpoint").font(.system(size: 11.2, weight: .semibold)).foregroundColor(theme.textSub)
                TextField("engage.cloudflareclient.com:2408", text: $endpoint)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5, design: .monospaced))

                HStack {
                    let reg = (vm.warpStatus["registered"] as? Bool) ?? vm.status.warpRegistered
                    Text("凭据状态：\(reg ? "已注册（0600 受限保存）" : "未注册")")
                        .font(.system(size: 11))
                        .foregroundColor(reg ? CCTheme.emerald : CCTheme.amber)
                    Spacer()
                    Button(vm.isWarpBusy ? "处理中..." : "一键注册免费凭据") {
                        vm.registerWarpAsync(endpoint: endpoint)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(vm.isWarpBusy)
                }

                if mode == "masque" {
                    let present = (vm.warpStatus["masqueBinaryPresent"] as? Bool) ?? false
                    Text(present ? "已检测到本地 usque 二进制，可启用 MASQUE 模式。" : "未检测到 \(AppPaths.usqueBinPath)（可选高级抗封锁引擎，请保持 WireGuard 模式或自行放入 MIT usque 二进制）。")
                        .font(.system(size: 10.2))
                        .foregroundColor(present ? CCTheme.emerald : theme.textSub)
                }
            }
            .padding(12)
            .background(theme.card)
            .cornerRadius(14)

            // Action Buttons
            HStack(spacing: 8) {
                let enabled = vm.settings.warpEmergencyEnabled
                Button {
                    vm.toggleWarpAsync(enabled: !enabled, mode: mode, endpoint: endpoint)
                } label: {
                    Text(enabled ? "关闭 WARP 应急逃生" : "开启 WARP 应急逃生")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(enabled ? CCTheme.rose : CCTheme.amber)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
                .disabled(vm.isWarpBusy)

                Button("连通测速") {
                    vm.testWarpAsync()
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(vm.isWarpBusy)
            }
        }
        .onAppear {
            mode = vm.settings.warpMode
            endpoint = vm.settings.warpEndpoint
            vm.refreshWarpStatusAsync()
        }
    }
}
