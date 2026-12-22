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
    /// Per-request timeout in seconds.
    var timeoutSeconds: Int
    /// Optional trimming applied to the extracted result so large responses fit
    /// a receiver's body limit. Empty `trimPath` disables trimming.
    var trimPath: String
    /// Keep only the first N items of the array at `trimPath`; 0 = no limit.
    var trimMaxItems: Int
    /// Comma-separated keys kept on each object item of that array; empty = keep all.
    var trimKeepFields: String

    enum CodingKeys: String, CodingKey {
        case id, name, url, method, apiKey, headers, resultVariable
        case extractPath, successCondition, pollInterval, pollUnit, enabled
        case timeoutSeconds, trimPath, trimMaxItems, trimKeepFields
    }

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
         enabled: Bool = true,
         timeoutSeconds: Int = 15,
         trimPath: String = "",
         trimMaxItems: Int = 0,
         trimKeepFields: String = "") {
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
        self.timeoutSeconds = timeoutSeconds
        self.trimPath = trimPath
        self.trimMaxItems = trimMaxItems
        self.trimKeepFields = trimKeepFields
    }

    /// Decodes configs written before the timeout and trim fields existed.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        url = try c.decode(String.self, forKey: .url)
        method = try c.decode(RelayHTTPMethod.self, forKey: .method)
        apiKey = try c.decode(String.self, forKey: .apiKey)
        headers = try c.decode([HeaderKV].self, forKey: .headers)
        resultVariable = try c.decode(ResultVariable.self, forKey: .resultVariable)
        extractPath = try c.decode(String.self, forKey: .extractPath)
        successCondition = try c.decode(String.self, forKey: .successCondition)
        pollInterval = try c.decode(Int.self, forKey: .pollInterval)
        pollUnit = try c.decode(PollUnit.self, forKey: .pollUnit)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 15
        trimPath = try c.decodeIfPresent(String.self, forKey: .trimPath) ?? ""
        trimMaxItems = try c.decodeIfPresent(Int.self, forKey: .trimMaxItems) ?? 0
        trimKeepFields = try c.decodeIfPresent(String.self, forKey: .trimKeepFields) ?? ""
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
