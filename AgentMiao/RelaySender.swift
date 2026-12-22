import Foundation

/// Immutable view of a data-source runtime, captured on the scheduler queue.
struct RelaySourceState {
    let snapshot: Any?
    let isFailed: Bool
}

/// Outcome of one outbound attempt.
enum RelaySendOutcome {
    case success(status: Int)
    case failure(status: Int?, reason: String)
}

/// Resolved variables for one outbound task. `skipReason` non-nil means no send.
struct RelayResolution {
    let values: [String: Any]
    let variablePresence: [String: Bool]
    let participatingSources: [String]
    let skipReason: String?
}

/// Performs one task send. Holds no mutable state.
final class RelaySender {
    private let session: URLSession
    private let config: ConfigStore

    init(config: ConfigStore = .shared, session: URLSession? = nil) {
        self.config = config
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 15
            cfg.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: cfg)
        }
    }

    /// Resolves each variable in bodyTemplate against the linked data sources.
    func resolve(_ task: RelayTask, sources: [DataSource], states: [UUID: RelaySourceState]) -> RelayResolution {
        let tokens: [TemplateEngine.Token]
        do {
            tokens = try TemplateEngine.parse(task.bodyTemplate)
        } catch {
            return RelayResolution(values: [:], variablePresence: [:], participatingSources: [],
                                   skipReason: "invalid body template: \(error.localizedDescription)")
        }

        var names: [String] = []
        var seen = Set<String>()
        for token in tokens {
            if case .variable(let name) = token, seen.insert(name).inserted {
                names.append(name)
            }
        }

        var values: [String: Any] = [:]
        var presence: [String: Bool] = [:]
        var sourceNames: [String] = []
        var skipReason: String?

        for name in names {
            let candidates = sources.filter { task.dataSourceIDs.contains($0.id) && $0.resultVariable.rawValue == name }
            if candidates.count > 1 {
                // Two linked sources claim the same variable: refuse rather than pick one.
                presence[name] = false
                skipReason = skipReason ?? "duplicate result variable \(name) in linked data sources"
                continue
            }
            guard let source = candidates.first else {
                presence[name] = false
                skipReason = skipReason ?? "variable \(name) has no linked data source"
                continue
            }
            let state = states[source.id]
            guard let state, !state.isFailed, let snapshot = state.snapshot else {
                presence[name] = false
                let detail = state == nil ? "no runtime" : (state?.isFailed == true ? "source failed" : "no snapshot")
                skipReason = skipReason ?? "variable \(name) unavailable (\(source.name): \(detail))"
                continue
            }
            values[name] = snapshot
            presence[name] = true
            sourceNames.append(source.name)
        }

        return RelayResolution(values: values,
                               variablePresence: presence,
                               participatingSources: sourceNames,
                               skipReason: skipReason)
    }

    func send(_ task: RelayTask, resolution: RelayResolution, trigger: String,
              completion: @escaping (RelaySendOutcome) -> Void) {
        let started = Date()
        let presenceSummary = resolution.variablePresence
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value ? "yes" : "no")" }
            .joined(separator: ",")
        let sourcesSummary = resolution.participatingSources.joined(separator: ",")

        guard resolution.skipReason == nil else {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            RelayLog.write("relay send skipped task=\(task.name) id=\(task.id.uuidString) trigger=\(trigger) sources=\(sourcesSummary) variables=\(presenceSummary) reason=\(resolution.skipReason ?? "") elapsedMs=\(elapsed)",
                           config: config)
            completion(.failure(status: nil, reason: "skipped"))
            return
        }

        guard let url = URL(string: task.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              !task.url.isEmpty else {
            finish(task: task, trigger: trigger, sourcesSummary: sourcesSummary,
                   presenceSummary: presenceSummary, started: started,
                   result: .failure(status: nil, reason: "invalid URL"), completion: completion)
            return
        }

        let body: String
        do {
            let tokens = try TemplateEngine.parse(task.bodyTemplate)
            body = try TemplateEngine.render(tokens, values: resolution.values)
        } catch {
            finish(task: task, trigger: trigger, sourcesSummary: sourcesSummary,
                   presenceSummary: presenceSummary, started: started,
                   result: .failure(status: nil, reason: "template rendering failed: \(error.localizedDescription)"),
                   completion: completion)
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = task.method.rawValue
        request.timeoutInterval = 15
        request.httpBody = Data(body.utf8)
        var hasContentType = false
        for header in task.headers {
            let key = header.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if key.lowercased() == "content-type" { hasContentType = true }
            request.setValue(header.value, forHTTPHeaderField: key)
        }
        if !hasContentType {
            // The body is always rendered JSON; without this header receivers
            // such as PhoneBox store the payload as a plain string.
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        session.dataTask(with: request) { [weak self] _, response, error in
            guard let self else { return }
            let result: RelaySendOutcome
            if let error {
                let code = (error as? URLError)?.code.rawValue ?? -1
                result = .failure(status: nil, reason: "network error \(code)")
            } else if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                result = .success(status: http.statusCode)
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                result = .failure(status: status, reason: "HTTP \(status)")
            }
            self.finish(task: task, trigger: trigger, sourcesSummary: sourcesSummary,
                        presenceSummary: presenceSummary, started: started,
                        result: result, completion: completion)
        }.resume()
    }

    private func finish(task: RelayTask, trigger: String, sourcesSummary: String,
                        presenceSummary: String, started: Date,
                        result: RelaySendOutcome,
                        completion: @escaping (RelaySendOutcome) -> Void) {
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        let statusText: String
        switch result {
        case .success(let status):
            statusText = "HTTP \(status)"
        case .failure(let status, let reason):
            statusText = status == nil ? "failed \(reason)" : "HTTP \(status!) \(reason)"
        }
        RelayLog.write("relay send task=\(task.name) id=\(task.id.uuidString) trigger=\(trigger) sources=\(sourcesSummary) variables=\(presenceSummary) status=\(statusText) elapsedMs=\(elapsed)",
                       config: config)
        completion(result)
    }
}
