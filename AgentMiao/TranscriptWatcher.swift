import Foundation

/// Tails a WorkBuddy transcript (.jsonl) to detect a pending AskUserQuestion
/// in real time: `function_call` without a matching `function_call_result`.
///
/// Rationale: desktop WorkBuddy fires PreToolUse/PostToolUse hooks for
/// AskUserQuestion only when the user answers, so hooks alone cannot express
/// the "waiting for user" state. The transcript, however, records the
/// function_call the moment the question card appears.
final class TranscriptWatcher {
    /// Called on main queue whenever the pending state flips.
    var onPendingChange: (Bool) -> Void = { _ in }

    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var offset: UInt64 = 0
    private var buffer = Data()
    private var pendingCalls = Set<String>()
    private(set) var isPending = false
    private(set) var watchedPath: String?

    func watch(url: URL) {
        guard url.path != watchedPath else { return }
        stop()
        watchedPath = url.path
        pendingCalls.removeAll()
        buffer = Data()
        offset = 0
        setPending(false)

        guard FileManager.default.fileExists(atPath: url.path) else {
            AppLogger.shared.log(.state, "transcript not found: \(url.path)")
            return
        }
        fd = open(url.path, O_RDONLY | O_EVTONLY)
        guard fd >= 0 else {
            AppLogger.shared.log(.state, "transcript open failed: \(url.path)")
            return
        }
        readNewBytes() // initial scan
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend],
            queue: .main
        )
        src.setEventHandler { [weak self] in self?.readNewBytes() }
        src.setCancelHandler { [fd] in close(fd) }
        src.resume()
        source = src
        AppLogger.shared.log(.state, "watching transcript: \(url.lastPathComponent) pending=\(isPending)")
    }

    func stop() {
        source?.cancel()
        source = nil
        fd = -1
        watchedPath = nil
    }

    // MARK: - Tailing

    private func readNewBytes() {
        guard fd >= 0 else { return }
        // Guard against truncation/rotation.
        let size = lseek(fd, 0, SEEK_END)
        if size >= 0 && UInt64(size) < offset {
            offset = 0
            buffer = Data()
            pendingCalls.removeAll()
            setPending(false)
        }
        lseek(fd, off_t(offset), SEEK_SET)
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            data.append(contentsOf: chunk[0..<n])
        }
        guard !data.isEmpty else { return }
        offset += UInt64(data.count)
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer.prefix(upTo: nl))
            buffer = Data(buffer.suffix(from: buffer.index(after: nl)))
            if !line.isEmpty { processLine(line) }
        }
    }

    private func processLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String,
              (obj["name"] as? String) == "AskUserQuestion",
              let callId = obj["callId"] as? String else { return }
        switch type {
        case "function_call":
            pendingCalls.insert(callId)
        case "function_call_result":
            pendingCalls.remove(callId)
        default:
            return
        }
        setPending(!pendingCalls.isEmpty)
    }

    private func setPending(_ pending: Bool) {
        guard pending != isPending else { return }
        isPending = pending
        AppLogger.shared.log(.state, "question pending -> \(pending)")
        onPendingChange(pending)
    }

    deinit { stop() }
}
