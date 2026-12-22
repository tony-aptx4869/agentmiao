import Foundation
import OSLog

enum LogCategory: String, CaseIterable {
    case ui      // user actions: tab switches, setting changes
    case push    // webhook pushes
    case state   // WorkBuddy state changes
    case system  // lifecycle, heartbeat, hooks installation

    var logger: Logger { Logger(subsystem: "vip.aptx4869.agentmiao", category: rawValue) }
}

/// Dual-write logging: OSLog (Console.app, subsystem vip.aptx4869.agentmiao)
/// + daily files under ~/Library/Logs/AgentMiao/ (7-day retention).
final class AppLogger {
    static let shared = AppLogger()

    private let queue = DispatchQueue(label: "vip.aptx4869.agentmiao.logger")
    private var fileHandle: FileHandle?
    private var currentDateStamp = ""
    private let retentionDays = 7

    static let logDirectory: URL = {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/AgentMiao", isDirectory: true)
    }()

    private init() {
        queue.async { self.pruneOldFiles() }
    }

    func log(_ category: LogCategory, _ message: String) {
        category.logger.info("\(message, privacy: .public)")
        let line = "[\(Self.timestamp())] [\(category.rawValue)] \(message)\n"
        queue.async { self.write(line) }
    }

    func logRelay(_ message: String, secrets: [String] = [], sensitiveHeaders: Set<String> = []) {
        log(.system, Redaction.redact(message, secrets: secrets, sensitiveHeaderNames: sensitiveHeaders))
    }

    // MARK: - File output

    private static func timestamp() -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return df.string(from: Date())
    }

    private static func dateStamp() -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }

    private func write(_ line: String) {
        let stamp = Self.dateStamp()
        if stamp != currentDateStamp {
            fileHandle?.closeFile()
            fileHandle = nil
            currentDateStamp = stamp
        }
        if fileHandle == nil {
            let fm = FileManager.default
            try? fm.createDirectory(at: Self.logDirectory, withIntermediateDirectories: true)
            let url = Self.logDirectory.appendingPathComponent("AgentMiao-\(stamp).log")
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil)
            }
            fileHandle = try? FileHandle(forWritingTo: url)
            fileHandle?.seekToEndOfFile()
        }
        if let data = line.data(using: .utf8) {
            fileHandle?.write(data)
        }
    }

    private func pruneOldFiles() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Self.logDirectory,
                                                      includingPropertiesForKeys: [.creationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-TimeInterval(retentionDays) * 86400)
        for url in files where url.pathExtension == "log" {
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
            if created < cutoff { try? fm.removeItem(at: url) }
        }
    }
}
