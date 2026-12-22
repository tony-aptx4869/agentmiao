import Foundation

/// In-memory-only runtime state for one data source. Never persisted.
final class DataSourceRuntime {
    var snapshot: Any?
    var lastSuccessAt: Date?
    var lastError: String?
    var isFailed = false
    var backoffLevel = 0
    var nextAllowedAt: Date?
    var authBlocked = false
    var inFlight = false

    /// Detached copy for read-only UI access.
    func copy() -> DataSourceRuntime {
        let c = DataSourceRuntime()
        c.snapshot = snapshot
        c.lastSuccessAt = lastSuccessAt
        c.lastError = lastError
        c.isFailed = isFailed
        c.backoffLevel = backoffLevel
        c.nextAllowedAt = nextAllowedAt
        c.authBlocked = authBlocked
        c.inFlight = inFlight
        return c
    }
}

/// In-memory-only runtime state for one relay task. Never persisted.
final class RelayTaskRuntime {
    var lastSentAt: Date?
    var lastStatus: Int?
    var inFlight = false

    func copy() -> RelayTaskRuntime {
        let c = RelayTaskRuntime()
        c.lastSentAt = lastSentAt
        c.lastStatus = lastStatus
        c.inFlight = inFlight
        return c
    }
}

/// Owns the single 1-second ticker and all relay runtime state.
/// All runtime mutations and tick logic run on `queue`.
final class RelayScheduler {
    private static let maxBackoffSeconds: TimeInterval = 15 * 60

    private let config: ConfigStore
    private let queue = DispatchQueue(label: "vip.aptx4869.agentmiao.relay.scheduler")
    private let fetcher: DataSourceFetcher
    private let sender: RelaySender

    /// Touched only on the main thread.
    private var timer: Timer?
    private var firstTickPending = false
    private var runtimes: [UUID: DataSourceRuntime] = [:]
    private var taskRuntimes: [UUID: RelayTaskRuntime] = [:]
    private var nextDueAt: [UUID: Date] = [:]
    private var taskNextDueAt: [UUID: Date] = [:]
    private var sourceSignatures: [UUID: String] = [:]

    init(config: ConfigStore = .shared, fetcher: DataSourceFetcher? = nil, sender: RelaySender? = nil) {
        self.config = config
        self.fetcher = fetcher ?? DataSourceFetcher(config: config)
        self.sender = sender ?? RelaySender(config: config)
    }

    // MARK: - Lifecycle

    func start() {
        guard config.relayEnabled else {
            stop()
            return
        }
        invalidateTickerOnMain()
        queue.async { [weak self] in
            guard let self else { return }
            self.reconcileLocked()
            self.firstTickPending = true
        }
        installTickerOnMain()
    }

    func stop() {
        invalidateTickerOnMain()
        queue.async { [weak self] in
            self?.firstTickPending = false
        }
    }

    /// Reconcile runtime dictionaries with current config after any edit.
    func reschedule() {
        queue.async { [weak self] in
            guard let self else { return }
            self.reconcileLocked()
            if self.config.relayEnabled {
                self.installTickerOnMain()
            } else {
                self.invalidateTickerOnMain()
            }
        }
    }

    // MARK: - Manual triggers

    func fetchNow(id: UUID) {
        queue.async { [weak self] in
            guard let self,
                  let source = self.config.dataSources.first(where: { $0.id == id }) else { return }
            self.fireFetch(source, now: Date(), manual: true)
        }
    }

    func sendNow(id: UUID) {
        queue.async { [weak self] in
            guard let self,
                  let task = self.config.relayTasks.first(where: { $0.id == id }) else { return }
            self.fireSend(task, manual: true)
        }
    }

    // MARK: - Read-only UI accessors

    func runtime(for id: UUID) -> DataSourceRuntime? {
        var result: DataSourceRuntime?
        queue.sync { result = runtimes[id]?.copy() }
        return result
    }

    func taskRuntime(for id: UUID) -> RelayTaskRuntime? {
        var result: RelayTaskRuntime?
        queue.sync { result = taskRuntimes[id]?.copy() }
        return result
    }

    // MARK: - Ticker

