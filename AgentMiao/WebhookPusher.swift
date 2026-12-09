import Foundation
import OSLog

/// Sends one configured web request. Scheduling is handled by RequestScheduler.
final class WebhookPusher {
    static let shared = WebhookPusher()

    private let session = URLSession(configuration: .ephemeral)
    private let log = Logger(subsystem: "vip.aptx4869.agentmiao", category: "push")

    /// Called on the main thread with a human-readable result.
    var onResult: (String) -> Void = { _ in }

    func push(rule: WebRequestRule, status: AgentStatus, kind: PushKind, config: ConfigStore) {
        guard config.pushEnabled else {
            AppLogger.shared.log(.push, "\(rule.name): skipped (push disabled)")
            return
        }
        let urlString = rule.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !urlString.isEmpty, let url = URL(string: urlString) else {
            AppLogger.shared.log(.push, "\(rule.name): skipped (invalid URL)")
            report("\(rule.name): " + NSLocalizedString("Failed", comment: "") + ": " + NSLocalizedString("Invalid URL", comment: ""))
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = rule.method.rawValue
        request.timeoutInterval = 15

        let scheme = config.iconScheme(with: rule.iconSchemeID) ?? config.iconSchemes.first
        var mergedHeaders: [String: String] = ["Content-Type": "application/json"]
        for header in config.headers + rule.headers where !header.key.isEmpty {
            let key = header.key
            if let existing = mergedHeaders.keys.first(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
                mergedHeaders.removeValue(forKey: existing)
            }
            mergedHeaders[key] = config.render(header.value, status: status, iconScheme: scheme)
        }
        for (key, value) in mergedHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        var bodyString = ""
        if rule.method != .GET {
            bodyString = config.render(rule.bodyTemplate, status: status, iconScheme: scheme)
            request.httpBody = bodyString.data(using: .utf8)
        }

        AppLogger.shared.log(.push, "\(rule.name) \(rule.method.rawValue) \(urlString) kind=\(kind.rawValue) body=\(ConfigStore.compactJSONString(bodyString))")
        let start = Date()
        session.dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            let elapsed = Int(Date().timeIntervalSince(start) * 1000)
            if let error {
                AppLogger.shared.log(.push, "\(rule.name) failed in \(elapsed)ms: \(error.localizedDescription)")
            } else if let http = response as? HTTPURLResponse {
                AppLogger.shared.log(.push, "\(rule.name) HTTP \(http.statusCode) in \(elapsed)ms")
            }

            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.timeZone = .current
            df.dateFormat = "HH:mm:ss"
            let time = df.string(from: Date())
            let text: String
            if let error {
                text = "\(rule.name): \(NSLocalizedString("Failed", comment: "")): \(error.localizedDescription) \(time)"
                self.log.error("push failed: \(error.localizedDescription, privacy: .public)")
            } else if let http = response as? HTTPURLResponse {
                let ok = (200..<300).contains(http.statusCode)
                let label = ok ? NSLocalizedString("Success", comment: "") : NSLocalizedString("Failed", comment: "")
                text = "\(rule.name): \(label) (\(http.statusCode)) \(time)"
                if !ok { self.log.error("push returned HTTP \(http.statusCode)") }
            } else {
                text = "\(rule.name): \(NSLocalizedString("Failed", comment: "")): \(NSLocalizedString("Unknown", comment: "")) \(time)"
            }
            DispatchQueue.main.async { self.onResult(text) }
        }.resume()
    }

    private func report(_ text: String) {
        DispatchQueue.main.async { [weak self] in self?.onResult(text) }
    }
}
