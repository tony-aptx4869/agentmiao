import Foundation
import Combine

struct HeaderKV: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var key: String = ""
    var value: String = ""
}

/// User configuration, persisted in UserDefaults.
final class ConfigStore: ObservableObject {
    static let shared = ConfigStore()

    static let defaultBodyTemplate = """
    {"state":"{{state}}","state_icon":"{{state_icon}}","timestamp":"{{timestamp}}","session_id":"{{session_id}}","message":"{{message}}"}
    """

    private let defaults = UserDefaults.standard
    private let schemaKey = "configSchemaVersion"

    private func logChange(_ key: String, _ old: String, _ new: String) {
        AppLogger.shared.log(.ui, "setting \(key): \(old) -> \(new)")
    }

    /// True after the first successful automatic hook installation.
    @Published var hooksAutoInstalled: Bool {
        didSet { defaults.set(hooksAutoInstalled, forKey: "hooksAutoInstalled"); logChange("hooksAutoInstalled", "\(oldValue)", "\(hooksAutoInstalled)") }
    }

    /// Master switch for all webhook pushes.
    @Published var pushEnabled: Bool {
        didSet { defaults.set(pushEnabled, forKey: "pushEnabled"); logChange("pushEnabled", "\(oldValue)", "\(pushEnabled)") }
    }

    /// Default heartbeat interval, used by requests without their own interval.
    @Published var heartbeatInterval: Int {
        didSet {
            if heartbeatInterval < 1 { heartbeatInterval = 1 }
            defaults.set(heartbeatInterval, forKey: "heartbeatInterval")
            logChange("heartbeatInterval", "\(oldValue)", "\(heartbeatInterval)")
        }
    }

    /// Common headers applied to every request.
    @Published var headers: [HeaderKV] {
        didSet {
            if let d = try? JSONEncoder().encode(headers) { defaults.set(d, forKey: "headers") }
            logChange("headers", Self.compactJSON(oldValue), Self.compactJSON(headers))
        }
    }

    @Published var iconSchemes: [IconScheme] {
        didSet {
            if let d = try? JSONEncoder().encode(iconSchemes) { defaults.set(d, forKey: "iconSchemes") }
            logChange("iconSchemes", Self.compactJSON(oldValue), Self.compactJSON(iconSchemes))
        }
    }

    @Published var webRequests: [WebRequestRule] {
        didSet {
            if let d = try? JSONEncoder().encode(webRequests) { defaults.set(d, forKey: "webRequests") }
            logChange("webRequests", Self.compactJSON(oldValue), Self.compactJSON(webRequests))
        }
    }

    /// Master switch for the API relay.
    @Published var relayEnabled: Bool {
        didSet { defaults.set(relayEnabled, forKey: RelayConfigKeys.relayEnabled); logChange(RelayConfigKeys.relayEnabled, "\(oldValue)", "\(relayEnabled)") }
    }

    /// Endpoints polled by the API relay.
    /// Logs carry counts only: DataSource contains apiKey and must never be logged verbatim.
    @Published var dataSources: [DataSource] {
        didSet {
            if let d = try? JSONEncoder().encode(dataSources) { defaults.set(d, forKey: RelayConfigKeys.dataSources) }
            logChange(RelayConfigKeys.dataSources, "\(oldValue.count) entries", "\(dataSources.count) entries")
        }
    }

    /// Outbound tasks driven by data source snapshots.
    /// Logs carry counts only: task headers may hold sensitive values.
    @Published var relayTasks: [RelayTask] {
        didSet {
            if let d = try? JSONEncoder().encode(relayTasks) { defaults.set(d, forKey: RelayConfigKeys.relayTasks) }
            logChange(RelayConfigKeys.relayTasks, "\(oldValue.count) entries", "\(relayTasks.count) entries")
        }
    }

