import AgyPulseCore
import AppKit

final class PopoverViewController: NSViewController {
    var onOpenDashboard: (() -> Void)?
    var onOpenAlerts: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onQuit: (() -> Void)?

    private let totalLabel = NSTextField(labelWithString: "-")
    private let subMetricsLabel = NSTextField(labelWithString: "加载中…")
    private let liveRateLabel = NSTextField(labelWithString: "近 1m: - · 近 5m: -")
    private let costLabel = NSTextField(labelWithString: "等效 API: -")
    private let alertButton = NSButton(title: "预警: 0", target: nil, action: nil)
    private let activeStack = NSStackView()
    private let updatedLabel = NSTextField(labelWithString: "")

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 390))
        root.wantsLayer = true
        self.view = root

        let outer = NSStackView()
        outer.orientation = .vertical
        outer.alignment = .leading
        outer.spacing = 10
        outer.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(outer)

        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            outer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            outer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            outer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
        ])

        // Header row
        let header = NSStackView()
        header.orientation = .horizontal
        header.distribution = .fill
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = NSTextField(labelWithString: "AGY Pulse")
        titleLbl.font = NSFont.systemFont(ofSize: 15, weight: .bold)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let refreshBtn = NSButton(title: "↻", target: self, action: #selector(handleRefresh))
        refreshBtn.bezelStyle = .rounded
        refreshBtn.controlSize = .small

        let openBtn = NSButton(title: "主大盘", target: self, action: #selector(handleOpen))
        openBtn.bezelStyle = .rounded
        openBtn.controlSize = .small
        openBtn.keyEquivalent = "\r"

        header.addArrangedSubview(titleLbl)
        header.addArrangedSubview(spacer)
        header.addArrangedSubview(refreshBtn)
        header.addArrangedSubview(openBtn)
        outer.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true

        // Today KPI Card
        let kpiBox = makeCardBox()
        let kpiStack = NSStackView()
        kpiStack.orientation = .vertical
        kpiStack.alignment = .leading
        kpiStack.spacing = 4
        kpiStack.translatesAutoresizingMaskIntoConstraints = false

        let todayTitle = NSTextField(labelWithString: "今日全渠道吞吐 (AGY + Orca + Claude + Codex)")
        todayTitle.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        todayTitle.textColor = .secondaryLabelColor

        totalLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 24, weight: .bold)
        subMetricsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        subMetricsLabel.textColor = .secondaryLabelColor

        costLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        costLabel.textColor = .systemBlue

        kpiStack.addArrangedSubview(todayTitle)
        kpiStack.addArrangedSubview(totalLabel)
        kpiStack.addArrangedSubview(subMetricsLabel)
        kpiStack.addArrangedSubview(costLabel)
        kpiBox.contentView?.addSubview(kpiStack)
        if let cv = kpiBox.contentView {
            NSLayoutConstraint.activate([
                kpiStack.topAnchor.constraint(equalTo: cv.topAnchor, constant: 8),
                kpiStack.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 10),
                kpiStack.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -10),
                kpiStack.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -8),
            ])
        }
        outer.addArrangedSubview(kpiBox)
        kpiBox.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true

        // Live pulse + alerts row
        let liveRow = NSStackView()
        liveRow.orientation = .horizontal
        liveRow.alignment = .centerY
        liveRow.spacing = 8

        liveRateLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        liveRateLabel.textColor = .systemGreen

        let liveSpacer = NSView()
        liveSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        alertButton.target = self
        alertButton.action = #selector(handleAlerts)
        alertButton.bezelStyle = .rounded
        alertButton.controlSize = .small

        liveRow.addArrangedSubview(liveRateLabel)
        liveRow.addArrangedSubview(liveSpacer)
        liveRow.addArrangedSubview(alertButton)
        outer.addArrangedSubview(liveRow)
        liveRow.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true

        // Active sessions section
        let sessHead = NSTextField(labelWithString: "近 2 分钟活跃会话 & 上下文水位")
        sessHead.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        sessHead.textColor = .secondaryLabelColor
        outer.addArrangedSubview(sessHead)

        activeStack.orientation = .vertical
        activeStack.alignment = .leading
        activeStack.spacing = 6
        activeStack.translatesAutoresizingMaskIntoConstraints = false
        outer.addArrangedSubview(activeStack)
        activeStack.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true

        let flexSpacer = NSView()
        flexSpacer.setContentHuggingPriority(.defaultLow, for: .vertical)
        outer.addArrangedSubview(flexSpacer)

        // Footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY

        updatedLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        updatedLabel.textColor = .tertiaryLabelColor

        let footSpacer = NSView()
        footSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let quitBtn = NSButton(title: "退出", target: self, action: #selector(handleQuit))
        quitBtn.bezelStyle = .inline
        quitBtn.isBordered = false
        quitBtn.font = NSFont.systemFont(ofSize: 11.5)
        quitBtn.contentTintColor = .secondaryLabelColor

        footer.addArrangedSubview(updatedLabel)
        footer.addArrangedSubview(footSpacer)
        footer.addArrangedSubview(quitBtn)
        outer.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: outer.widthAnchor).isActive = true
    }

    func update(with snap: DashboardPayload) {
        let ov = snap.overall
        let pulse = snap.livePulse
        totalLabel.stringValue = "\(formatCompact(ov.total))  (\(ov.reqs) reqs)"
        subMetricsLabel.stringValue = String(
            format: "缓存命中 %.1f%% · 输出 %@ · 工具 %d 次",
            ov.cacheHitPct,
            formatCompact(ov.output),
            ov.toolCalls
        )
        costLabel.stringValue = String(
            format: "等效 API $%.2f（缓存省 $%.2f）",
            ov.estCostUsd,
            ov.estCacheSavedUsd
        )

        if pulse.reqs5m > 0 {
            liveRateLabel.stringValue = "⚡ 1m: \(formatCompact(pulse.tokensPerMin1m))/m · 5m: \(formatCompact(pulse.tokensPerMin5m))/m"
            liveRateLabel.textColor = .systemGreen
        } else {
            liveRateLabel.stringValue = "空闲 · 近 5m 无新请求"
            liveRateLabel.textColor = .secondaryLabelColor
        }

        let alertCnt = snap.alerts.count
        alertButton.title = alertCnt > 0 ? "⚠ 预警 \(alertCnt)" : "✓ 无预警"
        alertButton.contentTintColor = alertCnt > 0 ? .systemOrange : .secondaryLabelColor

        for v in activeStack.arrangedSubviews {
            activeStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }

        if pulse.activeSessions.isEmpty {
            let empty = NSTextField(labelWithString: "暂无正在运行的会话（有写入时 1–2 秒内自动显示）")
            empty.font = NSFont.systemFont(ofSize: 11.5)
            empty.textColor = .tertiaryLabelColor
            activeStack.addArrangedSubview(empty)
        } else {
            for sess in pulse.activeSessions.prefix(4) {
                let row = makeActiveSessionRow(sess)
                activeStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: activeStack.widthAnchor).isActive = true
            }
        }

        updatedLabel.stringValue = "更新 \(snap.generatedAt.suffix(8)) · \(snap.trackedFiles) 日志"
    }

    private func makeActiveSessionRow(_ s: ActiveSessionPulse) -> NSView {
        let container = NSStackView()
        container.orientation = .vertical
        container.alignment = .leading
        container.spacing = 2

        let top = NSStackView()
        top.orientation = .horizontal
        top.alignment = .centerY

        let name = NSTextField(labelWithString: "[\(s.source)] \(s.project) · \(s.title)")
        name.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        name.lineBreakMode = .byTruncatingTail
        name.maximumNumberOfLines = 1
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let sp = NSView()
        sp.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let ctxLbl = NSTextField(labelWithString: "\(formatCompact(s.activeContextTokens)) / \(formatCompact(s.contextWindow))")
        ctxLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        if s.activeContextTokens >= 250_000 {
            ctxLbl.textColor = .systemRed
        } else if s.activeContextTokens >= 150_000 {
            ctxLbl.textColor = .systemOrange
        } else {
            ctxLbl.textColor = .secondaryLabelColor
        }

        top.addArrangedSubview(name)
        top.addArrangedSubview(sp)
        top.addArrangedSubview(ctxLbl)

        let bar = NSProgressIndicator()
        bar.isIndeterminate = false
        bar.minValue = 0
        bar.maxValue = Double(max(1, s.contextWindow))
        bar.doubleValue = min(Double(s.contextWindow), Double(s.activeContextTokens))
        bar.controlSize = .small
        bar.style = .bar

        container.addArrangedSubview(top)
        container.addArrangedSubview(bar)
        top.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        bar.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        return container
    }

    private func makeCardBox() -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 10
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = NSSize(width: 0, height: 0)
        return box
    }

    @objc private func handleOpen() { onOpenDashboard?() }
    @objc private func handleAlerts() { onOpenAlerts?() }
    @objc private func handleRefresh() { onRefresh?() }
    @objc private func handleQuit() { onQuit?() }
}
