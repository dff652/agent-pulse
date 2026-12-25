import AgentPulseCore
import AppKit
import SwiftUI

final class PopoverModel: ObservableObject {
    @Published var snap: DashboardPayload?
    @Published var agentAllHostsSummary: [NamedBucketItem] = []
    @Published var todayAllSources: [String] = []
    @Published var allActiveBySource: [ActiveSourcePulse] = []
    @Published var selectedSource: String = "all"
    @Published var selectedHost: String = "all"
    @Published var lang: AppLanguage = .zh
    @Published var isVisible: Bool = false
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

    func setVisible(_ visible: Bool) {
        if model.isVisible != visible {
            model.isVisible = visible
        }
    }

    func update(
        with snap: DashboardPayload,
        agentAllHostsSummary: [NamedBucketItem],
        todayAllSources: [String],
        allActiveBySource: [ActiveSourcePulse] = [],
        selectedSource: String,
        selectedHost: String,
        lang: AppLanguage = .zh
    ) {
        model.snap = snap
        model.agentAllHostsSummary = agentAllHostsSummary
        if model.todayAllSources != todayAllSources {
            model.todayAllSources = todayAllSources
        }
        if model.allActiveBySource != allActiveBySource {
            model.allActiveBySource = allActiveBySource
        }
        if model.selectedSource != selectedSource {
            model.selectedSource = selectedSource
        }
        if model.selectedHost != selectedHost {
            model.selectedHost = selectedHost
        }
        if model.lang != lang {
            model.lang = lang
        }
    }
}

private struct ChannelOption: Identifiable {
    let id: String
    let labelZh: String
    let labelEn: String
    let dotColor: Color?
    func label(_ lang: AppLanguage) -> String { lang == .en ? labelEn : labelZh }
}

private let CHANNEL_OPTIONS: [ChannelOption] = [
    ChannelOption(id: "all", labelZh: "全部", labelEn: "All", dotColor: nil),
    ChannelOption(id: "agy", labelZh: "AGY", labelEn: "AGY", dotColor: .blue),
    ChannelOption(id: "claude", labelZh: "Claude", labelEn: "Claude", dotColor: Color(red: 0.85, green: 0.47, blue: 0.34)),
    ChannelOption(id: "codex", labelZh: "Codex", labelEn: "Codex", dotColor: Color.primary.opacity(0.75)),
    ChannelOption(id: "pi", labelZh: "Pi", labelEn: "Pi", dotColor: Color(red: 0.91, green: 0.28, blue: 0.56)),
]

private let EXTRA_CHANNEL_OPTIONS: [ChannelOption] = [
    ChannelOption(id: "gemini-cli", labelZh: "Gemini", labelEn: "Gemini", dotColor: Color(red: 0.16, green: 0.52, blue: 0.96)),
    ChannelOption(id: "opencode", labelZh: "OpenCode", labelEn: "OpenCode", dotColor: Color(red: 0.39, green: 0.40, blue: 0.95)),
    ChannelOption(id: "cline", labelZh: "Cline", labelEn: "Cline", dotColor: Color(red: 0.08, green: 0.64, blue: 0.46)),
]

private let HOST_OPTIONS: [ChannelOption] = [
    ChannelOption(id: "all", labelZh: "全入口", labelEn: "All", dotColor: nil),
    ChannelOption(id: "native", labelZh: "原生端", labelEn: "Native", dotColor: nil),
    ChannelOption(id: "orca", labelZh: "Orca", labelEn: "Orca", dotColor: .purple),
]

