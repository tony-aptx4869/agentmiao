import AppKit

/// Agent work states pushed to the webhook.
enum AgentState: String, Codable, CaseIterable {
    case working = "WORKING"      // 🟢
    case available = "AVAILABLE"  // 🔵
    case question = "QUESTION"    // 🟡

    var menuBarColor: NSColor {
        switch self {
        case .working:   return .systemGreen
        case .available: return .systemBlue
        case .question:  return .systemYellow
        }
    }

    var localizedName: String {
        switch self {
        case .working:   return NSLocalizedString("Working", comment: "State name")
        case .available: return NSLocalizedString("Available", comment: "State name")
        case .question:  return NSLocalizedString("Question", comment: "State name")
        }
    }
}

/// Decoded content of ~/.workbuddy/status-monitor/state.json
struct AgentStatus: Codable, Equatable {
    var state: AgentState
    var sessionID: String
    var message: String
    var transcriptPath: String

    enum CodingKeys: String, CodingKey {
        case state
        case sessionID = "session_id"
        case message
        case transcriptPath = "transcript_path"
    }

    init(state: AgentState, sessionID: String = "", message: String = "", transcriptPath: String = "") {
        self.state = state
        self.sessionID = sessionID
        self.message = message
        self.transcriptPath = transcriptPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = ((try? c.decode(String.self, forKey: .state)) ?? "AVAILABLE").uppercased()
        state = AgentState(rawValue: raw) ?? .available
        sessionID = (try? c.decode(String.self, forKey: .sessionID)) ?? ""
        message = (try? c.decode(String.self, forKey: .message)) ?? ""
        transcriptPath = (try? c.decode(String.self, forKey: .transcriptPath)) ?? ""
    }
}
