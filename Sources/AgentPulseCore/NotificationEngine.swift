import Foundation

public struct PulseNotificationEvent: Codable, Equatable {
    public var id: String
    public var dedupKey: String
    /// "BRIDGE_ATTENTION" | "BRIDGE_TASK" | "BRIDGE_ALERT" | "TOKEN_ALERT"
    public var category: String
    public var title: String
    public var subtitle: String?
    public var body: String
    public var playSound: Bool
    /// "focus_gemini" | "open_bridge_task" | "open_bridge" | "open_session" | "open_alerts"
    public var actionKind: String
    public var targetId: String?
    public var isCritical: Bool

    public init(
        id: String,
        dedupKey: String,
        category: String,
        title: String,
        subtitle: String? = nil,
        body: String,
        playSound: Bool = true,
        actionKind: String,
        targetId: String? = nil,
        isCritical: Bool = false
    ) {
        self.id = id
        self.dedupKey = dedupKey
        self.category = category
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.playSound = playSound
        self.actionKind = actionKind
        self.targetId = targetId
        self.isCritical = isCritical
    }
}

/// Stateful transition & cooldown evaluator for macOS native notifications.
/// First evaluation seeds a silent baseline so app launch never floods historical alerts.
public final class NotificationEngine {
    private let lock = NSLock()
    private var seeded = false
    private var lastTaskStatuses: [String: String] = [:]
    private var activeConditionKeys: Set<String> = []
    private var lastSentAt: [String: TimeInterval] = [:]

