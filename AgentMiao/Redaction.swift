import Foundation

enum Redaction {
    private static let redacted = "[REDACTED]"
    private static let knownSensitiveHeaders: Set<String> = [
        "authorization",
        "cookie",
        "set-cookie",
        "x-api-key",
        "api-key",
        "x-auth-token",
        "proxy-authorization"
    ]

    static func redact(_ message: String, secrets: [String], sensitiveHeaderNames: Set<String>) -> String {
        var result = message
        let needles = Set(secrets.filter { !$0.isEmpty }).sorted { left, right in
            left.count == right.count ? left < right : left.count > right.count
        }
        for needle in needles {
            result = result.replacingOccurrences(of: needle, with: redacted)
        }

        var names = knownSensitiveHeaders
        for name in sensitiveHeaderNames {
            let normalized = normalize(name)
            if !normalized.isEmpty { names.insert(normalized) }
        }
        for name in names.sorted(by: { $0.count == $1.count ? $0 < $1 : $0.count > $1.count }) {
            result = redactHeaderValue(in: result, named: name)
        }
        return result
    }

    static func isSensitiveHeader(_ key: String) -> Bool {
        let normalized = normalize(key)
        guard !normalized.isEmpty else { return false }
        return knownSensitiveHeaders.contains(normalized)
            || normalized.contains("token")
            || normalized.contains("secret")
    }

    static func redactHeaders(
        _ headers: [String: String],
        secrets: [String],
        sensitiveHeaderNames: Set<String> = []
    ) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in headers {
            if isSensitiveHeader(key) { continue }
            if sensitiveHeaderNames.contains(where: { normalize($0) == normalize(key) }) { continue }
            result[key] = redact(value, secrets: secrets, sensitiveHeaderNames: sensitiveHeaderNames)
        }
        return result
    }

    private static func normalize(_ key: String) -> String {
        key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func redactHeaderValue(in message: String, named name: String) -> String {
        let pattern = "(?i)(\\b" + NSRegularExpression.escapedPattern(for: name) + "\\s*[:=]\\s*)([^\\r\\n,;]+)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return message }
        let mutable = NSMutableString(string: message)
        let range = NSRange(message.startIndex..., in: message)
        regex.replaceMatches(in: mutable, options: [], range: range, withTemplate: "$1\(redacted)")
        return mutable as String
    }
}