    private func installTickerOnMain() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.config.relayEnabled, self.timer == nil else { return }
            self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.tick() }
            }
        }
    }

    private func invalidateTickerOnMain() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.timer?.invalidate()
                self?.timer = nil
            }
            return
        }
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard config.relayEnabled else { return }
        reconcileLocked()
        let now = Date()
        let sources = config.dataSources
        let tasks = config.relayTasks

        if firstTickPending {
            firstTickPending = false
            for source in sources where source.enabled {
                nextDueAt[source.id] = now
                fireFetch(source, now: now, manual: false)
            }
            for task in tasks where task.enabled {
                taskNextDueAt[task.id] = now
                fireSend(task, manual: false)
            }
            return
        }

        for source in sources where source.enabled {
            guard let due = nextDueAt[source.id], now >= due else { continue }
            fireFetch(source, now: now, manual: false)
        }
        for task in tasks where task.enabled {
            guard let due = taskNextDueAt[task.id], now >= due else { continue }
            fireSend(task, manual: false)
        }
    }

    // MARK: - Reconciliation

    private func reconcileLocked() {
        let sources = config.dataSources
        let tasks = config.relayTasks
        let sourceIDs = Set(sources.map(\.id))
        let taskIDs = Set(tasks.map(\.id))

        for id in runtimes.keys where !sourceIDs.contains(id) {
            runtimes.removeValue(forKey: id)
            nextDueAt.removeValue(forKey: id)
            sourceSignatures.removeValue(forKey: id)
        }
        for id in taskRuntimes.keys where !taskIDs.contains(id) {
            taskRuntimes.removeValue(forKey: id)
            taskNextDueAt.removeValue(forKey: id)
        }

        let now = Date()
        for source in sources {
            let sig = signature(of: source)
            if let runtime = runtimes[source.id] {
                if sourceSignatures[source.id] != sig {
                    runtime.authBlocked = false
                    runtime.backoffLevel = 0
                    runtime.nextAllowedAt = nil
                    nextDueAt[source.id] = now
                    sourceSignatures[source.id] = sig
                }
            } else {
                runtimes[source.id] = DataSourceRuntime()
                nextDueAt[source.id] = now
                sourceSignatures[source.id] = sig
            }
        }
        for task in tasks where taskRuntimes[task.id] == nil {
            taskRuntimes[task.id] = RelayTaskRuntime()
            taskNextDueAt[task.id] = now
        }
    }

    private func signature(of source: DataSource) -> String {
        let headers = source.headers.map { "\($0.key)=\($0.value)" }.joined(separator: "|")
        return [
            source.url, source.method.rawValue, source.apiKey, headers,
            source.resultVariable.rawValue, source.extractPath, source.successCondition,
            "\(source.pollInterval)", source.pollUnit.rawValue, "\(source.enabled)",
            "\(source.timeoutSeconds)", source.trimPath, "\(source.trimMaxItems)", source.trimKeepFields
        ].joined(separator: "\u{1F}")
    }

    // MARK: - Firing

    private func fireFetch(_ source: DataSource, now: Date, manual: Bool) {
        guard let runtime = runtimes[source.id] else { return }
        if runtime.inFlight {
            RelayLog.write("relay fetch skipped inFlight source=\(source.name) id=\(source.id.uuidString)",
                           config: config)
            return
        }
        if !manual {
            if runtime.authBlocked { return }
            if let next = runtime.nextAllowedAt, now < next { return }
        }
        runtime.inFlight = true
        let started = Date()
        fetcher.fetch(source) { [weak self] result in
            guard let self else { return }
            self.queue.async { self.handleFetch(result, for: source, started: started) }
        }
    }

    private func handleFetch(_ result: Result<Any, FetchFailure>, for source: DataSource, started: Date) {
        guard let runtime = runtimes[source.id] else { return }
        runtime.inFlight = false
        let finished = Date()
        let base = baseInterval(source)

        switch result {
        case .success(let snapshot):
            runtime.snapshot = snapshot
            runtime.lastSuccessAt = finished
            runtime.lastError = nil
            runtime.isFailed = false
            runtime.backoffLevel = 0
            runtime.nextAllowedAt = nil
            runtime.authBlocked = false
            nextDueAt[source.id] = started.addingTimeInterval(base)
        case .failure(let failure):
            runtime.isFailed = true
            runtime.lastError = failure.reason
            switch failure {
            case .retryableBackoff:
                runtime.backoffLevel = min(runtime.backoffLevel + 1, 30)
                let interval = backoffInterval(source, level: runtime.backoffLevel)
                runtime.nextAllowedAt = started.addingTimeInterval(interval)
                nextDueAt[source.id] = runtime.nextAllowedAt
            case .authBlocked:
                runtime.authBlocked = true
                runtime.nextAllowedAt = nil
                nextDueAt[source.id] = .distantFuture
            case .other:
                runtime.backoffLevel = 0
                runtime.nextAllowedAt = nil
                nextDueAt[source.id] = started.addingTimeInterval(base)
            }
        }
    }

    private func fireSend(_ task: RelayTask, manual: Bool) {
        guard let runtime = taskRuntimes[task.id] else { return }
        if runtime.inFlight {
            RelayLog.write("relay send skipped inFlight task=\(task.name) id=\(task.id.uuidString)",
                           config: config)
            return
        }
        let states = Dictionary(uniqueKeysWithValues: config.dataSources.map { source in
            let rt = runtimes[source.id]
            return (source.id, RelaySourceState(snapshot: rt?.snapshot, isFailed: rt?.isFailed ?? true))
        })
        let resolution = sender.resolve(task, sources: config.dataSources, states: states)
        runtime.inFlight = true
        let trigger = manual ? "manual" : "auto"
        let started = Date()
        sender.send(task, resolution: resolution, trigger: trigger) { [weak self] outcome in
            guard let self else { return }
            self.queue.async {
                guard let rt = self.taskRuntimes[task.id] else { return }
                rt.inFlight = false
                switch outcome {
                case .success(let status):
                    rt.lastSentAt = Date()
                    rt.lastStatus = status
                case .failure(let status, _):
                    rt.lastStatus = status
                }
                self.taskNextDueAt[task.id] = started.addingTimeInterval(self.heartbeat(task))
            }
        }
    }

    // MARK: - Timing

    private func baseInterval(_ source: DataSource) -> TimeInterval {
        let count = TimeInterval(max(1, source.pollInterval))
        return count * (source.pollUnit == .minutes ? 60 : 1)
    }

    private func backoffInterval(_ source: DataSource, level: Int) -> TimeInterval {
        var interval = baseInterval(source)
        for _ in 0..<max(0, level) {
            if interval >= Self.maxBackoffSeconds { return Self.maxBackoffSeconds }
            interval = min(interval * 2, Self.maxBackoffSeconds)
        }
        return min(interval, Self.maxBackoffSeconds)
    }

    private func heartbeat(_ task: RelayTask) -> TimeInterval {
        TimeInterval(max(1, task.heartbeatSeconds))
    }
}
