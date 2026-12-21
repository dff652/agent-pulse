import AgentPulseCore
import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate {
    private let store = TelemetryStore()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let popoverVC = PopoverViewController()

    private var mainWindow: NSWindow?
    private var webView: WKWebView?
    private var webLoaded = false

    // Active UI filter state mirrored for automatic FSEvents live push
    private var currentRange: TimeRange = .today
    private var currentDate: String? = nil
    private var currentStartDate: String? = nil
    private var currentEndDate: String? = nil
    private var currentSource: String = "all"
    private var currentHost: String = "all"
    private var popoverSource: String = "all"
    private var popoverHost: String = "all"
    private var pendingTabToOpen: String? = nil
    private var pendingDrilldownCid: String? = nil

    private let bgQueue = DispatchQueue(label: "io.agentpulse.compute", qos: .userInitiated)
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()
        setupStatusBar()
        setupMainWindow()

        // Fast 2-stage startup: recent 24h pops in <300ms, then backfill full history + FSEvents
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let fastCutoff = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 - 3600
            _ = self.store.refreshIncremental(minMtime: fastCutoff)
            self.pushLiveUpdate()

            _ = self.store.refreshIncremental()
            self.pushLiveUpdate()
            self.store.startWatching { [weak self] in
                self?.pushLiveUpdate()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stopWatching()
    }

    // MARK: - Launch at Login (macOS 13+ native SMAppService)

    private func isLaunchAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Silently ignore if running unsigned from .build; works cleanly from /Applications/AgentPulse.app
        }
    }

    // MARK: - Status Bar & Popover

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: AppInfo.name)
            btn.imagePosition = .imageLeading
            btn.title = " Pulse"
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            btn.action = #selector(togglePopover(_:))
            btn.target = self
        }

        popoverVC.onOpenDashboard = { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow()
        }
        popoverVC.onOpenAlerts = { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow(selectTab: "alerts")
        }
        popoverVC.onOpenSettings = { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow(selectTab: "settings")
        }
        popoverVC.onOpenBridge = { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow(selectTab: "bridge")
        }
        popoverVC.onFocusGemini = { [weak self] in
            self?.popover.performClose(nil)
            self?.focusGeminiApp()
        }
        popoverVC.onOpenSession = { [weak self] cid in
            self?.popover.performClose(nil)
            self?.showMainWindow(selectTab: "sessions", drilldownCid: cid)
        }
        popoverVC.onSelectSource = { [weak self] src in
            guard let self = self else { return }
            self.popoverSource = src
            self.bgQueue.async {
                self.pushLiveUpdate()
            }
        }
        popoverVC.onSelectHost = { [weak self] host in
            guard let self = self else { return }
            self.popoverHost = host
            self.bgQueue.async {
                self.pushLiveUpdate()
            }
        }
        popoverVC.onSelectChannelPair = { [weak self] src, host in
            guard let self = self else { return }
            self.popoverSource = src
            self.popoverHost = host
            self.bgQueue.async {
                self.pushLiveUpdate()
            }
        }
        popoverVC.onOpenGitHub = { [weak self] in
            self?.popover.performClose(nil)
            if let url = URL(string: AppInfo.repoURL) {
                NSWorkspace.shared.open(url)
            }
        }
        popoverVC.onRefresh = { [weak self] in
            self?.bgQueue.async {
                _ = self?.store.refreshIncremental()
                self?.pushLiveUpdate()
            }
        }
        popoverVC.onQuit = {
            NSApp.terminate(nil)
        }

        popover.contentViewController = popoverVC
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 416, height: 668)
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let btn = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            bgQueue.async { [weak self] in
                self?.pushLiveUpdate()
            }
        }
    }

    // MARK: - Main Window & WKWebView

    private func setupMainWindow() {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "agentPulse")

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = self
        self.webView = wv

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(AppInfo.name) v\(AppInfo.version) · 全渠道 AI Coding Agent 吞吐监控台"
        win.minSize = NSSize(width: 920, height: 640)
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = wv
        self.mainWindow = win

        loadDashboardHTML()
        showMainWindow()
    }

    private func loadDashboardHTML() {
        let htmlURL = resolveDashboardHTMLURL()
        if let url = htmlURL, let html = try? String(contentsOf: url, encoding: .utf8) {
            webView?.loadHTMLString(html, baseURL: url.deletingLastPathComponent())
        } else {
            webView?.loadHTMLString("<h2>dashboard.html resource not found</h2>", baseURL: nil)
        }
    }

    private func resolveDashboardHTMLURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "dashboard", withExtension: "html") {
            return bundled
        }
        #if SWIFT_PACKAGE
        if let mod = Bundle.module.url(forResource: "dashboard", withExtension: "html") {
            return mod
        }
        #endif
        let fallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Sources/AgentPulseApp/Resources/dashboard.html")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    private func showMainWindow(selectTab: String? = nil, drilldownCid: String? = nil) {
        NSApp.setActivationPolicy(.regular)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let tab = selectTab {
            if webLoaded {
                webView?.evaluateJavaScript("window.switchTab && window.switchTab('\(tab)');")
            } else {
                pendingTabToOpen = tab
            }
        }
        if let cid = drilldownCid {
            let escaped = cid.replacingOccurrences(of: "'", with: "\\'")
            if webLoaded {
                webView?.evaluateJavaScript("window.openDrilldown && window.openDrilldown('\(escaped)');")
            } else {
                pendingDrilldownCid = cid
            }
        }
        bgQueue.async { [weak self] in
            self?.pushLiveUpdate()
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webLoaded = true
        if let tab = pendingTabToOpen {
            pendingTabToOpen = nil
            webView.evaluateJavaScript("window.switchTab && window.switchTab('\(tab)');")
        }
        if let cid = pendingDrilldownCid {
            pendingDrilldownCid = nil
            let escaped = cid.replacingOccurrences(of: "'", with: "\\'")
            webView.evaluateJavaScript("window.openDrilldown && window.openDrilldown('\(escaped)');")
        }
        bgQueue.async { [weak self] in
            self?.pushLiveUpdate()
        }
    }

    // MARK: - Live Push

    private func pushLiveUpdate() {
        let loginEnabled = isLaunchAtLoginEnabled()
        let todayAllSnap = store.snapshot(range: .today, sourceFilter: "all", hostFilter: "all", launchAtLogin: loginEnabled)
        let popoverAgentAllHostsSnap: DashboardPayload
        if popoverSource == "all" {
            popoverAgentAllHostsSnap = todayAllSnap
        } else {
            popoverAgentAllHostsSnap = store.snapshot(range: .today, sourceFilter: popoverSource, hostFilter: "all", launchAtLogin: loginEnabled)
        }
        let popoverSnap: DashboardPayload
        if popoverHost == "all" {
            popoverSnap = popoverAgentAllHostsSnap
        } else {
            popoverSnap = store.snapshot(range: .today, sourceFilter: popoverSource, hostFilter: popoverHost, launchAtLogin: loginEnabled)
        }

        let viewSnap: DashboardPayload
        if currentRange == .today && currentDate == nil && currentStartDate == nil && currentEndDate == nil && currentSource == "all" && currentHost == "all" {
            viewSnap = todayAllSnap
        } else {
            viewSnap = store.snapshot(
                range: currentRange,
                dateString: currentDate,
                startDate: currentStartDate,
                endDate: currentEndDate,
                sourceFilter: currentSource,
                hostFilter: currentHost,
                launchAtLogin: loginEnabled
            )
        }

        let jsonStr: String?
        if let data = try? encoder.encode(viewSnap), let s = String(data: data, encoding: .utf8) {
            jsonStr = s
        } else {
            jsonStr = nil
        }

        let selectedPopSrc = popoverSource
        let selectedPopHost = popoverHost
        let todayAllSources = Array(Set(todayAllSnap.bySource.map { $0.name } + todayAllSnap.billingWindows.window7d.stats.sources))
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateStatusBarTitle(todayAllSnap)
            self.popoverVC.update(
                with: popoverSnap,
                agentAllHostsSummary: popoverAgentAllHostsSnap.byHost,
                todayAllSources: todayAllSources,
                selectedSource: selectedPopSrc,
                selectedHost: selectedPopHost
            )
            if self.webLoaded, self.mainWindow?.isVisible == true, let jsPayload = jsonStr {
                self.webView?.evaluateJavaScript("window.__pulseReceiveStats && window.__pulseReceiveStats(\(jsPayload));")
            }
        }
    }

    private func updateStatusBarTitle(_ snap: DashboardPayload) {
        guard let btn = statusItem.button else { return }
        let mode = snap.settings.menuBarMode
        let pulse = snap.livePulse
        switch mode {
        case "icon_only":
            btn.title = ""
        case "cost":
            btn.title = String(format: " $%.1f", snap.overall.estCostUsd)
        case "live_tpm":
            if pulse.totalTpm1m > 0 {
                btn.title = " \(formatCompact(pulse.totalTpm1m)) TPM · \(pulse.activeSessionsCount)"
            } else if pulse.totalTpm5m > 0 {
                btn.title = " \(formatCompact(pulse.totalTpm5m)) TPM"
            } else {
                btn.title = " \(formatCompact(snap.overall.total))"
            }
        case "output_tps":
            let speed = pulse.liveSpeedTokPerSec > 0 ? pulse.liveSpeedTokPerSec : snap.overall.avgOutputTokPerSec
            if speed > 0 {
                btn.title = " \(formatRatePerSec(speed)) tok/s"
            } else {
                btn.title = " 0 tok/s"
            }
        default: // "throughput" — show real model output tok/s when active, today's total when idle
            if pulse.activeSessionsCount > 0 {
                let speed = pulse.liveSpeedTokPerSec > 0 ? pulse.liveSpeedTokPerSec : snap.overall.avgOutputTokPerSec
                if speed > 0 {
                    btn.title = " \(formatRatePerSec(speed)) tok/s · \(pulse.activeSessionsCount)"
                } else if pulse.totalTpm1m > 0 {
                    btn.title = " \(formatCompact(pulse.totalTpm1m)) TPM · \(pulse.activeSessionsCount)"
                } else {
                    btn.title = " \(formatCompact(snap.overall.total))"
                }
            } else {
                btn.title = " \(formatCompact(snap.overall.total))"
            }
        }
        if mode != "icon_only", let bridge = snap.geminiBridge, bridge.installed {
            if bridge.needsAttentionCount > 0 {
                btn.title += " ⚠\(bridge.needsAttentionCount)"
            } else if bridge.health?.geminiResponsive == false {
                btn.title += " ⚠"
            }
        }
    }

    // MARK: - WKScriptMessageHandler Bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "agentPulse",
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else {
            return
        }

        switch action {
        case "getStats":
            let rStr = (body["range"] as? String) ?? "today"
            let dStr = (body["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sDate = (body["startDate"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let eDate = (body["endDate"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sStr = (body["source"] as? String) ?? "all"
            let hStr = (body["host"] as? String) ?? "all"
            let force = (body["force"] as? Bool) ?? false

            currentRange = TimeRange(rawValue: rStr) ?? .today
            currentDate = (dStr?.isEmpty == false) ? dStr : nil
            currentStartDate = (sDate?.isEmpty == false) ? sDate : nil
            currentEndDate = (eDate?.isEmpty == false) ? eDate : nil
            currentSource = sStr
            currentHost = hStr

            bgQueue.async { [weak self] in
                guard let self = self else { return }
                if force { _ = self.store.refreshIncremental() }
                self.pushLiveUpdate()
            }

        case "getDrilldown":
            guard let cid = body["conversationId"] as? String, !cid.isEmpty else { return }
            bgQueue.async { [weak self] in
                guard let self = self,
                      let detail = self.store.sessionDrilldown(conversationId: cid),
                      let data = try? self.encoder.encode(detail),
                      let jsStr = String(data: data, encoding: .utf8) else {
                    return
                }
                DispatchQueue.main.async {
                    self.webView?.evaluateJavaScript("window.__pulseReceiveDrilldown && window.__pulseReceiveDrilldown(\(jsStr));")
                }
            }

        case "saveSettings":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.store.settingsStore.update { s in
                    if let m = body["menuBarMode"] as? String { s.menuBarMode = m }
                    if let w = (body["contextWarnThreshold"] as? NSNumber)?.int64Value { s.contextWarnThreshold = w }
                    if let c = (body["contextCriticalThreshold"] as? NSNumber)?.int64Value { s.contextCriticalThreshold = c }
                    if let d = (body["cacheCliffDropPct"] as? NSNumber)?.doubleValue { s.cacheCliffDropPct = d }
                    if let a = (body["activeAlertWindowMinutes"] as? NSNumber)?.intValue { s.activeAlertWindowMinutes = a }
                }
                self.pushLiveUpdate()
            }

        case "setLaunchAtLogin":
            if let enabled = body["enabled"] as? Bool {
                setLaunchAtLogin(enabled)
                bgQueue.async { [weak self] in self?.pushLiveUpdate() }
            }

        case "muteAlert":
            if let aid = body["alertId"] as? String, !aid.isEmpty {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    self.store.settingsStore.update { s in
                        if !s.mutedAlertIds.contains(aid) {
                            s.mutedAlertIds.append(aid)
                        }
                    }
                    self.pushLiveUpdate()
                }
            }

        case "clearMutedAlerts":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.store.settingsStore.update { $0.mutedAlertIds.removeAll() }
                self.pushLiveUpdate()
            }

        case "savePricingRules":
            if let arr = body["rules"] as? [[String: Any]] {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    var map: [String: ModelPrice] = [:]
                    for row in arr {
                        guard let prefix = (row["prefix"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !prefix.isEmpty else { continue }
                        let inp = (row["input_per_million"] as? NSNumber)?.doubleValue ?? 1.5
                        let cr = (row["cache_read_per_million"] as? NSNumber)?.doubleValue ?? 0.15
                        let cw = (row["cache_write_per_million"] as? NSNumber)?.doubleValue ?? inp
                        let outp = (row["output_per_million"] as? NSNumber)?.doubleValue ?? 10.0
                        let win = (row["context_window"] as? NSNumber)?.int64Value ?? 1_000_000
                        map[prefix] = ModelPrice(
                            inputPerMillion: max(0, inp),
                            cacheReadPerMillion: max(0, cr),
                            cacheWritePerMillion: max(0, cw),
                            outputPerMillion: max(0, outp),
                            contextWindow: max(10_000, win)
                        )
                    }
                    self.store.pricing.saveOverrides(map)
                    self.pushLiveUpdate()
                }
            }

        case "resetPricingDefaults":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.store.pricing.resetToDefaults()
                self.pushLiveUpdate()
            }

        case "exportCSV":
            let r = TimeRange(rawValue: (body["range"] as? String) ?? "today") ?? .today
            let d = (body["date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let sd = (body["startDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let ed = (body["endDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let s = (body["source"] as? String) ?? "all"
            let h = (body["host"] as? String) ?? "all"
            let suffix = (sd != nil && ed != nil) ? (sd == ed ? sd! : "\(sd!)_to_\(ed!)") : (d ?? r.rawValue)
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let csv = self.store.exportSessionsCSV(range: r, dateString: d, startDate: sd, endDate: ed, sourceFilter: s, hostFilter: h)
                DispatchQueue.main.async {
                    self.saveWithPanel(
                        defaultName: "agent-pulse-\(suffix).csv",
                        content: Data(csv.utf8),
                        contentType: .commaSeparatedText
                    )
                }
            }

        case "exportJSON":
            let r = TimeRange(rawValue: (body["range"] as? String) ?? "today") ?? .today
            let d = (body["date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let sd = (body["startDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let ed = (body["endDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let s = (body["source"] as? String) ?? "all"
            let h = (body["host"] as? String) ?? "all"
            let suffix = (sd != nil && ed != nil) ? (sd == ed ? sd! : "\(sd!)_to_\(ed!)") : (d ?? r.rawValue)
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let snap = self.store.snapshot(range: r, dateString: d, startDate: sd, endDate: ed, sourceFilter: s, hostFilter: h)
                let pretty = JSONEncoder()
                pretty.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                guard let data = try? pretty.encode(snap) else { return }
                DispatchQueue.main.async {
                    self.saveWithPanel(
                        defaultName: "agent-pulse-\(suffix).json",
                        content: data,
                        contentType: .json
                    )
                }
            }

        case "openExternalURL":
            if let raw = body["url"] as? String,
               raw.hasPrefix("https://github.com/"),
               let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
            }

        case "getBridgeTaskDetail":
            guard let tid = body["taskId"] as? String, !tid.isEmpty else { return }
            bgQueue.async { [weak self] in
                guard let self = self,
                      let detail = self.store.bridgeStore.taskDetail(taskId: tid),
                      let data = try? self.encoder.encode(detail),
                      let jsStr = String(data: data, encoding: .utf8) else {
                    return
                }
                DispatchQueue.main.async {
                    self.webView?.evaluateJavaScript("window.__pulseReceiveBridgeTaskDetail && window.__pulseReceiveBridgeTaskDetail(\(jsStr));")
                }
            }

        case "bridgeRestartService":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.restartService()
                self.pushBridgeActionResult(res)
                self.pushLiveUpdate()
            }

        case "bridgeRunDoctor":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.runDoctor()
                self.pushBridgeActionResult(res)
                self.pushLiveUpdate()
            }

        case "bridgeSetMode":
            if let mode = body["mode"] as? String, !mode.isEmpty {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    let res = self.store.bridgeStore.setGlobalMode(mode)
                    self.pushBridgeActionResult(res)
                    self.pushLiveUpdate()
                }
            }

        case "bridgeSaveConfig":
            let maxPar = (body["maxParallelTasks"] as? NSNumber)?.intValue
            let probeSec = (body["inProgressCardProbeSeconds"] as? NSNumber)?.doubleValue
            let pollSec = (body["pollIntervalSeconds"] as? NSNumber)?.doubleValue
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.updateConfig(
                    maxParallelTasks: maxPar,
                    inProgressCardProbeSeconds: probeSec,
                    pollIntervalSeconds: pollSec
                )
                self.pushBridgeActionResult(res)
                self.pushLiveUpdate()
            }

        case "bridgeRemovePair":
            if let pid = body["pairId"] as? String, !pid.isEmpty {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    let res = self.store.bridgeStore.removePair(pairId: pid)
                    self.pushBridgeActionResult(res)
                    self.pushLiveUpdate()
                }
            }

        case "bridgeFocusGemini":
            focusGeminiApp()

        case "bridgeOpenFolder":
            let targetPath = (body["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let pathToReveal = (targetPath?.isEmpty == false) ? targetPath! : store.bridgeStore.paths.rootURL.path
            if FileManager.default.fileExists(atPath: pathToReveal) {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pathToReveal)
            }

        case "bridgeRefreshQuota":
            let force = (body["force"] as? Bool) ?? false
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.refreshUsageQuota(force: force)
                self.pushBridgeActionResult(res)
                self.pushLiveUpdate()
            }

        case "getBridgeSetupStatus":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.pushBridgeSetupStatus()
            }

        case "bridgeInstallOrUpgrade":
            let repoUrl = (body["repoUrl"] as? String) ?? ""
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.installOrUpgrade(repoUrl: repoUrl)
                self.pushBridgeActionResult(res)
                self.pushBridgeSetupStatus()
                self.pushLiveUpdate()
            }

        case "bridgeOpenAccessibility":
            let targetApp = (body["appPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            if let p = targetApp, !p.isEmpty, FileManager.default.fileExists(atPath: p) {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
            }

        case "bridgeConfigureHost":
            if let hostId = body["hostId"] as? String, !hostId.isEmpty {
                let includeSkill = (body["includeSkill"] as? Bool) ?? true
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    let res = self.store.bridgeStore.configureHost(hostId: hostId, includeSkill: includeSkill)
                    self.pushBridgeActionResult(res)
                    self.pushBridgeSetupStatus()
                }
            }

        case "bridgeSyncSkill":
            let hostId = (body["hostId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "all"
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.syncSkillOnly(hostId: hostId.isEmpty ? "all" : hostId)
                self.pushBridgeActionResult(res)
                self.pushBridgeSetupStatus()
            }

        case "bridgeCheckUpdate":
            let repoUrl = (body["repoUrl"] as? String) ?? ""
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let info = self.store.bridgeStore.checkBridgeUpdate(repoUrl: repoUrl)
                guard let data = try? self.encoder.encode(info),
                      let jsStr = String(data: data, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    self.webView?.evaluateJavaScript("window.__pulseReceiveBridgeUpdateInfo && window.__pulseReceiveBridgeUpdateInfo(\(jsStr));")
                }
            }

        case "bridgeGetSkill":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let doc = self.store.bridgeStore.readSkillDocument()
                guard let data = try? self.encoder.encode(doc),
                      let jsStr = String(data: data, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    self.webView?.evaluateJavaScript("window.__pulseReceiveBridgeSkill && window.__pulseReceiveBridgeSkill(\(jsStr));")
                }
            }

        case "bridgeSaveSkill":
            if let content = body["content"] as? String {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    let res = self.store.bridgeStore.saveSkillDocument(content: content)
                    self.pushBridgeActionResult(res)
                    let doc = self.store.bridgeStore.readSkillDocument()
                    if let data = try? self.encoder.encode(doc),
                       let jsStr = String(data: data, encoding: .utf8) {
                        DispatchQueue.main.async {
                            self.webView?.evaluateJavaScript("window.__pulseReceiveBridgeSkill && window.__pulseReceiveBridgeSkill(\(jsStr));")
                        }
                    }
                }
            }

        case "bridgeRestoreSkill":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.store.bridgeStore.restoreSkillDocument()
                self.pushBridgeActionResult(res)
                let doc = self.store.bridgeStore.readSkillDocument()
                if let data = try? self.encoder.encode(doc),
                   let jsStr = String(data: data, encoding: .utf8) {
                    DispatchQueue.main.async {
                        self.webView?.evaluateJavaScript("window.__pulseReceiveBridgeSkill && window.__pulseReceiveBridgeSkill(\(jsStr));")
                    }
                }
            }

        default:
            break
        }
    }

    private func pushBridgeSetupStatus() {
        let st = store.bridgeStore.setupStatus()
        guard let data = try? encoder.encode(st),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseReceiveBridgeSetupStatus && window.__pulseReceiveBridgeSetupStatus(\(jsStr));")
        }
    }

    private func pushBridgeActionResult(_ result: BridgeActionResult) {
        guard let data = try? encoder.encode(result),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseReceiveBridgeAction && window.__pulseReceiveBridgeAction(\(jsStr));")
        }
    }

    private func focusGeminiApp() {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.gemini")
        if let app = running.first {
            app.unhide()
            app.activate(options: [.activateIgnoringOtherApps])
            return
        }
        let appURL = URL(fileURLWithPath: "/Applications/Gemini.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }

    private func saveWithPanel(defaultName: String, content: Data, contentType: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        guard let win = mainWindow else {
            if panel.runModal() == .OK, let url = panel.url {
                try? content.write(to: url)
            }
            return
        }
        panel.beginSheetModal(for: win) { resp in
            if resp == .OK, let url = panel.url {
                try? content.write(to: url)
            }
        }
    }

    // MARK: - App Menu

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 \(AppInfo.name) v\(AppInfo.version)", action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: "GitHub 仓库 (\(AppInfo.repoName))", action: #selector(menuOpenGitHub), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "偏好设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(withTitle: "显示主大盘", action: #selector(menuShowWindow), keyEquivalent: "0")
        appMenu.addItem(withTitle: "立即刷新", action: #selector(menuRefresh), keyEquivalent: "r")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 \(AppInfo.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "窗口")
        winMenu.addItem(withTitle: "关闭窗口（最小化到菜单栏）", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuShowWindow() { showMainWindow() }
    @objc private func menuOpenSettings() { showMainWindow(selectTab: "settings") }
    @objc private func menuAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppInfo.name,
            .applicationVersion: AppInfo.version,
            .credits: NSAttributedString(string: "GitHub: \(AppInfo.repoURL)\nLicense: \(AppInfo.license)\n原生 macOS 多 Agent AI 吞吐监控台"),
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func menuOpenGitHub() {
        if let url = URL(string: AppInfo.repoURL) {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func menuRefresh() {
        bgQueue.async { [weak self] in
            _ = self?.store.refreshIncremental()
            self?.pushLiveUpdate()
        }
    }
}
