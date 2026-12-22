import Foundation

/// Classification reported back to the scheduler after one poll attempt.
/// Associated values are already redacted, human-readable summaries.
enum FetchFailure: Error, Equatable {
    case retryableBackoff(String)
    case authBlocked(String)
    case other(String)

    var reason: String {
        switch self {
        case .retryableBackoff(let reason), .authBlocked(let reason), .other(let reason):
            return reason
        }
    }

    var isAuthBlocked: Bool {
        if case .authBlocked = self { return true }
        return false
    }
}

/// Shared redaction boundary for every relay log line.
enum RelayLog {
    static func secrets(in config: ConfigStore) -> [String] {
        config.dataSources.map(\.apiKey)
    }

    static func sensitiveHeaderNames(in config: ConfigStore) -> Set<String> {
        var names = Set<String>()
        for source in config.dataSources {
            for header in source.headers
                where Redaction.isSensitiveHeader(header.key) || header.value.contains("@apiKey") {
                names.insert(header.key)
            }
        }
        for task in config.relayTasks {
            for header in task.headers where Redaction.isSensitiveHeader(header.key) {
                names.insert(header.key)
            }
        }
        return names
    }

    static func write(_ message: String, config: ConfigStore) {
        AppLogger.shared.logRelay(message,
                                  secrets: secrets(in: config),
                                  sensitiveHeaders: sensitiveHeaderNames(in: config))
    }
}

/// Performs one data-source fetch. Holds no mutable state.
final class DataSourceFetcher {
    private let session: URLSession
    private let config: ConfigStore

