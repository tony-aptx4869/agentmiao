import Foundation

/// Watches ~/.workbuddy/status-monitor/sessions/ where each WorkBuddy session
/// keeps its own <session_id>.json (written by hook_report.sh).
/// The app aggregates per-session states; SessionEnd deletes the file.
final class StateWatcher {
    static let directoryURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".workbuddy/status-monitor/sessions", isDirectory: true)
    }()

    /// Sessions whose file has not been updated within this interval are
    /// treated as dead (e.g. WorkBuddy crashed before SessionEnd fired).
    static let staleInterval: TimeInterval = 30 * 60

    var onChange: () -> Void = {}

    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var pendingRead: DispatchWorkItem?

    func start() {
        try? FileManager.default.createDirectory(at: Self.directoryURL, withIntermediateDirectories: true)
        fd = open(Self.directoryURL.path, O_EVTONLY)
        guard fd >= 0 else {
            NSLog("[StateWatcher] failed to open %@", Self.directoryURL.path)
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        src.setEventHandler { [weak self] in self?.scheduleRead() }
        src.setCancelHandler { [fd] in close(fd) }
        src.resume()
        source = src
    }

    /// Debounced: hook writes tmp file then renames, producing multiple events.
    private func scheduleRead() {
        pendingRead?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.onChange() }
        pendingRead = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
    }

    /// All live sessions keyed by session id. Stale files are ignored and removed.
    func readAll() -> [String: AgentStatus] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Self.directoryURL,
                                                      includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return [:] }
        let cutoff = Date().addingTimeInterval(-Self.staleInterval)
        var result: [String: AgentStatus] = [:]
        for url in files where url.pathExtension == "json" {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let mtime, mtime < cutoff {
                try? fm.removeItem(at: url)
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let status = try? JSONDecoder().decode(AgentStatus.self, from: data),
                  !status.sessionID.isEmpty else { continue }
            result[status.sessionID] = status
        }
        return result
    }

    deinit {
        pendingRead?.cancel()
        source?.cancel()
    }
}
