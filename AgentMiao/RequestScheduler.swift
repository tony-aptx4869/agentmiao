import Foundation

/// Owns per-request heartbeat timing and state-triggered sends.
/// Scheduling lives here so AppDelegate only forwards state transitions.
final class RequestScheduler {
    private let config = ConfigStore.shared
    private var timer: Timer?
    private var currentStatusProvider: (() -> AgentStatus)?
    private var lastFired: [UUID: Date] = [:]

    func start(currentStatusProvider: @escaping () -> AgentStatus) {
        stop()
        self.currentStatusProvider = currentStatusProvider
        syncTracking()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        AppLogger.shared.log(.system, "request scheduler started, default heartbeat=\(config.heartbeatInterval)s")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        currentStatusProvider = nil
    }

    /// Reconcile tracked request IDs after the request list changes.
    func reschedule() {
        syncTracking()
        AppLogger.shared.log(.system, "request scheduler rescheduled, default heartbeat=\(config.heartbeatInterval)s")
    }

    func fireStateChange(status: AgentStatus) {
        guard config.pushEnabled else { return }
        let now = Date()
        for rule in config.webRequests where rule.isEnabled && rule.trigger != .heartbeat && rule.boundStates.contains(status.state) {
            send(rule, status: status, kind: .state)
            lastFired[rule.id] = now
        }
    }

    // MARK: - Timing

    private func syncTracking() {
        let heartbeatRules = config.webRequests.filter { $0.isEnabled && $0.trigger != .state }
        let live = Set(heartbeatRules.map { $0.id })
        for id in lastFired.keys where !live.contains(id) { lastFired.removeValue(forKey: id) }
        let now = Date()
        for rule in heartbeatRules where lastFired[rule.id] == nil {
            lastFired[rule.id] = now
        }
    }

    private func tick() {
        guard config.pushEnabled else { return }
        let status = currentStatusProvider?() ?? AgentStatus(state: .available)
        let now = Date()

        for rule in config.webRequests where rule.isEnabled && rule.trigger != .state && rule.boundStates.contains(status.state) {
            let interval = max(1, rule.heartbeatInterval ?? config.heartbeatInterval)
            let last = lastFired[rule.id] ?? now
            guard now.timeIntervalSince(last) >= TimeInterval(interval) else { continue }
            send(rule, status: status, kind: .heartbeat)
            lastFired[rule.id] = now
        }
    }

    private func send(_ rule: WebRequestRule, status: AgentStatus, kind: PushKind) {
        WebhookPusher.shared.push(rule: rule, status: status, kind: kind, config: config)
    }
}
