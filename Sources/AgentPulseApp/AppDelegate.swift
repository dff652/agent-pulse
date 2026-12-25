import AgentPulseCore
import AppKit
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate, NSMenuDelegate, WKScriptMessageHandler, WKNavigationDelegate, UNUserNotificationCenterDelegate {
    private let store = TelemetryStore()
    private let updater = AppUpdater()
    private let updateQueue = DispatchQueue(label: "io.agentpulse.updater", qos: .utility, autoreleaseFrequency: .workItem)
    private var updateTimer: Timer?
    private var latestUpdateStatus = AppUpdateStatus()
    private var latestRepoMeta = RepoMetaStatus(stars: nil)
    private lazy var verifyRunner = ModelVerifyRunner(store: store.verifyStore)
    private let verifyQueue = DispatchQueue(label: "io.agentpulse.verify", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var cachedVerifyEnv: VerifyEnvironmentStatus? = nil
    private var currentVerifyTargetFilter: String = "all"
    private var currentVerifyVerdictFilter: String = "all"
    private let notificationEngine = NotificationEngine()
    private var notificationsReady = false
    private var statusItem: NSStatusItem!
    private var activeStatusMenu: NSMenu?
    private var latestTodaySnapshot: DashboardPayload?
    private let popover = NSPopover()
    private let popoverVC = PopoverViewController()

    private var mainWindow: NSWindow?
    private var webView: WKWebView?
    private var webLoaded = false
    private var webViewTeardownWorkItem: DispatchWorkItem?
    private let visibilityLock = NSLock()
    private var _mainWindowVisible = false
    private var _popoverVisible = false

    private var mainWindowVisible: Bool {
        get { visibilityLock.lock(); defer { visibilityLock.unlock() }; return _mainWindowVisible }
        set { visibilityLock.lock(); _mainWindowVisible = newValue; visibilityLock.unlock() }
    }
    private var popoverVisible: Bool {
        get { visibilityLock.lock(); defer { visibilityLock.unlock() }; return _popoverVisible }
        set { visibilityLock.lock(); _popoverVisible = newValue; visibilityLock.unlock() }
    }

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
    private var pendingSettingsSubToOpen: String? = nil
    private var pendingDrilldownCid: String? = nil
    private var pendingBridgeTaskId: String? = nil
    private var pendingOpenChangelog: Bool = false

    private var currentLanguage: AppLanguage {
        L10n.resolve(store.settingsStore.get().language)
    }

    private let bgQueue = DispatchQueue(label: "io.agentpulse.compute", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private let queryQueue = DispatchQueue(label: "io.agentpulse.query", qos: .userInteractive, autoreleaseFrequency: .workItem)
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let launchSilent = store.settingsStore.get().launchSilentlyInMenuBar
        NSApp.setActivationPolicy(launchSilent ? .accessory : .regular)
        setupNotifications()
        setupMainMenu()
        setupStatusBar()
        if !launchSilent {
            showMainWindow()
        }

        // Fast startup: if warm SQLite index already loaded, single incremental sync; otherwise 2-stage cold backfill
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            if !self.store.hasWarmIndex {
                let fastCutoff = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 - 3600
                _ = self.store.refreshIncremental(minMtime: fastCutoff)
                self.pushLiveUpdate()
            }

            _ = self.store.refreshIncremental()
            self.pushLiveUpdate()
            if launchSilent {
                self.store.releaseTransientMemory()
            }
            self.store.startWatching { [weak self] in
                self?.pushLiveUpdate()
            }
        }

        // Background GitHub stars fetch & scheduled update checks
        updateQueue.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.refreshRepoMeta(force: false)
        }
        updateQueue.asyncAfter(deadline: .now() + 6.0) { [weak self] in
            guard let self = self else { return }
            let s = self.store.settingsStore.get()
            if s.updateAutoCheck {
                self.performUpdateCheck(force: false, allowAutoDownload: s.updateAutoDownload)
            }
        }
        scheduleUpdateTimer()
    }

    private func scheduleUpdateTimer() {
        updateTimer?.invalidate()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let s = self.store.settingsStore.get()
            guard s.updateAutoCheck else { return }
            self.updateQueue.async {
                self.performUpdateCheck(force: false, allowAutoDownload: s.updateAutoDownload)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        updateTimer?.invalidate()
        teardownWebView()
        verifyRunner.cancelActiveJob()
        store.stopWatching()
    }

    // MARK: - Native macOS Notifications (UNUserNotificationCenter)

    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private func setupNotifications() {
        guard canUseUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let focusGemini = UNNotificationAction(
            identifier: "FOCUS_GEMINI",
            title: "唤起 Gemini.app",
            options: [.foreground]
        )
        let openBridge = UNNotificationAction(
            identifier: "OPEN_BRIDGE",
            title: "打开 Gemini Bridge",
            options: [.foreground]
        )
        let viewTask = UNNotificationAction(
            identifier: "OPEN_BRIDGE_TASK",
            title: "查看任务详情",
            options: [.foreground]
        )
        let openAlerts = UNNotificationAction(
            identifier: "OPEN_ALERTS",
            title: "查看预警",
            options: [.foreground]
        )

        let attnCat = UNNotificationCategory(
            identifier: "BRIDGE_ATTENTION",
            actions: [focusGemini, openBridge],
            intentIdentifiers: [],
            options: []
        )
        let taskCat = UNNotificationCategory(
            identifier: "BRIDGE_TASK",
            actions: [viewTask, focusGemini],
            intentIdentifiers: [],
            options: []
        )
        let bridgeAlertCat = UNNotificationCategory(
            identifier: "BRIDGE_ALERT",
            actions: [openBridge],
            intentIdentifiers: [],
            options: []
        )
        let tokenAlertCat = UNNotificationCategory(
            identifier: "TOKEN_ALERT",
            actions: [openAlerts],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([attnCat, taskCat, bridgeAlertCat, tokenAlertCat])
        notificationsReady = true

        if store.settingsStore.get().notificationsEnabled {
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
        }
    }

    private func dispatchNotifications(_ events: [PulseNotificationEvent]) {
        guard notificationsReady, !events.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        for ev in events {
            let content = UNMutableNotificationContent()
            content.title = ev.title
            if let sub = ev.subtitle, !sub.isEmpty {
                content.subtitle = sub
            }
            content.body = ev.body
            content.categoryIdentifier = ev.category
            if ev.playSound {
                content.sound = .default
            }
            if #available(macOS 12.0, *) {
                content.interruptionLevel = ev.isCritical ? .timeSensitive : .active
            }
            var info: [String: String] = ["actionKind": ev.actionKind]
            if let tid = ev.targetId, !tid.isEmpty {
                info["targetId"] = tid
            }
            content.userInfo = info
            let req = UNNotificationRequest(identifier: ev.id, content: content, trigger: nil)
            center.add(req, withCompletionHandler: nil)
        }
    }

    private func sendTestNotification() {
        guard canUseUserNotifications else {
            pushBridgeActionResult(BridgeActionResult(
                ok: false,
                action: "testNotification",
                message: "需从 /Applications/AgentPulse.app 运行才能发送系统通知",
                output: nil
            ))
            return
        }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, err in
            guard let self = self else { return }
            if !granted {
                let reason = err?.localizedDescription ?? "请在「系统设置 → 通知 → AgentPulse」开启允许通知"
                self.pushBridgeActionResult(BridgeActionResult(
                    ok: false,
                    action: "testNotification",
                    message: "系统通知权限未开启：\(reason)",
                    output: nil
                ))
                return
            }
            let ev = PulseNotificationEvent(
                id: "ap-test-\(Int(Date().timeIntervalSince1970))",
                dedupKey: "test",
                category: "BRIDGE_ATTENTION",
                title: "AgentPulse 通知测试成功",
                subtitle: "Gemini Task Bridge · 交互式提醒",
                body: "当 Gemini.app 出现确认卡片或任务超时时，点击通知即可直达对应窗口。",
                playSound: self.store.settingsStore.get().notifySoundEnabled,
                actionKind: "focus_gemini",
                targetId: nil,
                isCritical: false
            )
            self.dispatchNotifications([ev])
            self.pushBridgeActionResult(BridgeActionResult(
                ok: true,
                action: "testNotification",
                message: "已发送测试通知（点击可体验「唤起 Gemini.app」交互）",
                output: nil
            ))
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let actionKind = (userInfo["actionKind"] as? String) ?? "open_alerts"
        let targetId = userInfo["targetId"] as? String
        let actionId = response.actionIdentifier

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            switch actionId {
            case "FOCUS_GEMINI":
                self.focusGeminiApp()
            case "OPEN_BRIDGE":
                self.showMainWindow(selectTab: "bridge")
            case "OPEN_BRIDGE_TASK":
                self.showMainWindow(selectTab: "bridge", bridgeTaskId: targetId)
            case "OPEN_ALERTS":
                self.showMainWindow(selectTab: "alerts")
            default:
                switch actionKind {
                case "focus_gemini":
                    self.focusGeminiApp()
                case "open_bridge_task":
                    self.showMainWindow(selectTab: "bridge", bridgeTaskId: targetId)
                case "open_bridge":
                    self.showMainWindow(selectTab: "bridge")
                case "open_session":
                    self.showMainWindow(selectTab: "sessions", drilldownCid: targetId)
                default:
                    self.showMainWindow(selectTab: "alerts")
                }
            }
        }
        completionHandler()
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
            let lang = currentLanguage
            btn.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: AppInfo.name)
            btn.imagePosition = .imageLeading
            btn.title = " Pulse"
            btn.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            btn.toolTip = "\(AppInfo.name) v\(AppInfo.version)\n\(L10n.t("左键面板 · ⌥+左键总览 · 右键菜单", "Click: Popover · ⌥+Click: Overview · Right-click: Menu", lang))"
            btn.action = #selector(handleStatusBarClick(_:))
            btn.target = self
            btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popoverVC.onOpenDashboard = { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow()
        }
        popoverVC.onOpenAlerts = { [weak self] in
            self?.popover.performClose(nil)
            self?.showMainWindow(selectTab: "overview")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.webView?.evaluateJavaScript("window.openDiagnosticsSection && window.openDiagnosticsSection();")
            }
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
        popover.delegate = self
    }

    @objc private func handleStatusBarClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }
        let isRightClick = event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        if isRightClick {
            if popover.isShown {
                popover.performClose(sender)
            }
            showStatusBarContextMenu()
            return
        }
        if event.modifierFlags.contains(.option) {
            if popover.isShown {
                popover.performClose(sender)
            }
            showMainWindow(selectTab: "overview")
            return
        }
        togglePopover(sender)
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let btn = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popoverVisible = true
            popoverVC.setVisible(true)
            popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            bgQueue.async { [weak self] in
                self?.pushLiveUpdate()
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popoverVisible = false
        popoverVC.setVisible(false)
        bgQueue.async { [weak self] in
            self?.store.releaseTransientMemory()
        }
    }

    private func showStatusBarContextMenu() {
        let menu = buildStatusBarContextMenu()
        menu.delegate = self
        activeStatusMenu = menu
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem.menu === menu {
            statusItem.menu = nil
        }
        DispatchQueue.main.async { [weak self] in
            if self?.activeStatusMenu === menu {
                self?.activeStatusMenu = nil
            }
        }
    }

    private func makeMenuItem(
        title: String,
        action: Selector?,
        symbol: String? = nil,
        representedObject: Any? = nil,
        state: NSControl.StateValue = .off
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = representedObject
        item.state = state
        if let sym = symbol, let img = NSImage(systemSymbolName: sym, accessibilityDescription: title) {
            img.isTemplate = true
            item.image = img
        }
        return item
    }

    private func buildStatusBarContextMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = store.settingsStore.get()
        let lang = L10n.resolve(settings.language)
        let snap = latestTodaySnapshot
        let bridge = snap?.geminiBridge
        let upd = latestUpdateStatus

        // Urgent Bridge attention callout at top when Bridge module is enabled & Gemini.app awaits confirmation
        if settings.enableBridgeModule, let b = bridge, b.installed, b.needsAttentionCount > 0 {
            let attn = makeMenuItem(
                title: L10n.t("⚠ 唤起 Gemini.app (\(b.needsAttentionCount))", "⚠ Open Gemini.app (\(b.needsAttentionCount))", lang),
                action: #selector(statusMenuFocusGemini),
                symbol: "exclamationmark.triangle.fill"
            )
            menu.addItem(attn)
            menu.addItem(NSMenuItem.separator())
        }

        // Section 1: Main Window Navigation
        menu.addItem(makeMenuItem(
            title: L10n.t("打开总览", "Open Overview", lang),
            action: #selector(statusMenuOpenTab(_:)),
            symbol: "macwindow",
            representedObject: "overview"
        ))

        let analyticsItem = makeMenuItem(
            title: L10n.t("明细分析", "Analytics", lang),
            action: nil,
            symbol: "chart.bar.xaxis"
        )
        let analyticsSub = NSMenu()
        analyticsSub.addItem(makeMenuItem(title: L10n.t("会话流水", "Sessions", lang), action: #selector(statusMenuOpenTab(_:)), representedObject: "sessions"))
        analyticsSub.addItem(makeMenuItem(title: L10n.t("项目详情", "Projects", lang), action: #selector(statusMenuOpenTab(_:)), representedObject: "projects"))
        analyticsSub.addItem(makeMenuItem(title: L10n.t("模型详情", "Models", lang), action: #selector(statusMenuOpenTab(_:)), representedObject: "models"))
        analyticsItem.submenu = analyticsSub
        menu.addItem(analyticsItem)

        if settings.showVerifyTab {
            menu.addItem(makeMenuItem(
                title: L10n.t("模型验真", "Model Verify", lang),
                action: #selector(statusMenuOpenTab(_:)),
                symbol: "checkmark.shield",
                representedObject: "verify"
            ))
        }

        if settings.enableBridgeModule, let b = bridge, b.installed {
            let bridgeTitle: String
            if b.needsAttentionCount > 0 {
                bridgeTitle = L10n.t("Gemini Bridge · 待确认 \(b.needsAttentionCount)", "Gemini Bridge · \(b.needsAttentionCount) Attention", lang)
            } else if b.statusSummary == "offline" {
                bridgeTitle = L10n.t("Gemini Bridge · 离线", "Gemini Bridge · Offline", lang)
            } else if b.statusSummary == "degraded" || b.health?.geminiResponsive == false {
                bridgeTitle = L10n.t("Gemini Bridge · 异常", "Gemini Bridge · Degraded", lang)
            } else if b.activeSlots > 0 {
                bridgeTitle = L10n.t("Gemini Bridge · 运行中 \(b.activeSlots)/\(b.maxParallelTasks)", "Gemini Bridge · Running \(b.activeSlots)/\(b.maxParallelTasks)", lang)
            } else {
                bridgeTitle = "Gemini Bridge"
            }
            let bridgeParent = makeMenuItem(
                title: bridgeTitle,
                action: nil,
                symbol: "link"
            )
            let bridgeMenu = NSMenu()
            bridgeMenu.addItem(makeMenuItem(title: L10n.t("打开面板", "Open Panel", lang), action: #selector(statusMenuOpenTab(_:)), representedObject: "bridge"))
            bridgeMenu.addItem(NSMenuItem.separator())
            bridgeMenu.addItem(makeMenuItem(title: L10n.t("唤起 Gemini.app", "Focus Gemini.app", lang), action: #selector(statusMenuFocusGemini)))
            bridgeMenu.addItem(makeMenuItem(title: L10n.t("刷新额度", "Refresh Quota", lang), action: #selector(statusMenuBridgeRefreshQuota)))
            bridgeMenu.addItem(makeMenuItem(title: L10n.t("重启服务", "Restart Service", lang), action: #selector(statusMenuBridgeRestart)))
            bridgeMenu.addItem(makeMenuItem(title: L10n.t("Doctor 体检", "Run Doctor", lang), action: #selector(statusMenuBridgeDoctor)))
            bridgeMenu.addItem(NSMenuItem.separator())
            bridgeMenu.addItem(makeMenuItem(title: L10n.t("打开数据目录", "Reveal Data Folder", lang), action: #selector(statusMenuBridgeOpenRoot)))
            bridgeParent.submenu = bridgeMenu
            menu.addItem(bridgeParent)
        }

        menu.addItem(NSMenuItem.separator())

        // Section 2: Quick Actions & Toggles
        menu.addItem(makeMenuItem(
            title: L10n.t("立即刷新", "Refresh Now", lang),
            action: #selector(menuRefresh),
            symbol: "arrow.clockwise"
        ))

        let modeParent = makeMenuItem(
            title: L10n.t("菜单栏显示", "Menu Bar Display", lang),
            action: nil,
            symbol: "menubar.rectangle"
        )
        let modeMenu = NSMenu()
        let modeOptions: [(id: String, title: String)] = [
            ("throughput", L10n.t("智能速率", "Smart Speed", lang)),
            ("output_tps", L10n.t("生成速率 (tok/s)", "Output Speed (tok/s)", lang)),
            ("live_tpm", L10n.t("实时 TPM", "Live TPM", lang)),
            ("cost", L10n.t("今日费用 ($)", "Today's Cost ($)", lang)),
            ("icon_only", L10n.t("仅图标", "Icon Only", lang)),
        ]
        for opt in modeOptions {
            modeMenu.addItem(makeMenuItem(
                title: opt.title,
                action: #selector(statusMenuSelectDisplayMode(_:)),
                representedObject: opt.id,
                state: settings.menuBarMode == opt.id ? .on : .off
            ))
        }
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        menu.addItem(makeMenuItem(
            title: L10n.t("系统通知", "Notifications", lang),
            action: #selector(statusMenuToggleNotifications),
            state: settings.notificationsEnabled ? .on : .off
        ))

        menu.addItem(makeMenuItem(
            title: L10n.t("登录时打开", "Launch at Login", lang),
            action: #selector(statusMenuToggleLaunchAtLogin),
            state: isLaunchAtLoginEnabled() ? .on : .off
        ))

        menu.addItem(makeMenuItem(
            title: L10n.t("启动时静默驻留菜单栏", "Launch Silently in Menu Bar", lang),
            action: #selector(statusMenuToggleLaunchSilent),
            state: settings.launchSilentlyInMenuBar ? .on : .off
        ))

        menu.addItem(NSMenuItem.separator())

        // Section 3: Settings, Updates, Changelog, About & Quit
        menu.addItem(makeMenuItem(
            title: L10n.t("设置…", "Settings…", lang),
            action: #selector(menuOpenSettings),
            symbol: "gearshape"
        ))
        let updateTitle: String
        if upd.hasUpdate, let lv = upd.latestVersion {
            updateTitle = L10n.t("有新版本 v\(lv)…", "Update Available (v\(lv))…", lang)
        } else {
            updateTitle = L10n.t("检查更新…", "Check for Updates…", lang)
        }
        menu.addItem(makeMenuItem(
            title: updateTitle,
            action: #selector(menuCheckForUpdates),
            symbol: upd.hasUpdate ? "arrow.down.circle.fill" : "arrow.down.circle"
        ))
        menu.addItem(makeMenuItem(
            title: L10n.t("关于 \(AppInfo.name) (v\(AppInfo.version))", "About \(AppInfo.name) (v\(AppInfo.version))", lang),
            action: #selector(menuAbout),
            symbol: "info.circle"
        ))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeMenuItem(
            title: L10n.t("退出 \(AppInfo.name)", "Quit \(AppInfo.name)", lang),
            action: #selector(statusMenuQuit),
            symbol: "rectangle.portrait.and.arrow.right"
        ))

        return menu
    }

    @objc private func statusMenuOpenTab(_ sender: NSMenuItem) {
        let tab = (sender.representedObject as? String) ?? "overview"
        showMainWindow(selectTab: tab)
    }

    @objc private func statusMenuSelectDisplayMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            _ = self.store.settingsStore.update { $0.menuBarMode = mode }
            self.pushLiveUpdate()
        }
    }

    @objc private func statusMenuToggleNotifications() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let updated = self.store.settingsStore.update { $0.notificationsEnabled.toggle() }
            if updated.notificationsEnabled && self.canUseUserNotifications {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            }
            self.pushLiveUpdate()
        }
    }

    @objc private func statusMenuToggleLaunchAtLogin() {
        let next = !isLaunchAtLoginEnabled()
        setLaunchAtLogin(next)
        bgQueue.async { [weak self] in
            self?.pushLiveUpdate()
        }
    }

    @objc private func statusMenuToggleLaunchSilent() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            _ = self.store.settingsStore.update { $0.launchSilentlyInMenuBar.toggle() }
            self.pushLiveUpdate()
        }
    }

    @objc private func statusMenuFocusGemini() {
        focusGeminiApp()
    }

    @objc private func statusMenuBridgeRefreshQuota() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.store.bridgeStore.refreshUsageQuota(force: true)
            self.pushBridgeActionResult(res)
            self.pushLiveUpdate()
        }
    }

    @objc private func statusMenuBridgeRestart() {
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.store.bridgeStore.restartService()
            self.pushBridgeActionResult(res)
            self.pushLiveUpdate()
        }
    }

    @objc private func statusMenuBridgeDoctor() {
        showMainWindow(selectTab: "bridge")
        bgQueue.async { [weak self] in
            guard let self = self else { return }
            let res = self.store.bridgeStore.runDoctor()
            self.pushBridgeActionResult(res)
            self.pushLiveUpdate()
        }
    }

    @objc private func statusMenuBridgeOpenRoot() {
        let pathToReveal = store.bridgeStore.paths.rootURL.path
        if FileManager.default.fileExists(atPath: pathToReveal) {
            NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pathToReveal)
        }
    }

    @objc private func statusMenuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - Main Window & WKWebView (Lazy Creation + 30s Idle Teardown)

    private func ensureMainWindow() {
        if mainWindow != nil { return }
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = AppInfo.name
        win.minSize = NSSize(width: 920, height: 640)
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        self.mainWindow = win
    }

    private func ensureWebViewAttached() {
        ensureMainWindow()
        webViewTeardownWorkItem?.cancel()
        webViewTeardownWorkItem = nil
        if webView != nil { return }
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "agentPulse")
        let wv = WKWebView(frame: mainWindow?.contentView?.bounds ?? .zero, configuration: cfg)
        wv.navigationDelegate = self
        self.webLoaded = false
        self.webView = wv
        mainWindow?.contentView = wv
        loadDashboardHTML()
    }

    private func scheduleWebViewTeardown() {
        webViewTeardownWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard !self.mainWindowVisible, self.mainWindow?.isVisible != true else { return }
            self.teardownWebView()
        }
        webViewTeardownWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0, execute: item)
    }

    private func teardownWebView() {
        webViewTeardownWorkItem?.cancel()
        webViewTeardownWorkItem = nil
        guard let wv = webView else { return }
        wv.stopLoading()
        wv.navigationDelegate = nil
        wv.configuration.userContentController.removeScriptMessageHandler(forName: "agentPulse")
        mainWindow?.contentView = NSView(frame: .zero)
        self.webView = nil
        self.webLoaded = false
        currentRange = .today
        currentDate = nil
        currentStartDate = nil
        currentEndDate = nil
        currentSource = "all"
        currentHost = "all"
        AppIconResolver.shared.clearWebDataURIs()
        bgQueue.async { [weak self] in
            self?.store.releaseTransientMemory()
        }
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

    private func resolveChangelogURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md") {
            return bundled
        }
        let cwdFallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("CHANGELOG.md")
        if FileManager.default.fileExists(atPath: cwdFallback.path) {
            return cwdFallback
        }
        // Fallback for `swift run` from nested build directory
        let bundleParent = Bundle.main.bundleURL
        var cur = bundleParent
        for _ in 0..<6 {
            let candidate = cur.appendingPathComponent("CHANGELOG.md")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            cur.deleteLastPathComponent()
        }
        return nil
    }

    private func showMainWindow(
        selectTab: String? = nil,
        settingsSub: String? = nil,
        drilldownCid: String? = nil,
        bridgeTaskId: String? = nil,
        openChangelog: Bool = false
    ) {
        ensureWebViewAttached()
        mainWindowVisible = true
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
        if let ssub = settingsSub {
            if webLoaded {
                webView?.evaluateJavaScript("window.switchSettingsSub && window.switchSettingsSub('\(ssub)');")
            } else {
                pendingSettingsSubToOpen = ssub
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
        if let tid = bridgeTaskId, !tid.isEmpty {
            let escaped = tid.replacingOccurrences(of: "'", with: "\\'")
            if webLoaded {
                webView?.evaluateJavaScript("window.openBridgeTask && window.openBridgeTask('\(escaped)');")
            } else {
                pendingBridgeTaskId = tid
            }
        }
        if openChangelog {
            if webLoaded {
                webView?.evaluateJavaScript("window.openChangelogDrawer && window.openChangelogDrawer();")
            } else {
                pendingOpenChangelog = true
            }
        }
        bgQueue.async { [weak self] in
            self?.pushLiveUpdate()
        }
    }

    func windowWillClose(_ notification: Notification) {
        mainWindowVisible = false
        NSApp.setActivationPolicy(.accessory)
        scheduleWebViewTeardown()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webLoaded = true
        if let tab = pendingTabToOpen {
            pendingTabToOpen = nil
            webView.evaluateJavaScript("window.switchTab && window.switchTab('\(tab)');")
        }
        if let ssub = pendingSettingsSubToOpen {
            pendingSettingsSubToOpen = nil
            webView.evaluateJavaScript("window.switchSettingsSub && window.switchSettingsSub('\(ssub)');")
        }
        if let cid = pendingDrilldownCid {
            pendingDrilldownCid = nil
            let escaped = cid.replacingOccurrences(of: "'", with: "\\'")
            webView.evaluateJavaScript("window.openDrilldown && window.openDrilldown('\(escaped)');")
        }
        if let tid = pendingBridgeTaskId {
            pendingBridgeTaskId = nil
            let escaped = tid.replacingOccurrences(of: "'", with: "\\'")
            webView.evaluateJavaScript("window.openBridgeTask && window.openBridgeTask('\(escaped)');")
        }
        if pendingOpenChangelog {
            pendingOpenChangelog = false
            webView.evaluateJavaScript("window.openChangelogDrawer && window.openChangelogDrawer();")
        }
        bgQueue.async { [weak self] in
            self?.pushLiveUpdate()
        }
        pushProviderIcons()
    }

    private func pushProviderIcons() {
        let icons = AppIconResolver.shared.allDataURIs()
        guard let data = try? encoder.encode(icons),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseReceiveProviderIcons && window.__pulseReceiveProviderIcons(\(jsStr));")
        }
    }

    // MARK: - Live Push (Visibility-Gated: 0 Heatmap / 0 JSON / 0 Popover work when hidden)

    private func pushLiveUpdate() {
        autoreleasepool {
            let now = Date()
            let loginEnabled = isLaunchAtLoginEnabled()
            let winVisible = mainWindowVisible && webLoaded
            let popVisible = popoverVisible

            // Compute BridgeSnapshot at most ONCE per tick (cached internally by BridgeStore)
            let sharedBridge = store.bridgeStore.snapshot(now: now)

            let needBillingForToday = popVisible || winVisible
            let needHeatmapForToday = winVisible && currentRange == .today && currentDate == nil && currentStartDate == nil && currentEndDate == nil && currentSource == "all" && currentHost == "all"

            let todayAllSnap = store.snapshot(
                range: .today,
                sourceFilter: "all",
                hostFilter: "all",
                launchAtLogin: loginEnabled,
                now: now,
                includeHeatmap: needHeatmapForToday,
                includeBillingAndBudget: needBillingForToday,
                cachedBridgeSnap: sharedBridge
            )

            let pendingNotices = notificationEngine.evaluate(snapshot: todayAllSnap)
            if !pendingNotices.isEmpty {
                dispatchNotifications(pendingNotices)
            }

            // Compute Popover snapshots ONLY when Popover is actually open
            var popoverAgentAllHostsSnap: DashboardPayload? = nil
            var popoverSnap: DashboardPayload? = nil
            if popVisible {
                let agentAll: DashboardPayload
                if popoverSource == "all" {
                    agentAll = todayAllSnap
                } else {
                    agentAll = store.snapshot(
                        range: .today,
                        sourceFilter: popoverSource,
                        hostFilter: "all",
                        launchAtLogin: loginEnabled,
                        now: now,
                        includeHeatmap: false,
                        includeBillingAndBudget: true,
                        cachedBridgeSnap: sharedBridge
                    )
                }
                popoverAgentAllHostsSnap = agentAll
                if popoverHost == "all" {
                    popoverSnap = agentAll
                } else {
                    popoverSnap = store.snapshot(
                        range: .today,
                        sourceFilter: popoverSource,
                        hostFilter: popoverHost,
                        launchAtLogin: loginEnabled,
                        now: now,
                        includeHeatmap: false,
                        includeBillingAndBudget: true,
                        cachedBridgeSnap: sharedBridge
                    )
                }
            }

            // Compute Main Dashboard snapshot + JSON encoding ONLY when Main Window is visible
            var jsonStr: String? = nil
            if winVisible {
                let viewSnap: DashboardPayload
                if needHeatmapForToday {
                    viewSnap = todayAllSnap
                } else {
                    viewSnap = store.snapshot(
                        range: currentRange,
                        dateString: currentDate,
                        startDate: currentStartDate,
                        endDate: currentEndDate,
                        sourceFilter: currentSource,
                        hostFilter: currentHost,
                        launchAtLogin: loginEnabled,
                        now: now,
                        includeHeatmap: true,
                        includeBillingAndBudget: true,
                        cachedBridgeSnap: sharedBridge
                    )
                }
                if let data = try? encoder.encode(viewSnap), let s = String(data: data, encoding: .utf8) {
                    jsonStr = s
                }
            }

            let selectedPopSrc = popoverSource
            let selectedPopHost = popoverHost
            let resolvedLang = L10n.resolve(todayAllSnap.settings.language)
            let todayAllSources = popVisible
                ? Array(Set(todayAllSnap.bySource.map { $0.name } + todayAllSnap.billingWindows.window7d.stats.sources))
                : []
            let allActiveBySource = popVisible ? todayAllSnap.livePulse.activeBySource : []

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.latestTodaySnapshot = todayAllSnap
                self.updateStatusBarTitle(todayAllSnap)
                if self.popover.isShown, let pSnap = popoverSnap, let pAllHosts = popoverAgentAllHostsSnap {
                    self.popoverVC.update(
                        with: pSnap,
                        agentAllHostsSummary: pAllHosts.byHost,
                        todayAllSources: todayAllSources,
                        allActiveBySource: allActiveBySource,
                        selectedSource: selectedPopSrc,
                        selectedHost: selectedPopHost,
                        lang: resolvedLang
                    )
                }
                if self.webLoaded, self.mainWindow?.isVisible == true, let jsPayload = jsonStr {
                    self.webView?.evaluateJavaScript("window.__pulseReceiveStats && window.__pulseReceiveStats(\(jsPayload));")
                }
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
        if mode != "icon_only", snap.settings.enableBridgeModule, let bridge = snap.geminiBridge, bridge.installed {
            if bridge.needsAttentionCount > 0 {
                btn.title += " ⚠\(bridge.needsAttentionCount)"
            } else if bridge.health?.geminiResponsive == false {
                btn.title += " ⚠"
            }
        }
        btn.toolTip = buildStatusBarTooltip(snap)
    }

    private func buildStatusBarTooltip(_ snap: DashboardPayload) -> String {
        let lang = L10n.resolve(snap.settings.language)
        var lines: [String] = []
        let pulse = snap.livePulse
        let liveLabel: String
        if pulse.activeSessionsCount > 0 {
            let speed = pulse.liveSpeedTokPerSec > 0 ? pulse.liveSpeedTokPerSec : snap.overall.avgOutputTokPerSec
            if speed > 0 {
                liveLabel = L10n.t(
                    "活跃 \(pulse.activeSessionsCount) 会话 · \(formatRatePerSec(speed)) tok/s",
                    "\(pulse.activeSessionsCount) active · \(formatRatePerSec(speed)) tok/s",
                    lang
                )
            } else {
                liveLabel = L10n.t("活跃 \(pulse.activeSessionsCount) 会话", "\(pulse.activeSessionsCount) active", lang)
            }
        } else {
            liveLabel = L10n.t("当前空闲", "Idle", lang)
        }
        lines.append("\(AppInfo.name) v\(AppInfo.version) · \(liveLabel)")
        lines.append(String(
            format: L10n.t("今日总量: %@ tokens · 等效费用: $%.2f", "Today: %@ tokens · Est. Cost: $%.2f", lang),
            formatCompact(snap.overall.total),
            snap.overall.estCostUsd
        ))
        if !snap.alerts.isEmpty {
            lines.append(L10n.t("活跃预警: \(snap.alerts.count) 项", "Active Alerts: \(snap.alerts.count)", lang))
        }
        if snap.settings.enableBridgeModule, let bridge = snap.geminiBridge, bridge.installed {
            if bridge.needsAttentionCount > 0 {
                lines.append(L10n.t("Gemini Bridge: ⚠ 待确认 \(bridge.needsAttentionCount)", "Gemini Bridge: ⚠ \(bridge.needsAttentionCount) attention", lang))
            } else if bridge.statusSummary == "offline" {
                lines.append(L10n.t("Gemini Bridge: 离线", "Gemini Bridge: Offline", lang))
            } else if bridge.statusSummary == "degraded" || bridge.health?.geminiResponsive == false {
                lines.append(L10n.t("Gemini Bridge: ⚠ 异常", "Gemini Bridge: ⚠ Degraded", lang))
            } else if bridge.activeSlots > 0 {
                lines.append(L10n.t(
                    "Gemini Bridge: 运行中 \(bridge.activeSlots)/\(bridge.maxParallelTasks) · 排队 \(bridge.queuedCount)",
                    "Gemini Bridge: Running \(bridge.activeSlots)/\(bridge.maxParallelTasks) · Queued \(bridge.queuedCount)",
                    lang
                ))
            } else {
                lines.append(L10n.t("Gemini Bridge: 正常", "Gemini Bridge: Healthy", lang))
            }
        }
        if latestUpdateStatus.hasUpdate, let lv = latestUpdateStatus.latestVersion {
            lines.append(L10n.t("发现新版本: v\(lv)", "Update available: v\(lv)", lang))
        }
        lines.append(L10n.t("左键面板 · ⌥+左键总览 · 右键菜单", "Click: Popover · ⌥+Click: Overview · Right-click: Menu", lang))
        return lines.joined(separator: "\n")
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

            let reqRange = currentRange
            let reqDate = currentDate
            let reqStart = currentStartDate
            let reqEnd = currentEndDate
            let reqSource = currentSource
            let reqHost = currentHost

            if force {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    _ = self.store.refreshIncremental()
                    self.pushLiveUpdate()
                }
            } else {
                // Fast non-blocking interactive query so switching tools/ranges never waits behind full scans
                queryQueue.async { [weak self] in
                    guard let self = self else { return }
                    let loginEnabled = self.isLaunchAtLoginEnabled()
                    let viewSnap = self.store.snapshot(
                        range: reqRange,
                        dateString: reqDate,
                        startDate: reqStart,
                        endDate: reqEnd,
                        sourceFilter: reqSource,
                        hostFilter: reqHost,
                        launchAtLogin: loginEnabled
                    )
                    guard let data = try? self.encoder.encode(viewSnap),
                          let jsPayload = String(data: data, encoding: .utf8) else { return }
                    DispatchQueue.main.async {
                        if self.webLoaded, self.mainWindow?.isVisible == true {
                            self.webView?.evaluateJavaScript("window.__pulseReceiveStats && window.__pulseReceiveStats(\(jsPayload));")
                        }
                    }
                }
            }

        case "getDrilldown":
            guard let cid = body["conversationId"] as? String, !cid.isEmpty else { return }
            queryQueue.async { [weak self] in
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
                let updated = self.store.settingsStore.update { s in
                    if let m = body["menuBarMode"] as? String { s.menuBarMode = m }
                    if let w = (body["contextWarnThreshold"] as? NSNumber)?.int64Value { s.contextWarnThreshold = w }
                    if let c = (body["contextCriticalThreshold"] as? NSNumber)?.int64Value { s.contextCriticalThreshold = c }
                    if let d = (body["cacheCliffDropPct"] as? NSNumber)?.doubleValue { s.cacheCliffDropPct = d }
                    if let a = (body["activeAlertWindowMinutes"] as? NSNumber)?.intValue { s.activeAlertWindowMinutes = a }
                    if let ne = body["notificationsEnabled"] as? Bool { s.notificationsEnabled = ne }
                    if let nb = body["notifyBridgeEvents"] as? Bool { s.notifyBridgeEvents = nb }
                    if let nt = body["notifyTokenAlerts"] as? Bool { s.notifyTokenAlerts = nt }
                    if let ns = body["notifySoundEnabled"] as? Bool { s.notifySoundEnabled = ns }
                    if let nc = (body["notifyCooldownMinutes"] as? NSNumber)?.intValue { s.notifyCooldownMinutes = nc }
                    if let ex = body["excludeVerifyProbeSessions"] as? Bool { s.excludeVerifyProbeSessions = ex }
                    if let sv = body["showVerifyTab"] as? Bool { s.showVerifyTab = sv }
                    if let eb = body["enableBridgeModule"] as? Bool { s.enableBridgeModule = eb }
                    if let lang = body["language"] as? String { s.language = lang }
                    if let tm = body["themeMode"] as? String { s.themeMode = tm }
                    if let us = body["uiStyle"] as? String { s.uiStyle = us }
                    if let uac = body["updateAutoCheck"] as? Bool { s.updateAutoCheck = uac }
                    if let uci = (body["updateCheckIntervalHours"] as? NSNumber)?.intValue { s.updateCheckIntervalHours = uci }
                    if let uch = body["updateChannel"] as? String { s.updateChannel = uch }
                    if let uad = body["updateAutoDownload"] as? Bool { s.updateAutoDownload = uad }
                    if let usb = body["updateShowButton"] as? Bool { s.updateShowButton = usb }
                    if let unt = body["updateNotesTiming"] as? String { s.updateNotesTiming = unt }
                    if let udm = body["updateDownloadMirror"] as? String { s.updateDownloadMirror = udm }
                    if let db = (body["dailyBudgetUsd"] as? NSNumber)?.doubleValue { s.dailyBudgetUsd = db }
                    if let mb = (body["monthlyBudgetUsd"] as? NSNumber)?.doubleValue { s.monthlyBudgetUsd = mb }
                    if let ls = body["launchSilentlyInMenuBar"] as? Bool { s.launchSilentlyInMenuBar = ls }
                }
                if updated.notificationsEnabled && self.canUseUserNotifications {
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
                }
                DispatchQueue.main.async {
                    self.setupMainMenu()
                    self.mainWindow?.title = AppInfo.name
                }
                self.pushLiveUpdate()
            }

        case "testNotification":
            sendTestNotification()

        case "bridgeSetLegacyNotifications":
            if let enabled = body["enabled"] as? Bool {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    let res = self.store.bridgeStore.updateConfig(notifications: enabled)
                    let msg = res.ok
                        ? (enabled ? "已重新开启 Bridge 旧版 osascript 通知" : "已关闭 Bridge 旧版 osascript 通知，由 AgentPulse 原生通知统一接管")
                        : res.message
                    self.pushBridgeActionResult(BridgeActionResult(ok: res.ok, action: "bridgeSetLegacyNotifications", message: msg, output: res.output))
                    self.pushLiveUpdate()
                }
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

        case "getVerifyOverview":
            let tFilter = (body["targetFilter"] as? String) ?? currentVerifyTargetFilter
            let vFilter = (body["verdictFilter"] as? String) ?? currentVerifyVerdictFilter
            let refreshEnv = (body["refreshEnv"] as? Bool) ?? false
            currentVerifyTargetFilter = tFilter
            currentVerifyVerdictFilter = vFilter
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.pushVerifyOverview(refreshEnv: refreshEnv)
            }

        case "runVerify":
            let kindRaw = (body["targetKind"] as? String) ?? "api"
            let kind = VerifyTargetKind(rawValue: kindRaw) ?? .api
            let profileId = (body["profileId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let profileName = (body["profileName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? profileId.flatMap { self.store.verifyStore.profile(id: $0)?.name }
            let baseUrl = (body["baseUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? profileId.flatMap { self.store.verifyStore.profile(id: $0)?.baseUrl }
            let apiFormat = (body["apiFormat"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? profileId.flatMap { self.store.verifyStore.profile(id: $0)?.apiFormat }
                ?? "responses"
            let apiKey = (body["apiKey"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let claimedModel = ((body["claimedModel"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let effort = (body["effort"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let curSettings = self.store.settingsStore.get()
            let enableTokenizer = (body["enableTokenizer"] as? Bool) ?? curSettings.verifyDefaultTokenizer
            let enableImageMode = (body["enableImageMode"] as? Bool) ?? curSettings.verifyDefaultImageMode
            let sampleCount = (body["sampleCount"] as? NSNumber)?.intValue ?? curSettings.verifyDefaultSamples
            let timeoutSec = (body["timeoutSec"] as? NSNumber)?.doubleValue ?? Double(curSettings.verifyTimeoutSec)

            guard !claimedModel.isEmpty else { return }
            let req = VerifyRequest(
                targetKind: kind,
                profileId: profileId,
                profileName: profileName,
                baseUrl: baseUrl,
                apiFormat: apiFormat,
                apiKey: apiKey,
                claimedModel: claimedModel,
                effort: effort,
                enableTokenizer: enableTokenizer,
                enableImageMode: enableImageMode,
                sampleCount: sampleCount,
                timeoutSec: timeoutSec
            )
            verifyQueue.async { [weak self] in
                guard let self = self else { return }
                let record = self.verifyRunner.run(request: req) { [weak self] progress in
                    self?.pushVerifyProgress(progress)
                }
                self.pushVerifyFinished(record)
                self.pushVerifyOverview(refreshEnv: false)
                self.bgQueue.async { [weak self] in
                    self?.pushLiveUpdate()
                }
            }

        case "cancelVerify":
            verifyRunner.cancelActiveJob()
            bgQueue.async { [weak self] in
                self?.pushVerifyOverview(refreshEnv: false)
            }

        case "saveVerifyProfile":
            let id = (body["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            let name = ((body["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let baseUrl = ((body["baseUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let apiFormat = (body["apiFormat"] as? String) ?? "responses"
            let defaultModel = ((body["defaultModel"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let defaultEffort = ((body["defaultEffort"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let apiKey = body["apiKey"] as? String
            guard !name.isEmpty, !baseUrl.isEmpty else { return }
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let prof = VerifyApiProfile(
                    id: id,
                    name: name,
                    baseUrl: baseUrl,
                    apiFormat: apiFormat,
                    defaultModel: defaultModel,
                    defaultEffort: defaultEffort
                )
                _ = self.store.verifyStore.saveProfile(prof, apiKey: apiKey)
                self.pushVerifyOverview(refreshEnv: false)
            }

        case "deleteVerifyProfile":
            if let pid = body["id"] as? String, !pid.isEmpty {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    self.store.verifyStore.deleteProfile(id: pid)
                    self.pushVerifyOverview(refreshEnv: false)
                }
            }

        case "deleteVerifyRecord":
            if let rid = body["id"] as? String, !rid.isEmpty {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    self.store.verifyStore.deleteRecord(id: rid)
                    self.pushVerifyOverview(refreshEnv: false)
                    self.pushLiveUpdate()
                }
            }

        case "clearVerifyHistory":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.store.verifyStore.clearHistory()
                self.pushVerifyOverview(refreshEnv: false)
                self.pushLiveUpdate()
            }

        case "setVerifyExcludeProbes":
            if let enabled = body["enabled"] as? Bool {
                bgQueue.async { [weak self] in
                    guard let self = self else { return }
                    self.store.settingsStore.update { $0.excludeVerifyProbeSessions = enabled }
                    self.pushVerifyOverview(refreshEnv: false)
                    self.pushLiveUpdate()
                }
            }

        case "saveVerifySettings":
            let excludeProbes = body["excludeProbeSessions"] as? Bool
            let showTab = body["showVerifyTab"] as? Bool
            let defaultSamples = (body["defaultSamples"] as? NSNumber)?.intValue
            let timeoutSec = (body["timeoutSec"] as? NSNumber)?.intValue
            let defaultTok = body["defaultTokenizer"] as? Bool
            let defaultImg = body["defaultImageMode"] as? Bool
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                self.store.settingsStore.update { s in
                    if let v = excludeProbes { s.excludeVerifyProbeSessions = v }
                    if let v = showTab { s.showVerifyTab = v }
                    if let v = defaultSamples { s.verifyDefaultSamples = v }
                    if let v = timeoutSec { s.verifyTimeoutSec = v }
                    if let v = defaultTok { s.verifyDefaultTokenizer = v }
                    if let v = defaultImg { s.verifyDefaultImageMode = v }
                }
                self.pushVerifyOverview(refreshEnv: false)
                self.pushLiveUpdate()
            }

        case "installLmfpd":
            verifyQueue.async { [weak self] in
                guard let self = self else { return }
                let res = self.verifyRunner.installOrUpdateLmfpd()
                if let data = try? self.encoder.encode(res),
                   let jsStr = String(data: data, encoding: .utf8) {
                    DispatchQueue.main.async {
                        self.webView?.evaluateJavaScript("window.__pulseReceiveVerifyInstallResult && window.__pulseReceiveVerifyInstallResult(\(jsStr));")
                    }
                }
                self.pushVerifyOverview(refreshEnv: true)
            }

        case "exportVerifyJSON":
            let recordId = (body["recordId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let pretty = JSONEncoder()
                pretty.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                let data: Data?
                let defaultName: String
                if let rid = recordId, let rec = self.store.verifyStore.record(id: rid) {
                    data = try? pretty.encode(rec)
                    defaultName = "agent-pulse-verify-\(rec.normalizedClaimedModel)-\(String(rid.prefix(8))).json"
                } else {
                    let all = self.store.verifyStore.allRecords()
                    data = try? pretty.encode(all)
                    defaultName = "agent-pulse-verify-history.json"
                }
                guard let outData = data else { return }
                DispatchQueue.main.async {
                    self.saveWithPanel(defaultName: defaultName, content: outData, contentType: .json)
                }
            }

        case "exportConfig":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                let fmt = DateFormatter()
                fmt.locale = Locale(identifier: "en_US_POSIX")
                fmt.dateFormat = "yyyy-MM-dd"
                let day = fmt.string(from: Date())
                let backup = ConfigBackupPayload(
                    schemaVersion: 1,
                    appVersion: AppInfo.version,
                    exportedAt: ISO8601DateFormatter().string(from: Date()),
                    settings: self.store.settingsStore.get(),
                    pricingOverrides: self.store.pricing.currentOverrides()
                )
                let pretty = JSONEncoder()
                pretty.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                guard let data = try? pretty.encode(backup) else { return }
                DispatchQueue.main.async {
                    self.saveWithPanel(
                        defaultName: "agent-pulse-config-\(day).json",
                        content: data,
                        contentType: .json
                    )
                }
            }

        case "importConfig":
            DispatchQueue.main.async { [weak self] in
                self?.openConfigImportPanel()
            }

        case "getProviderIcons":
            pushProviderIcons()

        case "getRepoMeta":
            let force = (body["force"] as? Bool) ?? false
            updateQueue.async { [weak self] in
                self?.refreshRepoMeta(force: force)
            }

        case "getUpdateStatus":
            pushUpdateStatus(latestUpdateStatus)

        case "checkForUpdates":
            let force = (body["force"] as? Bool) ?? true
            updateQueue.async { [weak self] in
                guard let self = self else { return }
                let s = self.store.settingsStore.get()
                self.performUpdateCheck(force: force, allowAutoDownload: s.updateAutoDownload)
            }

        case "downloadUpdate":
            updateQueue.async { [weak self] in
                guard let self = self else { return }
                let s = self.store.settingsStore.get()
                let st = self.updater.downloadUpdate(settings: s) { [weak self] prog in
                    self?.pushUpdateStatus(prog)
                }
                self.pushUpdateStatus(st)
            }

        case "installUpdate":
            updateQueue.async { [weak self] in
                guard let self = self else { return }
                var st = self.updater.currentStatus()
                guard let zipPath = st.downloadedZipPath, !zipPath.isEmpty else {
                    st.state = "error"
                    st.message = L10n.t("未找到已下载的更新包，请重新下载", "Downloaded package not found, please download again", self.currentLanguage)
                    self.pushUpdateStatus(st)
                    return
                }
                st.state = "installing"
                self.pushUpdateStatus(st)
                let res = self.updater.prepareAndLaunchInstaller(zipPath: zipPath)
                if res.ok {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        NSApp.terminate(nil)
                    }
                } else {
                    st.state = "error"
                    st.message = res.message
                    self.pushUpdateStatus(st)
                }
            }

        case "openReleasePage":
            let raw = latestUpdateStatus.releaseUrl ?? "\(AppInfo.repoURL)/releases"
            if let url = URL(string: raw) {
                NSWorkspace.shared.open(url)
            }

        case "getChangelog":
            bgQueue.async { [weak self] in
                guard let self = self else { return }
                struct ChangelogPayload: Codable {
                    let ok: Bool
                    let version: String
                    let content: String
                    let repoUrl: String
                }
                let url = self.resolveChangelogURL()
                let content = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                let payload = ChangelogPayload(
                    ok: !content.isEmpty,
                    version: AppInfo.version,
                    content: content,
                    repoUrl: AppInfo.repoURL
                )
                guard let data = try? self.encoder.encode(payload),
                      let jsStr = String(data: data, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    self.webView?.evaluateJavaScript("window.__pulseReceiveChangelog && window.__pulseReceiveChangelog(\(jsStr));")
                }
            }

        default:
            break
        }
    }

    private func pushVerifyOverview(refreshEnv: Bool) {
        let env: VerifyEnvironmentStatus
        if refreshEnv || cachedVerifyEnv == nil {
            env = verifyRunner.detectEnvironment()
            cachedVerifyEnv = env
        } else {
            env = cachedVerifyEnv!
        }
        let curSettings = store.settingsStore.get()
        let overview = store.verifyStore.buildOverview(
            env: env,
            targetFilter: currentVerifyTargetFilter,
            verdictFilter: currentVerifyVerdictFilter,
            excludeProbeSessions: curSettings.excludeVerifyProbeSessions,
            activeJob: verifyRunner.currentProgress(),
            agentModelHints: VerifyModelCatalog.buildHints(historyByAgent: store.recentModelsByVerifyAgent()),
            strategy: VerifyStrategyConfig(settings: curSettings)
        )
        guard let data = try? encoder.encode(overview),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseReceiveVerify && window.__pulseReceiveVerify(\(jsStr));")
        }
    }

    private func pushVerifyProgress(_ progress: VerifyProgressEvent) {
        guard let data = try? encoder.encode(progress),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseVerifyProgress && window.__pulseVerifyProgress(\(jsStr));")
        }
    }

    private func pushVerifyFinished(_ record: VerifyRecord) {
        guard let data = try? encoder.encode(record),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseVerifyFinished && window.__pulseVerifyFinished(\(jsStr));")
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

    private func openConfigImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        let handleSelection: (URL) -> Void = { [weak self] url in
            guard let self = self else { return }
            self.bgQueue.async {
                let lang = self.currentLanguage
                guard let data = try? Data(contentsOf: url),
                      var decoded = try? JSONDecoder().decode(ConfigBackupPayload.self, from: data) else {
                    let msg = L10n.t("配置文件格式无效，请选择有效的 AgentPulse 备份 JSON", "Invalid config backup file", lang)
                    DispatchQueue.main.async {
                        self.webView?.evaluateJavaScript("window.__pulseConfigImportResult && window.__pulseConfigImportResult(false, '\(msg.replacingOccurrences(of: "'", with: "\\'"))');")
                    }
                    return
                }
                decoded.settings.sanitize()
                let restored = self.store.settingsStore.update { $0 = decoded.settings }
                self.store.pricing.saveOverrides(decoded.pricingOverrides)
                DispatchQueue.main.async {
                    self.setupMainMenu()
                    self.mainWindow?.title = AppInfo.name
                    let msg = L10n.t("配置与模型单价已导入并立即生效", "Settings and pricing rules imported", L10n.resolve(restored.language))
                    self.webView?.evaluateJavaScript("window.__pulseConfigImportResult && window.__pulseConfigImportResult(true, '\(msg.replacingOccurrences(of: "'", with: "\\'"))');")
                }
                self.pushLiveUpdate()
            }
        }
        if let win = mainWindow {
            panel.beginSheetModal(for: win) { resp in
                if resp == .OK, let url = panel.url {
                    handleSelection(url)
                }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            handleSelection(url)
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

    private func refreshRepoMeta(force: Bool) {
        let meta = updater.fetchRepoMeta(force: force)
        DispatchQueue.main.async { [weak self] in
            self?.latestRepoMeta = meta
        }
        guard let data = try? encoder.encode(meta),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseReceiveRepoMeta && window.__pulseReceiveRepoMeta(\(jsStr));")
        }
    }

    private func performUpdateCheck(force: Bool, allowAutoDownload: Bool) {
        var checking = latestUpdateStatus
        checking.state = "checking"
        checking.message = nil
        pushUpdateStatus(checking)

        let settings = store.settingsStore.get()
        let result = updater.checkForUpdates(settings: settings, force: force)
        pushUpdateStatus(result)

        if result.hasUpdate && allowAutoDownload && result.state == "available" {
            let dl = updater.downloadUpdate(settings: settings) { [weak self] prog in
                self?.pushUpdateStatus(prog)
            }
            pushUpdateStatus(dl)
        }
    }

    private func pushUpdateStatus(_ status: AppUpdateStatus) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.latestUpdateStatus = status
            if let snap = self.latestTodaySnapshot {
                self.statusItem.button?.toolTip = self.buildStatusBarTooltip(snap)
            }
        }
        guard let data = try? encoder.encode(status),
              let jsStr = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.webView?.evaluateJavaScript("window.__pulseReceiveUpdateStatus && window.__pulseReceiveUpdateStatus(\(jsStr));")
        }
    }

    // MARK: - App Menu

    private func setupMainMenu() {
        let lang = currentLanguage
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L10n.t("关于 \(AppInfo.name) (v\(AppInfo.version))", "About \(AppInfo.name) (v\(AppInfo.version))", lang), action: #selector(menuAbout), keyEquivalent: "")
        appMenu.addItem(withTitle: L10n.t("检查更新…", "Check for Updates…", lang), action: #selector(menuCheckForUpdates), keyEquivalent: "")
        appMenu.addItem(withTitle: L10n.t("更新记录…", "Release Notes…", lang), action: #selector(menuOpenChangelog), keyEquivalent: "")
        appMenu.addItem(withTitle: L10n.t("GitHub 仓库 (\(AppInfo.repoName))", "GitHub Repository (\(AppInfo.repoName))", lang), action: #selector(menuOpenGitHub), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: L10n.t("设置…", "Settings…", lang), action: #selector(menuOpenSettings), keyEquivalent: ",")
        appMenu.addItem(withTitle: L10n.t("打开总览", "Open Overview", lang), action: #selector(menuShowWindow), keyEquivalent: "0")
        appMenu.addItem(withTitle: L10n.t("立即刷新", "Refresh Now", lang), action: #selector(menuRefresh), keyEquivalent: "r")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: L10n.t("退出 \(AppInfo.name)", "Quit \(AppInfo.name)", lang), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: L10n.t("编辑", "Edit", lang))
        editMenu.addItem(withTitle: L10n.t("复制", "Copy", lang), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.t("粘贴", "Paste", lang), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.t("全选", "Select All", lang), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: L10n.t("窗口", "Window", lang))
        winMenu.addItem(withTitle: L10n.t("关闭窗口（最小化到菜单栏）", "Close Window (Keep in Menu Bar)", lang), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuShowWindow() { showMainWindow(selectTab: "overview") }
    @objc private func menuOpenSettings() { showMainWindow(selectTab: "settings") }
    @objc private func menuOpenChangelog() { showMainWindow(openChangelog: true) }
    @objc private func menuCheckForUpdates() {
        showMainWindow(selectTab: "settings", settingsSub: "about")
        updateQueue.async { [weak self] in
            guard let self = self else { return }
            let s = self.store.settingsStore.get()
            self.performUpdateCheck(force: true, allowAutoDownload: s.updateAutoDownload)
        }
    }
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
