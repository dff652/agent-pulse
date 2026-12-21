import AgentPulseCore
import AppKit
import SwiftUI

final class PopoverModel: ObservableObject {
    @Published var snap: DashboardPayload?
    @Published var agentAllHostsSummary: [NamedBucketItem] = []
    @Published var todayAllSources: [String] = []
    @Published var selectedSource: String = "all"
    @Published var selectedHost: String = "all"
}

final class PopoverViewController: NSViewController {
    var onOpenDashboard: (() -> Void)?
    var onOpenAlerts: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenBridge: (() -> Void)?
    var onFocusGemini: (() -> Void)?
    var onOpenSession: ((String) -> Void)?
    var onSelectSource: ((String) -> Void)?
    var onSelectHost: ((String) -> Void)?
    var onSelectChannelPair: ((String, String) -> Void)?
    var onOpenGitHub: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onQuit: (() -> Void)?

    private let model = PopoverModel()
    private var hostingController: NSHostingController<PopoverContentView>?

    override func loadView() {
        let rootView = PopoverContentView(
            model: model,
            onSelectSource: { [weak self] src in
                self?.model.selectedSource = src
                self?.onSelectSource?(src)
            },
            onSelectHost: { [weak self] host in
                self?.model.selectedHost = host
                self?.onSelectHost?(host)
            },
            onSelectChannelPair: { [weak self] src, host in
                self?.model.selectedSource = src
                self?.model.selectedHost = host
                self?.onSelectChannelPair?(src, host)
            },
            onOpenDashboard: { [weak self] in self?.onOpenDashboard?() },
            onOpenAlerts: { [weak self] in self?.onOpenAlerts?() },
            onOpenSettings: { [weak self] in self?.onOpenSettings?() },
            onOpenBridge: { [weak self] in self?.onOpenBridge?() },
            onFocusGemini: { [weak self] in self?.onFocusGemini?() },
            onOpenSession: { [weak self] cid in self?.onOpenSession?(cid) },
            onOpenGitHub: { [weak self] in self?.onOpenGitHub?() },
            onRefresh: { [weak self] in self?.onRefresh?() },
            onQuit: { [weak self] in self?.onQuit?() }
        )
        let host = NSHostingController(rootView: rootView)
        self.hostingController = host
        self.addChild(host)
        host.view.frame = NSRect(x: 0, y: 0, width: 416, height: 668)
        self.view = host.view
    }

    func update(
        with snap: DashboardPayload,
        agentAllHostsSummary: [NamedBucketItem],
        todayAllSources: [String],
        selectedSource: String,
        selectedHost: String
    ) {
        model.snap = snap
        model.agentAllHostsSummary = agentAllHostsSummary
        if model.todayAllSources != todayAllSources {
            model.todayAllSources = todayAllSources
        }
        if model.selectedSource != selectedSource {
            model.selectedSource = selectedSource
        }
        if model.selectedHost != selectedHost {
            model.selectedHost = selectedHost
        }
    }
}

private struct ChannelOption: Identifiable {
    let id: String
    let label: String
}

private let CHANNEL_OPTIONS: [ChannelOption] = [
    ChannelOption(id: "all", label: "全部"),
    ChannelOption(id: "agy", label: "AGY"),
    ChannelOption(id: "claude", label: "Claude"),
    ChannelOption(id: "codex", label: "Codex"),
    ChannelOption(id: "pi", label: "Pi"),
]

private let EXTRA_CHANNEL_OPTIONS: [ChannelOption] = [
    ChannelOption(id: "gemini-cli", label: "Gemini"),
    ChannelOption(id: "opencode", label: "OpenCode"),
    ChannelOption(id: "cline", label: "Cline"),
]

private let HOST_OPTIONS: [ChannelOption] = [
    ChannelOption(id: "all", label: "全入口"),
    ChannelOption(id: "native", label: "原生端"),
    ChannelOption(id: "orca", label: "Orca"),
]

struct PopoverContentView: View {
    @ObservedObject var model: PopoverModel
    let onSelectSource: (String) -> Void
    let onSelectHost: (String) -> Void
    let onSelectChannelPair: (String, String) -> Void
    let onOpenDashboard: () -> Void
    let onOpenAlerts: () -> Void
    let onOpenSettings: () -> Void
    let onOpenBridge: () -> Void
    let onFocusGemini: () -> Void
    let onOpenSession: (String) -> Void
    let onOpenGitHub: () -> Void
    let onRefresh: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            channelPicker
            hostPickerRow

