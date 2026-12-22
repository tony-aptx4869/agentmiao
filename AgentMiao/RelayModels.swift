import Foundation

/// Independent of HTTPMethod so the existing webhook UI stays untouched.
enum RelayHTTPMethod: String, Codable, CaseIterable {
    case GET, POST, PUT, PATCH, DELETE
}

enum PollUnit: String, Codable, CaseIterable {
    case seconds
    case minutes
}

/// A variable name referenced in a relay body template.
/// Validation lives only in the failable initializer, including decoding.
struct ResultVariable: Codable, Equatable, Hashable {
    let rawValue: String

    init?(_ rawValue: String) {
        guard !rawValue.hasPrefix("@"),
              rawValue.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
            return nil
        }
        self.rawValue = rawValue
    }

    init?(rawValue: String) {
        self.init(rawValue)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let validated = Self(raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid result variable: \(raw)")
        }
        rawValue = validated.rawValue
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// One endpoint polled on a configured interval.
struct DataSource: Identifiable, Codable {
    let id: UUID
    var name: String
    var url: String
    var method: RelayHTTPMethod
    var apiKey: String
    var headers: [HeaderKV]
    var resultVariable: ResultVariable
    var extractPath: String
    var successCondition: String
    var pollInterval: Int
    var pollUnit: PollUnit
    var enabled: Bool

    init(id: UUID = UUID(),
         name: String = "",
         url: String = "",
         method: RelayHTTPMethod = .GET,
         apiKey: String = "",
         headers: [HeaderKV] = [],
         resultVariable: ResultVariable,
         extractPath: String = "",
         successCondition: String = "",
         pollInterval: Int = 60,
         pollUnit: PollUnit = .seconds,
         enabled: Bool = true) {
        self.id = id
        self.name = name
        self.url = url
        self.method = method
        self.apiKey = apiKey
        self.headers = headers
        self.resultVariable = resultVariable
        self.extractPath = extractPath
        self.successCondition = successCondition
        self.pollInterval = pollInterval
        self.pollUnit = pollUnit
        self.enabled = enabled
    }
}

/// One outbound task rendered from the snapshots of its linked data sources.
struct RelayTask: Identifiable, Codable {
    let id: UUID
    var name: String
    var url: String
    var method: RelayHTTPMethod
    var headers: [HeaderKV]
    var bodyTemplate: String
    var heartbeatSeconds: Int
    var dataSourceIDs: [UUID]
    var enabled: Bool

    init(id: UUID = UUID(),
         name: String = "",
         url: String = "",
         method: RelayHTTPMethod = .POST,
         headers: [HeaderKV] = [],
         bodyTemplate: String = "",
         heartbeatSeconds: Int = 60,
         dataSourceIDs: [UUID] = [],
         enabled: Bool = true) {
        self.id = id
        self.name = name
        self.url = url
        self.method = method
        self.headers = headers
        self.bodyTemplate = bodyTemplate
        self.heartbeatSeconds = heartbeatSeconds
        self.dataSourceIDs = dataSourceIDs
        self.enabled = enabled
    }
}