    private init() {
        let d = UserDefaults.standard

        hooksAutoInstalled = d.object(forKey: "hooksAutoInstalled") == nil ? false : d.bool(forKey: "hooksAutoInstalled")
        pushEnabled = d.object(forKey: "pushEnabled") == nil ? true : d.bool(forKey: "pushEnabled")
        heartbeatInterval = max(1, d.object(forKey: "heartbeatInterval") == nil ? 30 : d.integer(forKey: "heartbeatInterval"))

        relayEnabled = d.object(forKey: RelayConfigKeys.relayEnabled) == nil ? false : d.bool(forKey: RelayConfigKeys.relayEnabled)
        dataSources = Self.decode([DataSource].self, from: d.data(forKey: RelayConfigKeys.dataSources)) ?? []
        relayTasks = Self.decode([RelayTask].self, from: d.data(forKey: RelayConfigKeys.relayTasks)) ?? []

        if let data = d.data(forKey: "headers"),
           let decoded = try? JSONDecoder().decode([HeaderKV].self, from: data) {
            headers = decoded
        } else {
            headers = []
        }

        iconSchemes = []
        webRequests = []

        if d.integer(forKey: schemaKey) < 2 {
            migrateLegacy(d)
            d.set(2, forKey: schemaKey)
            AppLogger.shared.log(.system, "config migrated to schema v2")
        } else {
            iconSchemes = Self.decode([IconScheme].self, from: d.data(forKey: "iconSchemes")) ?? []
            webRequests = Self.decode([WebRequestRule].self, from: d.data(forKey: "webRequests")) ?? []
            if iconSchemes.isEmpty { iconSchemes = [Self.freshScheme()] }
            if webRequests.isEmpty { webRequests = [Self.freshRequest(schemeID: iconSchemes[0].id)] }
        }
    }

    // MARK: - Migration

    private func migrateLegacy(_ d: UserDefaults) {
        let scheme = IconScheme(
            id: UUID(),
            name: NSLocalizedString("Default scheme", comment: ""),
            working: d.string(forKey: "iconWorking") ?? "green.png",
            available: d.string(forKey: "iconAvailable") ?? "blue.png",
            question: d.string(forKey: "iconQuestion") ?? "yellow.png"
        )
        let rawMethod = (d.string(forKey: "httpMethod") ?? "POST").uppercased()
        let request = WebRequestRule(
            id: UUID(),
            name: NSLocalizedString("Default request", comment: ""),
            url: d.string(forKey: "webhookURL") ?? "",
            method: HTTPMethod(rawValue: rawMethod) ?? .POST,
            headers: [],
            bodyTemplate: d.string(forKey: "bodyTemplate") ?? Self.defaultBodyTemplate,
            iconSchemeID: scheme.id,
            boundStates: Set(AgentState.allCases),
            trigger: .both,
            heartbeatInterval: nil
        )
        iconSchemes = [scheme]
        webRequests = [request]
    }

    private static func freshScheme() -> IconScheme {
        IconScheme(id: UUID(), name: NSLocalizedString("Default scheme", comment: ""), working: "green.png", available: "blue.png", question: "yellow.png")
    }

    private static func freshRequest(schemeID: UUID) -> WebRequestRule {
        WebRequestRule(id: UUID(), name: NSLocalizedString("Default request", comment: ""), url: "", method: .POST, headers: [],
                       bodyTemplate: defaultBodyTemplate, iconSchemeID: schemeID,
                       boundStates: Set(AgentState.allCases), trigger: .both, heartbeatInterval: nil)
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: - Rendering

    func iconScheme(with id: UUID) -> IconScheme? {
        iconSchemes.first { $0.id == id }
    }

    /// Replaces all supported placeholders in a body or header value.
    func render(_ template: String, status: AgentStatus, iconScheme: IconScheme?) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stateIcon = iconScheme?.icon(for: status.state) ?? ""
        return template
            .replacingOccurrences(of: "{{state}}", with: status.state.rawValue)
            .replacingOccurrences(of: "{{state_icon}}", with: stateIcon)
            .replacingOccurrences(of: "{{timestamp}}", with: df.string(from: Date()))
            .replacingOccurrences(of: "{{session_id}}", with: status.sessionID)
            .replacingOccurrences(of: "{{message}}", with: status.message)
    }

    /// Compact JSON string (no formatting whitespace) for any Encodable value.
    static func compactJSON<T: Encodable>(_ value: T) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let compact = try? JSONSerialization.data(withJSONObject: obj),
              let s = String(data: compact, encoding: .utf8) else { return "" }
        return s
    }

    /// Compacts a JSON string; returns the input unchanged if it is not valid JSON.
    static func compactJSONString(_ s: String) -> String {
        guard let data = s.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let compact = try? JSONSerialization.data(withJSONObject: obj),
              let out = String(data: compact, encoding: .utf8) else { return s }
        return out
    }
}