private struct BreathingDotView: NSViewRepresentable {
    let size: CGFloat
    let color: NSColor
    let animate: Bool

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        v.wantsLayer = true
        updateLayer(v)
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        updateLayer(nsView)
    }

    private func updateLayer(_ v: NSView) {
        guard let layer = v.layer else { return }
        layer.cornerRadius = size / 2.0
        layer.backgroundColor = color.cgColor
        let key = "ap.breathing"
        if animate {
            if layer.animation(forKey: key) == nil {
                let anim = CABasicAnimation(keyPath: "opacity")
                anim.fromValue = 1.0
                anim.toValue = 0.28
                anim.duration = 1.4
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer.add(anim, forKey: key)
            }
        } else {
            layer.removeAnimation(forKey: key)
            layer.opacity = 0.85
        }
    }
}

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

    private var isMinimal: Bool {
        model.snap?.settings.uiStyle == "minimal"
    }

    private var hasOrcaData: Bool {
        let orcaTok = model.agentAllHostsSummary.first(where: { $0.name == "orca" })?.stats.total ?? 0
        return orcaTok > 0 || model.selectedHost == "orca"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerBar
            channelPicker
            if hasOrcaData {
                hostPickerRow
            }

            if let snap = model.snap {
                topDualCards(snap)
                cacheHealthCard(snap)
                billingWindowsStrip(snap)
                if snap.bySource.count > 1 {
                    channelShareStrip(items: snap.bySource, total: snap.overall.total)
                }
                if let rl = snap.codexRateLimit,
                   (model.selectedSource == "all" || model.selectedSource == "codex") {
                    codexQuotaStrip(rl)
                }
                if let b = snap.budgetUsage, (b.dailyBudgetUsd > 0 || b.monthlyBudgetUsd > 0) {
                    budgetQuotaStrip(b)
                }
                if snap.settings.enableBridgeModule, let bridge = snap.geminiBridge, bridge.installed {
                    bridgeStatusStrip(bridge)
                }
                sessionsSection(snap)
            } else {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView(L10n.t("正在读取本机吞吐…", "Reading local telemetry…", model.lang)).controlSize(.small)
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
                .foregroundColor(isMinimal ? .primary : .accentColor)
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
                    Text(isActive ? "LIVE · \(lp.activeSessionsCount)" : L10n.t("空闲", "Idle", model.lang))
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
            .help(L10n.t("立即刷新", "Refresh Now", model.lang))

            Button(L10n.t("打开总览", "Overview", model.lang), action: onOpenDashboard)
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

    @ViewBuilder
    private func brandIconView(key: String, size: CGFloat) -> some View {
        if let img = AppIconResolver.shared.brandIconImage(for: key, minimal: isMinimal) {
            if img.isTemplate {
                Image(nsImage: img)
                    .renderingMode(.template)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .foregroundColor(.primary.opacity(0.85))
            } else {
                Image(nsImage: img)
                    .renderingMode(.original)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
                    .cornerRadius(size >= 13 ? 2.5 : 2)
            }
        }
    }

    private func channelDisplayName(_ id: String) -> String {
        if let opt = (CHANNEL_OPTIONS + EXTRA_CHANNEL_OPTIONS).first(where: { $0.id == id }) {
            return opt.label(model.lang)
        }
        return id.uppercased()
    }

    private var channelPicker: some View {
        let opts = visibleChannelOptions
        let compact = opts.count > 5
        let activeMap = Dictionary(uniqueKeysWithValues: model.allActiveBySource.map { ($0.channelId, $0) })
        return HStack(spacing: compact ? 2 : 3) {
            ForEach(opts) { opt in
                let selected = model.selectedSource == opt.id
                let activePulse = opt.id != "all" ? activeMap[opt.id] : nil
                let isChannelLive = activePulse != nil
                let tabHelp: String = {
                    guard let ap = activePulse else { return opt.label(model.lang) }
                    var parts: [String] = [
                        L10n.t("\(opt.label(model.lang)) 活跃中 · \(ap.activeSessionsCount) 会话", "\(opt.label(model.lang)) live · \(ap.activeSessionsCount) active", model.lang)
                    ]
                    if ap.liveSpeedTokPerSec > 0 {
                        var spd = "\(formatRatePerSec(ap.liveSpeedTokPerSec)) tok/s"
                        if ap.liveDecodeTokPerSec > 0 {
                            spd += L10n.t("（解码 \(formatRatePerSec(ap.liveDecodeTokPerSec)) tok/s）", " (decode \(formatRatePerSec(ap.liveDecodeTokPerSec)) tok/s)", model.lang)
                        }
                        parts.append(spd)
                    }
                    if ap.rpm1m > 0 {
                        parts.append("\(ap.rpm1m) RPM")
                    }
                    return parts.joined(separator: " · ")
                }()
                Button {
                    onSelectSource(opt.id)
                } label: {
                    HStack(spacing: compact ? 2.5 : 3.5) {
                        if opt.id != "all" {
                            brandIconView(key: opt.id, size: 12)
                        }
                        Text(opt.label(model.lang))
                            .font(.system(size: compact ? 10 : 11, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if isChannelLive {
                            BreathingDotView(
                                size: 5.0,
                                color: isMinimal ? NSColor.labelColor.withAlphaComponent(0.75) : NSColor.systemGreen,
                                animate: !isMinimal && model.isVisible
                            )
                            .frame(width: 5.0, height: 5.0)
                        }
                    }
                    .foregroundColor(selected ? (isMinimal ? .primary : .accentColor) : .secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(selected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                    .cornerRadius(6)
                    .shadow(color: selected ? Color.black.opacity(0.08) : .clear, radius: 1.5, y: 0.5)
                }
                .buttonStyle(.plain)
                .help(tabHelp)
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
            Text(L10n.t("入口", "Host", model.lang))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(.secondary)

            HStack(spacing: 2) {
                ForEach(HOST_OPTIONS) { opt in
                    let selected = model.selectedHost == opt.id
                    let tint: Color = opt.id == "orca" ? .purple : .accentColor
                    Button {
                        onSelectHost(opt.id)
                    } label: {
                        Text(opt.label(model.lang))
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
                Text(L10n.t("原生 \(nativePct)% · Orca \(orcaPct)%", "Native \(nativePct)% · Orca \(orcaPct)%", model.lang))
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
                    Text(L10n.t("今日吞吐", "Today's Tokens", model.lang))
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
                        .foregroundColor(isMinimal ? .primary : .accentColor)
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

            let isLiveSpeed = lp.liveSpeedTokPerSec > 0
            let showSpeed = isLiveSpeed ? lp.liveSpeedTokPerSec : ov.avgOutputTokPerSec
            let showTtft = lp.liveTtftSec > 0 ? lp.liveTtftSec : ov.avgTtftSec
            let activeSourcesLabel: String = {
                if model.selectedSource != "all" {
                    return channelDisplayName(model.selectedSource)
                }
                let names = lp.activeBySource.map { channelDisplayName($0.channelId) }
                if names.isEmpty { return "" }
                if names.count == 1 { return names[0] }
                return "\(names[0])+\(names.count - 1)"
            }()
            let speedCardTooltip: String = {
                var lines: [String] = []
                let scopeName = model.selectedSource == "all"
                    ? (lp.activeBySource.isEmpty ? L10n.t("全部渠道", "All Providers", model.lang) : lp.activeBySource.map { channelDisplayName($0.channelId) }.joined(separator: " / "))
                    : channelDisplayName(model.selectedSource)
                if isLiveSpeed {
                    let reqPart = lp.liveTimedReqs > 0 ? L10n.t(" · \(lp.liveTimedReqs) 次请求", " · \(lp.liveTimedReqs) reqs", model.lang) : ""
                    lines.append(L10n.t("来源：\(scopeName)（近 \(lp.liveSpeedWindow) 窗\(reqPart)）", "Source: \(scopeName) (\(lp.liveSpeedWindow) window\(reqPart))", model.lang))
                    lines.append(L10n.t("端到端速率：\(formatRatePerSec(lp.liveSpeedTokPerSec)) tok/s（含首字等待与思考）", "End-to-end: \(formatRatePerSec(lp.liveSpeedTokPerSec)) tok/s (incl. TTFT & thinking)", model.lang))
                    if lp.liveDecodeTokPerSec > 0 {
                        lines.append(L10n.t("纯解码速率：\(formatRatePerSec(lp.liveDecodeTokPerSec)) tok/s（首字后吐字速率）", "Pure decode: \(formatRatePerSec(lp.liveDecodeTokPerSec)) tok/s (post-TTFT)", model.lang))
                    }
                    if model.selectedSource == "all" && lp.activeBySource.count > 1 {
                        for ap in lp.activeBySource {
                            let sp = ap.liveSpeedTokPerSec > 0 ? "\(formatRatePerSec(ap.liveSpeedTokPerSec)) tok/s" : "-"
                            lines.append("· \(channelDisplayName(ap.channelId)): \(sp) (\(ap.activeSessionsCount)s)")
                        }
                    }
                } else {
                    lines.append(L10n.t("来源：\(scopeName) · 今日加权平均（已测 \(ov.timedReqs) 次）", "Source: \(scopeName) · Today weighted avg (\(ov.timedReqs) timed)", model.lang))
                }
                return lines.joined(separator: "\n")
            }()
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(isLiveSpeed ? L10n.t("实时生成速率", "Live Output Speed", model.lang) : L10n.t("平均生成速率", "Avg Output Speed", model.lang))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if isLiveSpeed && model.selectedSource == "all" && !activeSourcesLabel.isEmpty {
                        Text(activeSourcesLabel)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(isMinimal ? .secondary : .green)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background((isMinimal ? Color.primary : Color.green).opacity(0.1))
                            .clipShape(Capsule())
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    Text(showTtft > 0 ? String(format: "TTFT %.1fs", showTtft) : L10n.t("近15m波形", "15m Spark", model.lang))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor((showTtft > 0 && !isMinimal) ? .accentColor : .secondary)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(showSpeed > 0 ? formatRatePerSec(showSpeed) : "-")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor((isLiveSpeed && !isMinimal) ? .green : .primary)
                    Text("tok/s")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor((isLiveSpeed && !isMinimal) ? .green.opacity(0.85) : .secondary)
                    if isLiveSpeed && lp.liveDecodeTokPerSec > 0 && lp.liveDecodeTokPerSec > lp.liveSpeedTokPerSec * 1.15 {
                        Text(L10n.t("解码 \(formatRatePerSec(lp.liveDecodeTokPerSec))", "dec \(formatRatePerSec(lp.liveDecodeTokPerSec))", model.lang))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    } else if !isLiveSpeed && showSpeed > 0 {
                        Text(L10n.t("(今日均)", "(avg)", model.lang))
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary)
                    }
                }
                let tpmLine: String = {
                    if lp.totalTpm1m > 0 {
                        return "\(formatCompact(lp.totalTpm1m)) TPM · \(lp.rpm1m) RPM"
                    } else if lp.totalTpm5m > 0 {
                        return L10n.t("5m均 \(formatCompact(lp.totalTpm5m)) TPM · \(lp.reqs5m) reqs", "5m avg \(formatCompact(lp.totalTpm5m)) TPM · \(lp.reqs5m) reqs", model.lang)
                    } else {
                        return L10n.t("空闲 · 今日 \(ov.reqs) reqs", "Idle · \(ov.reqs) reqs today", model.lang)
                    }
                }()
                Text(tpmLine)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Sparkline15View(buckets: lp.recentMinutes15, isMinimal: isMinimal)
                    .frame(height: 18)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
            .background(cardBackground)
            .help(speedCardTooltip)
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
        let hitColor: Color = isMinimal ? .primary : (ov.cacheHitPct >= 85 ? Color(red: 0.08, green: 0.58, blue: 0.36) : (ov.cacheHitPct >= 50 ? .orange : .red))
        let cCache: Color = isMinimal ? Color.primary.opacity(0.62) : Color(red: 0.10, green: 0.68, blue: 0.45).opacity(0.85)
        let cIn: Color = isMinimal ? Color.primary.opacity(0.36) : Color.accentColor.opacity(0.75)
        let cOut: Color = isMinimal ? Color.primary.opacity(0.22) : Color.indigo.opacity(0.65)
        let cReas: Color = isMinimal ? Color.primary.opacity(0.13) : Color.orange.opacity(0.75)

        return VStack(alignment: .leading, spacing: 5.5) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.t("缓存效率", "Cache Hit", model.lang))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Text(String(format: "%.1f%%", ov.cacheHitPct))
                    .font(.system(size: 15.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(hitColor)
                Spacer()
                Text(String(format: L10n.t("缓存省 $%.2f", "Saved $%.2f", model.lang), ov.estCacheSavedUsd))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(isMinimal ? .secondary : Color(red: 0.08, green: 0.55, blue: 0.34))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isMinimal ? Color.primary.opacity(0.05) : Color.green.opacity(0.09))
                    .cornerRadius(5)
            }

            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    if ov.total > 0 {
                        Rectangle().fill(cCache).frame(width: max(2, geo.size.width * crFrac))
                        Rectangle().fill(cIn).frame(width: max(2, geo.size.width * inFrac))
                        if visOut > 0 {
                            Rectangle().fill(cOut).frame(width: max(2, geo.size.width * outFrac))
                        }
                        if ov.reasoning > 0 {
                            Rectangle().fill(cReas).frame(width: max(2, geo.size.width * reasFrac))
                        }
                    } else {
                        Rectangle().fill(Color.secondary.opacity(0.18))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 5.5)

            HStack(spacing: ov.reasoning > 0 ? 7 : 10) {
                legendDot(color: cCache, label: L10n.t("缓存读", "Cache", model.lang), value: formatCompact(ov.cacheRead))
                legendDot(color: cIn, label: L10n.t("新输入", "In", model.lang), value: formatCompact(ov.input))
                legendDot(color: cOut, label: L10n.t("输出", "Out", model.lang), value: formatCompact(ov.output))
                if ov.reasoning > 0 {
                    legendDot(color: cReas, label: L10n.t("思考", "Think", model.lang), value: "\(formatCompact(ov.reasoning))")
                        .help(String(format: L10n.t("思考/推理 Token 占总输出 %.1f%%", "Reasoning tokens: %.1f%% of output", model.lang), ov.reasoningPct))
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
                title: L10n.t("5h 滚动窗", "5h Window", model.lang),
                accent: isMinimal ? .primary : .accentColor,
                stats: w5.stats,
                resetsInSec: w5.resetsInSec,
                oldestTurnAt: w5.oldestTurnAt
            )
            Divider()
                .frame(height: 36)
            billingBlockHalf(
                title: L10n.t("7d 滚动窗", "7d Window", model.lang),
                accent: isMinimal ? .secondary : Color.primary.opacity(0.72),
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
        let resetText = stats.reqs > 0 ? L10n.t("\(formatCountdown(resetsInSec))回落", "rolls in \(formatCountdown(resetsInSec))", model.lang) : L10n.t("空窗", "Empty", model.lang)
        let tip = oldestTurnAt.map { L10n.t("\(title) 最早记录: \($0)", "\(title) oldest turn: \($0)", model.lang) } ?? L10n.t("\(title) 暂无消耗", "No usage in \(title)", model.lang)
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
                    let ek = AppIconResolver.shared.engineKey(forSource: item.name)
                    HStack(spacing: 4) {
                        if !ek.isEmpty {
                            brandIconView(key: ek, size: 11)
                        }
                        Text("\(info.short) \(pct)%")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.05))
                    .foregroundColor(.primary.opacity(0.82))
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
                Text(hasLive
                     ? L10n.t("活跃 & 最近会话（点击查看逐轮曲线）", "Active & Recent Sessions (Click to inspect)", model.lang)
                     : L10n.t("今日最近会话 & 上下文水位（点击下钻）", "Today's Sessions & Context (Click to inspect)", model.lang))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(L10n.t("\(snap.overall.sessions) 会话", "\(snap.overall.sessions) sessions", model.lang))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }

            if rows.isEmpty {
                HStack {
                    Spacer()
                    Text(L10n.t("该渠道今日暂无会话记录", "No sessions for this channel today", model.lang))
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
        let ek = AppIconResolver.shared.engineKey(forSource: s.source)
        let hasWindow = s.contextWindow > 0
        let ratio = hasWindow ? min(1.0, Double(s.activeContextTokens) / Double(s.contextWindow)) : 0.0
        let isCrit = hasWindow ? (ratio >= 0.85) : (s.activeContextTokens >= critTh)
        let isWarn = hasWindow ? (ratio >= 0.70) : (s.activeContextTokens >= warnTh)
        let ctxColor: Color = isCrit ? .red : (isWarn ? .orange : (isMinimal ? Color.primary.opacity(0.72) : .accentColor))
        let heading = (s.project != "(无工作区)" && !s.project.isEmpty) ? "\(s.project) · \(s.title)" : s.title
        let pctPart = hasWindow ? "\(Int((ratio * 100.0).rounded()))% · " : ""

        return Button {
            onOpenSession(s.conversationId)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5.5) {
                    if s.isLive {
                        Circle().fill(Color.green).frame(width: 5.5, height: 5.5)
                    }
                    if !ek.isEmpty {
                        brandIconView(key: ek, size: 13)
                    }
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
                            Capsule().fill(ctxColor.opacity(0.82))
                                .frame(width: max(3, geo.size.width * ratio))
                        }
                    }
                    .frame(height: 3.5)

                    Text(String(format: L10n.t("%@ · %@命中 %.0f%% · %@", "%@ · %@Hit %.0f%% · %@", model.lang), style.short, pctPart, s.cacheHitPct, formatCompact(s.total)))
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6.5)
            .background(cardBackground)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Codex Official Rate Limits & Offline Budget Strips

    private func codexQuotaStrip(_ rl: CodexRateLimitSnapshot) -> some View {
        let p5 = rl.primaryUsedPct.map { Int($0.rounded()) }
        let p7 = rl.secondaryUsedPct.map { Int($0.rounded()) }
        let maxPct = max(p5 ?? 0, p7 ?? 0)
        let pctColor: Color = maxPct >= 85 ? .red : (maxPct >= 70 ? .orange : .primary)
        let planBadge = (rl.planType?.isEmpty == false) ? rl.planType!.uppercased() : nil
        let tipParts: [String] = [
            p5.map { "5h: \($0)%" },
            p7.map { "7d: \($0)%" },
            rl.creditsBalance.map { "Credits: \($0)" },
            rl.observedAtText.isEmpty ? nil : L10n.t("本地日志采集于 \(rl.observedAtText)", "Local log at \(rl.observedAtText)", model.lang),
        ].compactMap { $0 }

        return HStack(spacing: 6) {
            brandIconView(key: "codex", size: 12)
            Text(L10n.t("Codex 官方额度", "Codex Quota", model.lang))
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.primary)
            if let pb = planBadge {
                Text(pb)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06))
                    .cornerRadius(4)
            }
            Spacer()
            if let v5 = p5 {
                Text("5h \(v5)%")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(v5 >= 85 ? .red : (v5 >= 70 ? .orange : pctColor))
            }
            if let v7 = p7 {
                Text("7d \(v7)%")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(v7 >= 85 ? .red : (v7 >= 70 ? .orange : .secondary))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5.5)
        .background(cardBackground)
        .help(tipParts.joined(separator: " · "))
    }

    private func budgetQuotaStrip(_ b: BudgetUsageSnapshot) -> some View {
        let useDaily = b.dailyBudgetUsd > 0
        let spent = useDaily ? b.todayCostUsd : b.monthCostUsd
        let cap = useDaily ? b.dailyBudgetUsd : b.monthlyBudgetUsd
        let pct = cap > 0 ? min(999, Int(((spent / cap) * 100.0).rounded())) : 0
        let color: Color = pct >= 85 ? .red : (pct >= 70 ? .orange : .primary)
        let title = useDaily ? L10n.t("今日预算", "Daily Budget", model.lang) : L10n.t("本月预算", "Monthly Budget", model.lang)
        return Button(action: onOpenSettings) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.primary)
                Spacer()
                Text(String(format: "$%.2f / $%.0f (%d%%)", spent, cap, pct))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(color)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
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
            statusLabel = L10n.t("\(bridge.needsAttentionCount) 待确认", "\(bridge.needsAttentionCount) attention", model.lang)
        case "offline":
            dotColor = .red
            statusLabel = L10n.t("守护离线", "Offline", model.lang)
        case "degraded":
            dotColor = .orange
            statusLabel = (bridge.health?.geminiResponsive == false)
                ? L10n.t("Gemini 卡死", "Unresponsive", model.lang)
                : L10n.t("运行受限", "Degraded", model.lang)
        default:
            dotColor = .green
            statusLabel = bridge.activeSlots > 0 ? L10n.t("运行中", "Running", model.lang) : L10n.t("就绪", "Ready", model.lang)
        }

        return HStack(spacing: 6) {
            Button(action: onOpenBridge) {
                HStack(spacing: 6) {
                    brandIconView(key: "gemini-cli", size: 12)
                    Text("Gemini Bridge")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.primary)
                    Text(L10n.t("槽位 \(bridge.activeSlots)/\(bridge.maxParallelTasks)", "Slots \(bridge.activeSlots)/\(bridge.maxParallelTasks)", model.lang))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.accentColor.opacity(0.12))
                        .cornerRadius(4)
                    if bridge.queuedCount > 0 {
                        Text(L10n.t("排队 \(bridge.queuedCount)", "Q \(bridge.queuedCount)", model.lang))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    if let cur = bridge.usageQuota?.currentUsagePct {
                        Text(L10n.t("额度 \(cur)%", "Quota \(cur)%", model.lang))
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
                Button(L10n.t("去 Gemini", "Open Gemini", model.lang), action: onFocusGemini)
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
        let diagCount = model.snap?.alerts.count ?? 0
        let diagFg: Color = diagCount > 0 ? (isMinimal ? .primary : Color(red: 0.72, green: 0.42, blue: 0.05)) : .secondary
        let diagBg: Color = diagCount > 0 ? (isMinimal ? Color.primary.opacity(0.07) : Color.orange.opacity(0.13)) : Color.primary.opacity(0.05)
        return HStack(spacing: 8) {
            Button(action: onOpenAlerts) {
                HStack(spacing: 4) {
                    Image(systemName: diagCount > 0 ? "info.circle" : "checkmark.circle")
                        .font(.system(size: 10.5))
                    Text(diagCount > 0
                         ? L10n.t("诊断建议 \(diagCount)", "\(diagCount) Hints", model.lang)
                         : L10n.t("状态正常", "Healthy", model.lang))
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundColor(diagFg)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(diagBg)
                .cornerRadius(6)
            }
            .buttonStyle(.plain)

            if let snap = model.snap {
                Text(String(snap.generatedAt.suffix(8)))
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
            .help(L10n.t("设置", "Settings", model.lang))

            Button(action: onOpenGitHub) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help(AppInfo.repoURL)

            Button(L10n.t("退出", "Quit", model.lang), action: onQuit)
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
        case "codex": return ("Codex", Color.primary.opacity(0.78))
        case "codex-orca": return ("Codex Orca", Color.primary.opacity(0.65))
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
    var isMinimal: Bool = false

    var body: some View {
        let vals = buckets.isEmpty ? [Int64](repeating: 0, count: 15) : buckets
        let maxVal = max(1, vals.max() ?? 1)
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<vals.count, id: \.self) { idx in
                    let v = vals[idx]
                    let frac = v > 0 ? max(0.14, Double(v) / Double(maxVal)) : 0.08
                    let isRecent = idx >= vals.count - 3
                    let barColor: Color = v > 0
                        ? (isMinimal
                           ? Color.primary.opacity(isRecent ? 0.72 : 0.32)
                           : (isRecent ? Color.green : Color.accentColor.opacity(0.65)))
                        : Color.primary.opacity(0.10)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(barColor)
                        .frame(height: max(2, geo.size.height * frac))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }
}