    init(config: ConfigStore = .shared, session: URLSession? = nil) {
        self.config = config
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            // Per-request timeouts come from each source; keep the resource
            // timeout out of the way so a custom value is not capped at 15s.
            cfg.timeoutIntervalForResource = 24 * 60 * 60
            // CFNetwork otherwise derives Accept-Language from the system
            // locale; pin it so upstream APIs see a stable value. A source
            // header with the same name still overrides this default.
            cfg.httpAdditionalHeaders = ["Accept-Language": "en"]
            self.session = URLSession(configuration: cfg)
        }
    }

    func fetch(_ source: DataSource, completion: @escaping (Result<Any, FetchFailure>) -> Void) {
        let started = Date()
        guard let url = URL(string: source.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              !source.url.isEmpty else {
            complete(.failure(.other("invalid URL")), source: source, started: started, completion: completion)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = source.method.rawValue
        request.timeoutInterval = TimeInterval(source.timeoutSeconds > 0 ? source.timeoutSeconds : 15)

        for header in source.headers {
            let key = header.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            do {
                try TemplateEngine.validateHeaderTemplate(header.value)
                let tokens = try TemplateEngine.parse(header.value)
                let usesAPIKey = tokens.contains { token in
                    if case .variable(let name) = token { return name == "@apiKey" }
                    return false
                }
                if usesAPIKey {
                    guard !source.apiKey.isEmpty else {
                        complete(.failure(.other("invalid data source config: empty apiKey referenced by header")),
                                 source: source, started: started, completion: completion)
                        return
                    }
                    let value = try TemplateEngine.render(tokens, values: ["@apiKey": source.apiKey])
                    request.setValue(value, forHTTPHeaderField: key)
                } else {
                    request.setValue(header.value, forHTTPHeaderField: key)
                }
            } catch {
                complete(.failure(.other("invalid header template: \(error.localizedDescription)")),
                         source: source, started: started, completion: completion)
                return
            }
        }

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let result = self.evaluate(data: data, response: response, error: error, source: source)
            self.complete(result, source: source, started: started, completion: completion)
        }.resume()
    }

    // MARK: - Validation

    private func evaluate(data: Data?, response: URLResponse?, error: Error?, source: DataSource) -> Result<Any, FetchFailure> {
        if let error {
            let code = (error as? URLError)?.code.rawValue ?? -1
            return .failure(.retryableBackoff("network error \(code)"))
        }
        guard let http = response as? HTTPURLResponse else {
            return .failure(.other("non-HTTP response"))
        }
        let status = http.statusCode
        if status == 401 || status == 403 {
            return .failure(.authBlocked("HTTP \(status)"))
        }
        if status == 429 {
            return .failure(.retryableBackoff("HTTP 429"))
        }
        guard (200..<300).contains(status) else {
            return .failure(.other("HTTP \(status)"))
        }
        guard let data,
              let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return .failure(.other("invalid JSON"))
        }
        if !source.successCondition.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard matchesCondition(source.successCondition, in: json) else {
                return .failure(.other("success condition unmatched"))
            }
        }
        let path = source.extractPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let extracted = path.isEmpty ? json : Self.value(at: path, in: json) else {
            return .failure(.other("extract path missing"))
        }
        switch Self.applyTrim(extracted, source: source) {
        case .success(let trimmed):
            return .success(trimmed)
        case .failure(let failure):
            return .failure(failure)
        }
    }

    // MARK: - Result trimming

    /// Applies the optional trim config to the extracted value. Only the array at
    /// `trimPath` (relative to the extracted value) is touched: it is capped to
    /// `trimMaxItems` entries (0 = no limit) and, when `trimKeepFields` is set,
    /// each object entry keeps only the listed keys.
    static func applyTrim(_ value: Any, source: DataSource) -> Result<Any, FetchFailure> {
        let path = source.trimPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return .success(value) }
        let components = path.split(separator: ".").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !components.isEmpty, !components.contains(where: { $0.isEmpty }) else {
            return .failure(.other("invalid trim path"))
        }
        let keepFields = source.trimKeepFields
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return trimArray(in: value, path: ArraySlice(components),
                         maxItems: max(0, source.trimMaxItems), keepFields: keepFields)
    }

    private static func trimArray(in value: Any, path: ArraySlice<String>,
                                  maxItems: Int, keepFields: [String]) -> Result<Any, FetchFailure> {
        guard let component = path.first else {
            guard let array = value as? [Any] else {
                return .failure(.other("trim path is not an array"))
            }
            let capped = maxItems > 0 ? Array(array.prefix(maxItems)) : array
            guard !keepFields.isEmpty else { return .success(capped) }
            let kept: [Any] = capped.map { item in
                guard let object = item as? [String: Any] else { return item }
                var out: [String: Any] = [:]
                for key in keepFields {
                    if let field = object[key] { out[key] = field }
                }
                return out
            }
            return .success(kept)
        }
        let rest = path.dropFirst()
        if let object = value as? [String: Any], let child = object[component] {
            switch trimArray(in: child, path: rest, maxItems: maxItems, keepFields: keepFields) {
            case .success(let newChild):
                var copy = object
                copy[component] = newChild
                return .success(copy)
            case .failure(let failure):
                return .failure(failure)
            }
        }
        if let array = value as? [Any], let index = Int(component), array.indices.contains(index) {
            switch trimArray(in: array[index], path: rest, maxItems: maxItems, keepFields: keepFields) {
            case .success(let newChild):
                var copy = array
                copy[index] = newChild
                return .success(copy)
            case .failure(let failure):
                return .failure(failure)
            }
        }
        return .failure(.other("trim path missing"))
    }

    private func matchesCondition(_ condition: String, in json: Any) -> Bool {
        let parts = condition.split(separator: "=", maxSplits: 1)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        guard let actual = Self.value(at: parts[0], in: json) else { return false }
        return Self.scalarText(actual) == parts[1]
    }

    private static func scalarText(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            return number.stringValue
        }
        return String(describing: value)
    }

    static func value(at path: String, in json: Any) -> Any? {
        var current: Any = json
        for rawComponent in path.split(separator: ".") {
            let component = rawComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !component.isEmpty else { return nil }
            if let object = current as? [String: Any], let next = object[component] {
                current = next
            } else if let array = current as? [Any], let index = Int(component),
                      index >= 0, index < array.count {
                current = array[index]
            } else {
                return nil
            }
        }
        return current is NSNull ? nil : current
    }

    private func complete(_ result: Result<Any, FetchFailure>,
                          source: DataSource,
                          started: Date,
                          completion: @escaping (Result<Any, FetchFailure>) -> Void) {
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        switch result {
        case .success:
            RelayLog.write("relay fetch ok source=\(source.name) id=\(source.id.uuidString) elapsedMs=\(elapsed)",
                           config: config)
        case .failure(let failure):
            RelayLog.write("relay fetch failed source=\(source.name) id=\(source.id.uuidString) elapsedMs=\(elapsed) reason=\(failure.reason)",
                           config: config)
        }
        completion(result)
    }
}
