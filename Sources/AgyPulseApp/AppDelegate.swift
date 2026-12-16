import AgyPulseCore
import AppKit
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
    private var popoverSource: String = "all"
    private var pendingTabToOpen: String? = nil
    private var pendingDrilldownCid: String? = nil

    private let bgQueue = DispatchQueue(label: "io.agy-pulse.compute", qos: .userInitiated)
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

    // MARK: - Status Bar & Popover

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "AGY Pulse")
            btn.imagePosition = .imageLeading
            btn.title = " AGY"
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
        popover.contentSize = NSSize(width: 416, height: 576)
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
        cfg.userContentController.add(self, name: "agyPulse")

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = self
        self.webView = wv

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "\(AppInfo.name) v\(AppInfo.version) · 全渠道 AI 吞吐监控台"
        win.minSize = NSSize(width: 900, height: 620)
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
            .appendingPathComponent("Sources/AgyPulseApp/Resources/dashboard.html")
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
        // Keep running quietly in macOS menu bar when main window closes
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
        let todayAllSnap = store.snapshot(range: .today, dateString: nil, sourceFilter: "all")
        let popoverSnap: DashboardPayload
        if popoverSource == "all" {
            popoverSnap = todayAllSnap
        } else {
            popoverSnap = store.snapshot(range: .today, dateString: nil, sourceFilter: popoverSource)
        }

        let viewSnap: DashboardPayload
        if currentRange == .today && currentDate == nil && currentStartDate == nil && currentEndDate == nil && currentSource == "all" {
            viewSnap = todayAllSnap
        } else {
            viewSnap = store.snapshot(
                range: currentRange,
                dateString: currentDate,
                startDate: currentStartDate,
                endDate: currentEndDate,
                sourceFilter: currentSource
            )
        }

        let jsonStr: String?
        if let data = try? encoder.encode(viewSnap), let s = String(data: data, encoding: .utf8) {
            jsonStr = s
        } else {
            jsonStr = nil
        }

        let selectedPopSrc = popoverSource
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateStatusBarTitle(todayAllSnap)
            self.popoverVC.update(with: popoverSnap, allSourcesSummary: todayAllSnap.bySource, selectedSource: selectedPopSrc)
            if self.webLoaded, self.mainWindow?.isVisible == true, let jsPayload = jsonStr {
                self.webView?.evaluateJavaScript("window.__agyReceiveStats && window.__agyReceiveStats(\(jsPayload));")
            }
        }
    }

    private func updateStatusBarTitle(_ snap: DashboardPayload) {
        guard let btn = statusItem.button else { return }
        let pulse = snap.livePulse
        if pulse.activeSessionsCount > 0 && pulse.tokensPerMin1m > 0 {
            btn.title = " \(formatCompact(pulse.tokensPerMin1m))/m · \(pulse.activeSessionsCount)"
        } else if pulse.activeSessionsCount > 0 {
            btn.title = " \(formatCompact(pulse.tokensPerMin5m))/m · \(pulse.activeSessionsCount)"
        } else {
            btn.title = " \(formatCompact(snap.overall.total))"
        }
    }

    // MARK: - WKScriptMessageHandler Bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "agyPulse",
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
            let force = (body["force"] as? Bool) ?? false

            currentRange = TimeRange(rawValue: rStr) ?? .today
            currentDate = (dStr?.isEmpty == false) ? dStr : nil
            currentStartDate = (sDate?.isEmpty == false) ? sDate : nil
            currentEndDate = (eDate?.isEmpty == false) ? eDate : nil
            currentSource = sStr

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
                    self.webView?.evaluateJavaScript("window.__agyReceiveDrilldown && window.__agyReceiveDrilldown(\(jsStr));")
                }
            }

        case "exportCSV":
            let r = TimeRange(rawValue: (body["range"] as? String) ?? "today") ?? .today
            let d = (body["date"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let sd = (body["startDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let ed = (body["endDate"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let s = (body["source"] as? String) ?? "all"
            let fnameSuffix: String
            if let sd = sd, let ed = ed {
                fnameSuffix = sd == ed ? sd : "\(sd)_to_\(ed)"
            } else {
                fnameSuffix = d ?? r.rawValue
            }
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let csv = self.store.exportSessionsCSV(range: r, dateString: d, startDate: sd, endDate: ed, sourceFilter: s)
                DispatchQueue.main.async {
                    self.saveWithPanel(
                        defaultName: "agy-pulse-\(fnameSuffix).csv",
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
            let fnameSuffix: String
            if let sd = sd, let ed = ed {
                fnameSuffix = sd == ed ? sd : "\(sd)_to_\(ed)"
            } else {
                fnameSuffix = d ?? r.rawValue
            }
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let snap = self.store.snapshot(range: r, dateString: d, startDate: sd, endDate: ed, sourceFilter: s)
                let pretty = JSONEncoder()
                pretty.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                guard let data = try? pretty.encode(snap) else { return }
                DispatchQueue.main.async {
                    self.saveWithPanel(
                        defaultName: "agy-pulse-\(fnameSuffix).json",
                        content: data,
                        contentType: .json
                    )
                }
            }

        case "openPricingConfig":
            openOrCreatePricingConfig()

        case "openExternalURL":
            if let raw = body["url"] as? String,
               raw.hasPrefix("https://github.com/"),
               let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
            }

        default:
            break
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

    private func openOrCreatePricingConfig() {
        let url = PricingCatalog.defaultConfigPath
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var template: [String: ModelPrice] = [:]
            for (prefix, price) in PricingCatalog.defaultRules {
                template[prefix] = price
            }
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(template) {
                try? data.write(to: url)
            }
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - App Menu (Cmd+C, Cmd+W, Cmd+Q, Cmd+R)

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 \(AppInfo.name) v\(AppInfo.version)", action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: "GitHub 仓库 (\(AppInfo.repoName))", action: #selector(menuOpenGitHub), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "显示主大盘", action: #selector(menuShowWindow), keyEquivalent: "0")
        appMenu.addItem(withTitle: "立即刷新", action: #selector(menuRefresh), keyEquivalent: "r")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 AGY Pulse", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
