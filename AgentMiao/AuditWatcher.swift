import Foundation

struct PendingApproval: Equatable {
    let toolCallId: String
    let sessionID: String
    let since: Date
}

/// Watches WorkBuddy's audit spool (~/.workbuddy/audit-log/spool/*.jsonl) to
/// detect a pending file-safety approval in real time:
/// `file-safety.needs-approval` without a resolving event for the same
/// `toolCallId` (e.g. `file-safety.approved` / `auto-approved`).
///
/// Rationale: approval dialogs produce no hook events while waiting, but the
/// audit spool records `needs-approval` the moment the dialog appears.
/// Sandbox-escalation approvals are NOT detectable (verified by experiment:
/// nothing is written anywhere until the user decides), so this module only
/// covers the file-safety category.
///
/// The module is self-contained: start()/stop() plus an onPendingChange
/// callback. Aggregation with other sources lives in AppDelegate.
final class AuditWatcher {
    static let spoolDirectoryURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".workbuddy/audit-log/spool", isDirectory: true)
    }()

    /// Pending approvals older than this are treated as orphaned
    /// (e.g. WorkBuddy was killed while the dialog was open).
    static let staleInterval: TimeInterval = 30 * 60

    /// Called on main queue whenever the pending state flips.
    var onPendingChange: (Bool) -> Void = { _ in }

    private(set) var isPending = false

    /// toolCallId -> approval details, including the originating WorkBuddy session.
    private(set) var pendingApprovals: [String: PendingApproval] = [:]

    // MARK: Spool directory watching (file created / removed)

    private var dirSource: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1

    // MARK: Per-file tailing

    private final class FileTail {
        var fd: Int32 = -1
        var offset: UInt64 = 0
        var buffer = Data()
        var source: DispatchSourceFileSystemObject?
    }
    /// path -> tail state
    private var tails: [String: FileTail] = [:]

    private var pruneTimer: Timer?

    /// False during the startup scan so replaying an already-resolved
    /// historical pair doesn't flip the state (and fire pushes) twice.
    private var notifying = true

    // MARK: - Lifecycle

    func start() {
        stop()
        notifying = false
        syncTails()
        notifying = true
        watchDirectory()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.pruneStale()
        }
        AppLogger.shared.log(.state, "audit watcher started, pending=\(pendingApprovals.count)")
        if isPending { onPendingChange(true) }
    }

    func stop() {
        pruneTimer?.invalidate()
        pruneTimer = nil
        dirSource?.cancel()
        dirSource = nil
        dirFD = -1
        for (_, tail) in tails { tail.source?.cancel() }
        tails.removeAll()
        pendingApprovals.removeAll()
        setPending(false)
    }

    // MARK: - Directory watching

    private func watchDirectory() {
        dirFD = open(Self.spoolDirectoryURL.path, O_EVTONLY)
        guard dirFD >= 0 else {
            AppLogger.shared.log(.state, "audit spool dir open failed: \(Self.spoolDirectoryURL.path)")
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: dirFD,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        src.setEventHandler { [weak self] in self?.syncTails() }
        src.setCancelHandler { [dirFD] in close(dirFD) }
        src.resume()
        dirSource = src
    }

    /// Reconcile tailers with the current directory contents:
    /// start tailing new files, drop removed ones.
    private func syncTails() {
        let fm = FileManager.default
        let paths = (try? fm.contentsOfDirectory(atPath: Self.spoolDirectoryURL.path))?
            .filter { $0.hasSuffix(".jsonl") }
            .map { Self.spoolDirectoryURL.appendingPathComponent($0).path } ?? []
        let live = Set(paths)

        for path in tails.keys where !live.contains(path) {
            tails[path]?.source?.cancel()
            tails.removeValue(forKey: path)
        }
        for path in paths where tails[path] == nil {
            startTail(path: path)
        }
    }

    private func startTail(path: String) {
        let tail = FileTail()
        tail.fd = open(path, O_RDONLY | O_EVTONLY)
        guard tail.fd >= 0 else { return }
        tails[path] = tail
        readNewBytes(tail: tail) // initial scan of existing content
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: tail.fd,
            eventMask: [.write, .extend],
            queue: .main
        )
        src.setEventHandler { [weak self] in self?.readNewBytes(tail: tail) }
        src.setCancelHandler { [fd = tail.fd] in close(fd) }
        src.resume()
        tail.source = src
    }

    // MARK: - Tailing

    private func readNewBytes(tail: FileTail) {
        let size = lseek(tail.fd, 0, SEEK_END)
        if size >= 0 && UInt64(size) < tail.offset {
            // Truncated/rotated: restart from the beginning. Pending entries
            // are kept; they will resolve or expire via the stale timer.
            tail.offset = 0
            tail.buffer = Data()
        }
        lseek(tail.fd, off_t(tail.offset), SEEK_SET)
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(tail.fd, &chunk, chunk.count)
            if n <= 0 { break }
            data.append(contentsOf: chunk[0..<n])
        }
        guard !data.isEmpty else { return }
        tail.offset += UInt64(data.count)
        tail.buffer.append(data)
        while let nl = tail.buffer.firstIndex(of: 0x0A) {
            let line = Data(tail.buffer.prefix(upTo: nl))
            tail.buffer = Data(tail.buffer.suffix(from: tail.buffer.index(after: nl)))
            if !line.isEmpty { processLine(line) }
        }
    }

    // MARK: - Event handling

    private func processLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["category"] as? String) == "file-safety",
              let eventType = obj["eventType"] as? String,
              let toolCallId = obj["toolCallId"] as? String else { return }

        if eventType.hasSuffix("needs-approval") {
            let ts = (obj["timestamp"] as? TimeInterval).map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
            // Ignore events that are already orphaned at scan time.
            guard ts > Date().addingTimeInterval(-Self.staleInterval) else { return }
            let sid = obj["sessionId"] as? String ?? ""
            pendingApprovals[toolCallId] = PendingApproval(toolCallId: toolCallId, sessionID: sid, since: ts)
            AppLogger.shared.log(.state, "approval pending += \(toolCallId) session=\(sid) (\(eventType))")
        } else if pendingApprovals.removeValue(forKey: toolCallId) != nil {
            // approved / auto-approved / denied / ... resolves the wait.
            AppLogger.shared.log(.state, "approval resolved -= \(toolCallId) (\(eventType))")
        } else {
            return
        }
        setPending(!pendingApprovals.isEmpty)
    }

    /// Drop approvals that never resolved (WorkBuddy killed mid-dialog).
    private func pruneStale() {
        let cutoff = Date().addingTimeInterval(-Self.staleInterval)
        let before = pendingApprovals.count
        pendingApprovals = pendingApprovals.filter { $0.value.since > cutoff }
        if pendingApprovals.count != before {
            AppLogger.shared.log(.state, "approval pruned \(before - pendingApprovals.count) stale entrie(s)")
            setPending(!pendingApprovals.isEmpty)
        }
    }

    private func setPending(_ pending: Bool) {
        guard pending != isPending else { return }
        isPending = pending
        AppLogger.shared.log(.state, "approval pending -> \(pending)")
        if notifying { onPendingChange(pending) }
    }

    deinit { stop() }
}