    public init() {}

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        seeded = false
        lastTaskStatuses.removeAll()
        activeConditionKeys.removeAll()
        lastSentAt.removeAll()
    }

    public func evaluate(
        snapshot: DashboardPayload,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> [PulseNotificationEvent] {
        lock.lock()
        defer { lock.unlock() }

        let settings = snapshot.settings
        let cooldownSec = TimeInterval(max(1, settings.notifyCooldownMinutes) * 60)

        // Collect current Bridge task statuses
        var currentTasks: [String: BridgeTaskItem] = [:]
        if let br = snapshot.geminiBridge, br.installed {
            for t in br.recentTasks { currentTasks[t.taskId] = t }
            for t in br.activeTasks { currentTasks[t.taskId] = t }
        }

        // Collect current active condition keys & builders
        var nextConditions: Set<String> = []
        var conditionBuilders: [String: () -> PulseNotificationEvent] = [:]

        if let br = snapshot.geminiBridge, br.installed {
            if let health = br.health {
                if health.geminiRunning && !health.geminiResponsive {
                    let key = "bridge_unresponsive"
                    nextConditions.insert(key)
                    conditionBuilders[key] = {
                        PulseNotificationEvent(
                            id: "ap-\(key)-\(Int(now))",
                            dedupKey: key,
                            category: "BRIDGE_ATTENTION",
                            title: "Gemini.app 窗口未响应",
                            subtitle: "Gemini Task Bridge",
                            body: "后台检测到 Gemini.app 窗口无响应，点击通知唤起检查或重启。",
                            playSound: settings.notifySoundEnabled,
                            actionKind: "focus_gemini",
                            targetId: nil,
                            isCritical: true
                        )
                    }
                }
                if health.isStale {
                    let key = "bridge_daemon_down"
                    nextConditions.insert(key)
                    conditionBuilders[key] = {
                        PulseNotificationEvent(
                            id: "ap-\(key)-\(Int(now))",
                            dedupKey: key,
                            category: "BRIDGE_ALERT",
                            title: "Gemini Bridge 守护进程失联",
                            subtitle: "LaunchAgent 心跳超时",
                            body: "后台守护进程已停止响应，点击打开 Gemini Bridge 面板一键重启。",
                            playSound: settings.notifySoundEnabled,
                            actionKind: "open_bridge",
                            targetId: nil,
                            isCritical: true
                        )
                    }
                } else if !health.axTrusted {
                    let key = "bridge_ax_missing"
                    nextConditions.insert(key)
                    conditionBuilders[key] = {
                        PulseNotificationEvent(
                            id: "ap-\(key)-\(Int(now))",
                            dedupKey: key,
                            category: "BRIDGE_ALERT",
                            title: "Gemini Bridge 缺少辅助功能权限",
                            subtitle: "TCC Accessibility 未授权",
                            body: "Python.app 辅助功能权限未生效，点击前往 Bridge 设置修复。",
                            playSound: settings.notifySoundEnabled,
                            actionKind: "open_bridge",
                            targetId: nil,
                            isCritical: true
                        )
                    }
                }
            }
            if br.diagnostics.overQuotaModes > 0 {
                let key = "bridge_over_quota"
                nextConditions.insert(key)
                conditionBuilders[key] = {
                    PulseNotificationEvent(
                        id: "ap-\(key)-\(Int(now))",
                        dedupKey: key,
                        category: "BRIDGE_ALERT",
                        title: "Gemini.app 检测到配额超限",
                        subtitle: "diagnostic.log · over quota",
                        body: "客户端诊断日志出现模型配额超限告警，点击查看用量限额与任务状态。",
                        playSound: settings.notifySoundEnabled,
                        actionKind: "open_bridge",
                        targetId: nil,
                        isCritical: true
                    )
                }
            }
        }

        // Token / Context critical & cache cliff alerts (excluding bridge alerts handled above)
        let mutedSet = Set(settings.mutedAlertIds)
        for alert in snapshot.alerts {
            guard alert.isActive && !mutedSet.contains(alert.id) && alert.source != "gemini-bridge" else { continue }
            guard alert.severity == "critical" || alert.kind == "cache_cliff" else { continue }
            let key = "token_alert:\(alert.id)"
            nextConditions.insert(key)
            conditionBuilders[key] = {
                let isCliff = alert.kind == "cache_cliff"
                return PulseNotificationEvent(
                    id: "ap-\(alert.id)-\(Int(now))",
                    dedupKey: key,
                    category: "TOKEN_ALERT",
                    title: isCliff ? "Prompt Cache 断崖预警" : "会话上下文高危预警",
                    subtitle: alert.displayLabel.isEmpty ? alert.title : alert.displayLabel,
                    body: alert.message.isEmpty ? alert.detail : alert.message,
                    playSound: settings.notifySoundEnabled,
                    actionKind: !alert.conversationId.isEmpty ? "open_session" : "open_alerts",
                    targetId: !alert.conversationId.isEmpty ? alert.conversationId : nil,
                    isCritical: alert.severity == "critical"
                )
            }
        }

        // First call establishes a silent baseline so launch never floods old states
        if !seeded {
            seeded = true
            for (tid, t) in currentTasks {
                lastTaskStatuses[tid] = t.status
            }
            activeConditionKeys = nextConditions
            return []
        }

        var emitted: [PulseNotificationEvent] = []

        if settings.notificationsEnabled && settings.enableBridgeModule && settings.notifyBridgeEvents {
            for (tid, t) in currentTasks {
                let prev = lastTaskStatuses[tid]
                if prev != t.status {
                    let dedup = "bridge_task:\(tid):\(t.status)"
                    let canSend = (now - (lastSentAt[dedup] ?? 0)) >= cooldownSec
                    if canSend {
                        switch t.status {
                        case "needs_attention":
                            emitted.append(PulseNotificationEvent(
                                id: "ap-br-attn-\(tid)-\(Int(now))",
                                dedupKey: dedup,
                                category: "BRIDGE_ATTENTION",
                                title: "Gemini.app 等待你的确认",
                                subtitle: t.geminiTitle.isEmpty ? t.pairId : t.geminiTitle,
                                body: "任务 \(tid) 出现确认卡片（Needs attention），点击通知立即切到 Gemini.app 处理。",
                                playSound: settings.notifySoundEnabled,
                                actionKind: "focus_gemini",
                                targetId: tid,
                                isCritical: true
                            ))
                            lastSentAt[dedup] = now
                        case "timed_out", "unknown_timeout":
                            let reasonText = t.errorReason.map { "（\($0)）" } ?? ""
                            emitted.append(PulseNotificationEvent(
                                id: "ap-br-to-\(tid)-\(Int(now))",
                                dedupKey: dedup,
                                category: "BRIDGE_TASK",
                                title: "Gemini 任务已超时",
                                subtitle: t.geminiTitle.isEmpty ? t.pairId : t.geminiTitle,
                                body: "任务 \(tid) 超时未完成\(reasonText)，点击查看任务详情。",
                                playSound: settings.notifySoundEnabled,
                                actionKind: "open_bridge_task",
                                targetId: tid,
                                isCritical: true
                            ))
                            lastSentAt[dedup] = now
                        case "failed":
                            let reasonText = t.errorReason.map { "（\($0)）" } ?? ""
                            emitted.append(PulseNotificationEvent(
                                id: "ap-br-fail-\(tid)-\(Int(now))",
                                dedupKey: dedup,
                                category: "BRIDGE_TASK",
                                title: "Gemini 任务执行失败",
                                subtitle: t.geminiTitle.isEmpty ? t.pairId : t.geminiTitle,
                                body: "任务 \(tid) 执行失败\(reasonText)，点击查看日志与回执。",
                                playSound: settings.notifySoundEnabled,
                                actionKind: "open_bridge_task",
                                targetId: tid,
                                isCritical: false
                            ))
                            lastSentAt[dedup] = now
                        default:
                            break
                        }
                    }
                }
            }
        }

        // Update task status map & keep bounded
        for (tid, t) in currentTasks {
            lastTaskStatuses[tid] = t.status
        }
        if lastTaskStatuses.count > 400 {
            let liveKeys = Set(currentTasks.keys)
            lastTaskStatuses = lastTaskStatuses.filter { liveKeys.contains($0.key) }
        }

        // Evaluate newly entered condition keys
        if settings.notificationsEnabled {
            for key in nextConditions.sorted() {
                let isBridgeCond = key.hasPrefix("bridge_")
                let isTokenCond = key.hasPrefix("token_alert:")
                if isBridgeCond && (!settings.enableBridgeModule || !settings.notifyBridgeEvents) { continue }
                if isTokenCond && !settings.notifyTokenAlerts { continue }
                if !activeConditionKeys.contains(key) {
                    if (now - (lastSentAt[key] ?? 0)) >= cooldownSec, let builder = conditionBuilders[key] {
                        emitted.append(builder())
                        lastSentAt[key] = now
                    }
                }
            }
        }

        activeConditionKeys = nextConditions
        return emitted
    }
}
