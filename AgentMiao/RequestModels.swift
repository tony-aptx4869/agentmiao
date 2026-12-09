import Foundation

enum HTTPMethod: String, Codable, CaseIterable {
    case GET, POST, PUT, DELETE
}

enum TriggerMode: String, Codable, CaseIterable {
    case state
    case heartbeat
    case both
}

enum PushKind: String {
    case state
    case heartbeat
}

/// A named set of the three icon values used by {{state_icon}}.
struct IconScheme: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var working: String
    var available: String
    var question: String

    init(id: UUID = UUID(),
         name: String = "",
         working: String = "",
         available: String = "",
         question: String = "") {
        self.id = id
        self.name = name
        self.working = working
        self.available = available
        self.question = question
    }

    func icon(for state: AgentState) -> String {
        switch state {
        case .working:   return working
        case .available: return available
        case .question:  return question
        }
    }
}

/// One independently scheduled webhook request.
struct WebRequestRule: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var url: String
    var method: HTTPMethod
    var headers: [HeaderKV]
    var bodyTemplate: String
    var iconSchemeID: UUID
    var boundStates: Set<AgentState>
    var trigger: TriggerMode
    /// nil means use the global heartbeat interval in ConfigStore.
    var heartbeatInterval: Int?
    /// false means the scheduler skips this request.
    var isEnabled: Bool

    init(id: UUID = UUID(),
         name: String = "",
         url: String = "",
         method: HTTPMethod = .POST,
         headers: [HeaderKV] = [],
         bodyTemplate: String = ConfigStore.defaultBodyTemplate,
         iconSchemeID: UUID,
         boundStates: Set<AgentState> = Set(AgentState.allCases),
         trigger: TriggerMode = .both,
         heartbeatInterval: Int? = nil,
         isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.url = url
        self.method = method
        self.headers = headers
        self.bodyTemplate = bodyTemplate
        self.iconSchemeID = iconSchemeID
        self.boundStates = boundStates
        self.trigger = trigger
        self.heartbeatInterval = heartbeatInterval
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, url, method, headers, bodyTemplate, iconSchemeID, boundStates, trigger, heartbeatInterval, isEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        url = try container.decode(String.self, forKey: .url)
        method = try container.decode(HTTPMethod.self, forKey: .method)
        headers = try container.decode([HeaderKV].self, forKey: .headers)
        bodyTemplate = try container.decode(String.self, forKey: .bodyTemplate)
        iconSchemeID = try container.decode(UUID.self, forKey: .iconSchemeID)
        boundStates = try container.decode(Set<AgentState>.self, forKey: .boundStates)
        trigger = try container.decode(TriggerMode.self, forKey: .trigger)
        heartbeatInterval = try container.decodeIfPresent(Int.self, forKey: .heartbeatInterval)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(url, forKey: .url)
        try container.encode(method, forKey: .method)
        try container.encode(headers, forKey: .headers)
        try container.encode(bodyTemplate, forKey: .bodyTemplate)
        try container.encode(iconSchemeID, forKey: .iconSchemeID)
        try container.encode(boundStates, forKey: .boundStates)
        try container.encode(trigger, forKey: .trigger)
        try container.encode(heartbeatInterval, forKey: .heartbeatInterval)
        try container.encode(isEnabled, forKey: .isEnabled)
    }
}