            if let snap = model.snap {
                topDualCards(snap)
                cacheHealthCard(snap)
                billingWindowsStrip(snap)
                if snap.bySource.count > 1 {
                    channelShareStrip(items: snap.bySource, total: snap.overall.total)
                }
                if let bridge = snap.geminiBridge, bridge.installed {
                    bridgeStatusStrip(bridge)
                }
                sessionsSection(snap)
            } else {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView("正在读取本机吞吐…").controlSize(.small)
                    Spacer()
                }
                Spacer()
            }

            Spacer(minLength: 0)
            footerBar
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(width: 416, height: 668, alignment: .top)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(.accentColor)
            Text(AppInfo.name)
                .font(.system(size: 14.5, weight: .bold))
            Text("v\(AppInfo.version)")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.06))
                .cornerRadius(4)

            if let lp = model.snap?.livePulse {
                let isActive = lp.activeSessionsCount > 0 || lp.rpm1m > 0
                HStack(spacing: 4) {
                    Circle()
                        .fill(isActive ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 6, height: 6)
                    Text(isActive ? "LIVE · \(lp.activeSessionsCount)" : "空闲")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(isActive ? .green : .secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background((isActive ? Color.green : Color.secondary).opacity(0.12))
                .clipShape(Capsule())
            }

            Spacer()

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("立即刷新")

            Button("主大盘", action: onOpenDashboard)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .frame(height: 26)
    }

    // MARK: - Channel & Host Pickers (Agent × Host)

    private var visibleChannelOptions: [ChannelOption] {
        let activeSet = Set(model.todayAllSources)
        let extras = EXTRA_CHANNEL_OPTIONS.filter { opt in
            activeSet.contains(opt.id) || model.selectedSource == opt.id
        }
        return CHANNEL_OPTIONS + extras
    }

    private var channelPicker: some View {
        let opts = visibleChannelOptions
        let compact = opts.count > 5
        return HStack(spacing: compact ? 2 : 3) {
            ForEach(opts) { opt in
                let selected = model.selectedSource == opt.id
                Button {
                    onSelectSource(opt.id)
                } label: {
                    Text(opt.label)
                        .font(.system(size: compact ? 10 : 11, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundColor(selected ? .accentColor : .secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(selected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                        .cornerRadius(6)
                        .shadow(color: selected ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.05))
        .cornerRadius(8)
    }

    private var hostPickerRow: some View {
        let hostTot = model.agentAllHostsSummary.reduce(Int64(0)) { $0 + $1.stats.total }
        let nativeTok = model.agentAllHostsSummary.first(where: { $0.name == "native" })?.stats.total ?? 0
        let orcaTok = model.agentAllHostsSummary.first(where: { $0.name == "orca" })?.stats.total ?? 0
        let nativePct = hostTot > 0 ? Int(((Double(nativeTok) / Double(hostTot)) * 100.0).rounded()) : 0
        let orcaPct = hostTot > 0 ? max(0, 100 - nativePct) : 0

        return HStack(spacing: 6) {
            Text("入口")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.secondary)

            HStack(spacing: 2) {
                ForEach(HOST_OPTIONS) { opt in
                    let selected = model.selectedHost == opt.id
                    let tint: Color = opt.id == "orca" ? .purple : .accentColor
                    Button {
                        onSelectHost(opt.id)
                    } label: {
                        Text(opt.label)
                            .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                            .foregroundColor(selected ? tint : .secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(selected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                            .cornerRadius(5)
                            .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 1, y: 0.5)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.05))
            .cornerRadius(7)

            Spacer()

            if hostTot > 0 && (nativeTok > 0 || orcaTok > 0) {
                Text("原生 \(nativePct)% · Orca \(orcaPct)%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Dual Top Cards (Throughput + Industry-standard TPM / out tok/s Sparkline)

    private func topDualCards(_ snap: DashboardPayload) -> some View {
        let ov = snap.overall
        let lp = snap.livePulse
        return HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("今日吞吐")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(ov.reqs) reqs")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Text(formatCompact(ov.total))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                HStack(spacing: 4) {
                    Text(String(format: "≈ $%.2f", ov.estCostUsd))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.accentColor)
                    Text("·")
                        .foregroundColor(.secondary)
                    Text("\(ov.toolCalls) tools")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
            .background(cardBackground)

            VStack(alignment: .leading, spacing: 3) {
                let isLiveSpeed = lp.liveSpeedTokPerSec > 0
                let showSpeed = isLiveSpeed ? lp.liveSpeedTokPerSec : ov.avgOutputTokPerSec
                let showTtft = lp.liveTtftSec > 0 ? lp.liveTtftSec : ov.avgTtftSec
                HStack {
                    Text(isLiveSpeed ? "实时生成速率" : "平均生成速率")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(showTtft > 0 ? String(format: "TTFT %.1fs", showTtft) : "近15m波形")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(showTtft > 0 ? .accentColor : .secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(showSpeed > 0 ? formatRatePerSec(showSpeed) : "-")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(isLiveSpeed ? .green : .primary)
                    Text("tok/s")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(isLiveSpeed ? .green.opacity(0.85) : .secondary)
                    if !isLiveSpeed && showSpeed > 0 {
                        Text("(今日均)")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary)
                    }
                }
                let tpmLine: String = {
                    if lp.totalTpm1m > 0 {
                        return "\(formatCompact(lp.totalTpm1m)) TPM · \(lp.rpm1m) RPM"
                    } else if lp.totalTpm5m > 0 {
                        return "5m均 \(formatCompact(lp.totalTpm5m)) TPM · \(lp.reqs5m) reqs"
                    } else {
                        return "空闲 · 今日 \(ov.reqs) reqs"
                    }
                }()
                Text(tpmLine)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Sparkline15View(buckets: lp.recentMinutes15)
                    .frame(height: 18)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
            .background(cardBackground)
        }
    }

    // MARK: - Cache Health Card

    private func cacheHealthCard(_ snap: DashboardPayload) -> some View {
        let ov = snap.overall
        let total = max(1, Double(ov.total))
        let crFrac = Double(ov.cacheRead) / total
        let inFrac = Double(ov.input + ov.cacheWrite) / total
        let visOut = max(Int64(0), ov.output - ov.reasoning)
        let outFrac = Double(visOut) / total
        let reasFrac = Double(ov.reasoning) / total
        let hitColor: Color = ov.cacheHitPct >= 85 ? .green : (ov.cacheHitPct >= 50 ? .orange : .red)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("缓存效率")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Text(String(format: "%.1f%%", ov.cacheHitPct))
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(hitColor)
                Spacer()
                Text(String(format: "缓存省 $%.2f", ov.estCacheSavedUsd))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.12))
                    .cornerRadius(5)
            }

            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    if ov.total > 0 {
                        Rectangle().fill(Color.green.opacity(0.85)).frame(width: max(2, geo.size.width * crFrac))
                        Rectangle().fill(Color.blue.opacity(0.85)).frame(width: max(2, geo.size.width * inFrac))
                        if visOut > 0 {
                            Rectangle().fill(Color.purple.opacity(0.85)).frame(width: max(2, geo.size.width * outFrac))
                        }
                        if ov.reasoning > 0 {
                            Rectangle().fill(Color.orange.opacity(0.90)).frame(width: max(2, geo.size.width * reasFrac))
                        }
                    } else {
                        Rectangle().fill(Color.secondary.opacity(0.18))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 7)

            HStack(spacing: ov.reasoning > 0 ? 7 : 10) {
                legendDot(color: .green, label: "缓存读", value: formatCompact(ov.cacheRead))
                legendDot(color: .blue, label: "新输入", value: formatCompact(ov.input))
                legendDot(color: .purple, label: "输出", value: formatCompact(ov.output))
                if ov.reasoning > 0 {
                    legendDot(color: .orange, label: "思考", value: "\(formatCompact(ov.reasoning))")
                        .help(String(format: "思考/推理 Token 占总输出 %.1f%%", ov.reasoningPct))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(cardBackground)
    }

    private func legendDot(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 3.5) {
            Circle().fill(color).frame(width: 5.5, height: 5.5)
            Text("\(label) \(value)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
    }

    // MARK: - Rolling Billing Block Strip (5h & 7d)

    private func billingWindowsStrip(_ snap: DashboardPayload) -> some View {
        let w5 = snap.billingWindows.window5h
        let w7 = snap.billingWindows.window7d
        return HStack(spacing: 8) {
            billingBlockHalf(
                title: "5h 滚动窗",
                accent: .accentColor,
                stats: w5.stats,
                resetsInSec: w5.resetsInSec,
                oldestTurnAt: w5.oldestTurnAt
            )
            Divider()
                .frame(height: 36)
            billingBlockHalf(
                title: "7d 滚动窗",
                accent: .purple,
                stats: w7.stats,
                resetsInSec: w7.resetsInSec,
                oldestTurnAt: w7.oldestTurnAt
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(cardBackground)
    }

    private func billingBlockHalf(
        title: String,
        accent: Color,
        stats: BucketStats,
        resetsInSec: Int,
        oldestTurnAt: String?
    ) -> some View {
        let resetText = stats.reqs > 0 ? "\(formatCountdown(resetsInSec))回落" : "空窗"
        let tip = oldestTurnAt.map { "\(title) 最早记录: \($0)" } ?? "\(title) 暂无消耗"
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(accent)
                Spacer(minLength: 2)
                Text(resetText)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(formatCompact(stats.total))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                Text("\(stats.reqs)r")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(String(format: "$%.2f", stats.estCostUsd))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(accent)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(tip)
    }

    // MARK: - Channel Share Strip

    private func channelShareStrip(items: [NamedBucketItem], total: Int64) -> some View {
        let denom = max(1.0, Double(total))
        return HStack(spacing: 5) {
            ForEach(items.prefix(3), id: \.name) { item in
                let pct = Int(((Double(item.stats.total) / denom) * 100.0).rounded())
                let info = sourceStyle(item.name)
                let pair = filterPairForSource(item.name)
                Button {
                    onSelectChannelPair(pair.source, pair.host)
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(info.color).frame(width: 6, height: 6)
                        Text("\(info.short) \(pct)%")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3.5)
                    .background(info.color.opacity(0.10))
                    .foregroundColor(info.color)
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help("点击仅看 \(info.short)（\(formatCompact(item.stats.total))）")
            }
            Spacer()
        }
    }

    // MARK: - Sessions (scrollable inside guaranteed-fit height)

    private func sessionsSection(_ snap: DashboardPayload) -> some View {
        let rows = Array(snap.sessionsList.prefix(8))
        let hasLive = rows.contains { $0.isLive }
        let warnTh = snap.settings.contextWarnThreshold
        let critTh = snap.settings.contextCriticalThreshold
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(hasLive ? "活跃 & 最近会话（点击查看逐轮曲线）" : "今日最近会话 & 上下文水位（点击下钻）")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("\(snap.overall.sessions) 会话")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            if rows.isEmpty {
                HStack {
                    Spacer()
                    Text("该渠道今日暂无会话记录")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .padding(.vertical, 16)
                    Spacer()
                }
                .background(cardBackground)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5.5) {
                        ForEach(rows, id: \.conversationId) { s in
                            sessionRow(s, warnTh: warnTh, critTh: critTh)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(maxHeight: 196)
            }
        }
    }

    private func sessionRow(_ s: SessionSummaryRow, warnTh: Int64, critTh: Int64) -> some View {
        let style = sourceStyle(s.source)
        let ratio = s.contextWindow > 0 ? min(1.0, Double(s.activeContextTokens) / Double(s.contextWindow)) : 0.0
        let ctxColor: Color = s.activeContextTokens >= critTh ? .red : (s.activeContextTokens >= warnTh ? .orange : .accentColor)
        let heading = (s.project != "(无工作区)" && !s.project.isEmpty) ? "\(s.project) · \(s.title)" : s.title

        return Button {
            onOpenSession(s.conversationId)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    if s.isLive {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                    }
                    Text(style.short)
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.5)
                        .background(style.color.opacity(0.15))
                        .foregroundColor(style.color)
                        .cornerRadius(4)
                    Text(heading)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(formatCompact(s.activeContextTokens))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(ctxColor)
                }

                HStack(spacing: 6) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(ctxColor.opacity(0.85))
                                .frame(width: max(3, geo.size.width * ratio))
                        }
                    }
                    .frame(height: 4.5)

                    Text(String(format: "命中 %.0f%% · %@", s.cacheHitPct, formatCompact(s.total)))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(cardBackground)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Gemini Bridge Compact Strip

    private func bridgeStatusStrip(_ bridge: BridgeSnapshot) -> some View {
        let dotColor: Color
        let statusLabel: String
        switch bridge.statusSummary {
        case "attention":
            dotColor = .orange
            statusLabel = "\(bridge.needsAttentionCount) 待确认"
        case "offline":
            dotColor = .red
            statusLabel = "守护离线"
        case "degraded":
            dotColor = .orange
            statusLabel = (bridge.health?.geminiResponsive == false) ? "Gemini 卡死" : "运行受限"
        default:
            dotColor = .green
            statusLabel = bridge.activeSlots > 0 ? "运行中" : "就绪"
        }

        return HStack(spacing: 6) {
            Button(action: onOpenBridge) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    Text("Gemini Bridge")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary)
                    Text("槽位 \(bridge.activeSlots)/\(bridge.maxParallelTasks)")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.12))
                        .cornerRadius(4)
                    if bridge.queuedCount > 0 {
                        Text("排队 \(bridge.queuedCount)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    if let cur = bridge.usageQuota?.currentUsagePct {
                        Text("额 \(cur)%")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(cur >= 85 ? .red : (cur >= 60 ? .orange : .secondary))
                    }
                    Spacer()
                    Text(statusLabel)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(dotColor)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if bridge.needsAttentionCount > 0 {
                Button("去 Gemini", action: onFocusGemini)
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.mini)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(bridge.statusSummary == "attention" ? Color.orange.opacity(0.10) : Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(bridge.statusSummary == "attention" ? Color.orange.opacity(0.4) : Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }

    // MARK: - Footer

    private var footerBar: some View {
        let activeAlerts = model.snap?.alerts.count ?? 0
        let hasCrit = model.snap?.alerts.contains { $0.severity == "critical" } ?? false
        let alertFg: Color = activeAlerts > 0 ? (hasCrit ? .red : Color(red: 0.85, green: 0.38, blue: 0.04)) : .green
        let alertBg: Color = activeAlerts > 0 ? (hasCrit ? Color.red.opacity(0.14) : Color.orange.opacity(0.18)) : Color.green.opacity(0.12)
        return HStack(spacing: 8) {
            Button(action: onOpenAlerts) {
                HStack(spacing: 4) {
                    Image(systemName: activeAlerts > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10.5))
                    Text(activeAlerts > 0 ? "活跃预警 \(activeAlerts)" : "无活跃预警")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundColor(alertFg)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(alertBg)
                .cornerRadius(6)
            }
            .buttonStyle(.plain)

            if let snap = model.snap {
                Text("\(String(snap.generatedAt.suffix(8))) · \(snap.trackedFiles) 文件")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            Spacer()

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("偏好设置")

            Button(action: onOpenGitHub) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help(AppInfo.repoURL)

            Button("退出", action: onQuit)
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
        .frame(height: 24)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }

    private func sourceStyle(_ raw: String) -> (short: String, color: Color) {
        switch raw {
        case "agy-app": return ("AGY App", .blue)
        case "agy-orca": return ("AGY Orca", .purple)
        case "agy-cli": return ("AGY CLI", .cyan)
        case "agy-ide": return ("AGY IDE", .teal)
        case "claude-code": return ("Claude", .orange)
        case "claude-orca": return ("Claude Orca", Color(red: 0.88, green: 0.36, blue: 0.14))
        case "codex": return ("Codex", .green)
        case "codex-orca": return ("Codex Orca", Color(red: 0.05, green: 0.62, blue: 0.56))
        case "pi": return ("Pi", Color(red: 0.92, green: 0.28, blue: 0.56))
        case "pi-orca": return ("Pi Orca", Color(red: 0.74, green: 0.22, blue: 0.72))
        case "gemini-cli": return ("Gemini CLI", Color(red: 0.02, green: 0.59, blue: 0.84))
        case "opencode": return ("OpenCode", Color(red: 0.39, green: 0.40, blue: 0.95))
        case "cline": return ("Cline", Color(red: 0.08, green: 0.64, blue: 0.46))
        default: return (raw, .secondary)
        }
    }

    private func filterPairForSource(_ raw: String) -> (source: String, host: String) {
        switch raw {
        case "agy-app", "agy-cli", "agy-ide": return ("agy", "native")
        case "agy-orca": return ("agy", "orca")
        case "claude-code": return ("claude", "native")
        case "claude-orca": return ("claude", "orca")
        case "codex": return ("codex", "native")
        case "codex-orca": return ("codex", "orca")
        case "pi": return ("pi", "native")
        case "pi-orca": return ("pi", "orca")
        case "gemini-cli": return ("gemini-cli", "native")
        case "opencode": return ("opencode", "native")
        case "cline": return ("cline", "native")
        default: return ("all", "all")
        }
    }
}

private struct Sparkline15View: View {
    let buckets: [Int64]

    var body: some View {
        let vals = buckets.isEmpty ? [Int64](repeating: 0, count: 15) : buckets
        let maxVal = max(1, vals.max() ?? 1)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<vals.count, id: \.self) { idx in
                    let v = vals[idx]
                    let frac = v > 0 ? max(0.14, Double(v) / Double(maxVal)) : 0.08
                    let isRecent = idx >= vals.count - 3
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(v > 0 ? (isRecent ? Color.green : Color.accentColor.opacity(0.65)) : Color.primary.opacity(0.10))
                        .frame(height: max(2, geo.size.height * frac))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}
