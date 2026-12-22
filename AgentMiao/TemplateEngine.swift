import Foundation

enum TemplateEngineError: Error, LocalizedError, Equatable, CustomStringConvertible {
    case malformedVariable(String)
    case unknownVariable(String)
    case illegalVariable(String)
    case missingValue(String)
    case renderingFailed(String)

    var errorDescription: String? { description }

    var description: String {
        switch self {
        case .malformedVariable(let raw):
            return "Malformed template variable: \(raw)"
        case .unknownVariable(let name):
            return "Unknown template variable: \(name)"
        case .illegalVariable(let name):
            return "Template variable is not allowed here: \(name)"
        case .missingValue(let name):
            return "Missing value for template variable: \(name)"
        case .renderingFailed(let reason):
            return "Template rendering failed: \(reason)"
        }
    }
}

enum TemplateEngine {
    enum Token: Equatable {
        case literal(String)
        case variable(String)
        case escapedOpen
        case escapedClose
    }

    static func parse(_ template: String) throws -> [Token] {
        var tokens: [Token] = []
        var literal = ""
        let chars = Array(template)
        var i = 0

        func flushLiteral() {
            if !literal.isEmpty {
                tokens.append(.literal(literal))
                literal = ""
            }
        }

        while i < chars.count {
            if chars[i] == "\\" {
                if i + 2 < chars.count, chars[i + 1] == "{", chars[i + 2] == "{" {
                    flushLiteral()
                    tokens.append(.escapedOpen)
                    i += 3
                    continue
                }
                if i + 2 < chars.count, chars[i + 1] == "}", chars[i + 2] == "}" {
                    flushLiteral()
                    tokens.append(.escapedClose)
                    i += 3
                    continue
                }
                literal.append(chars[i])
                i += 1
                continue
            }

            if chars[i] == "{", i + 1 < chars.count, chars[i + 1] == "{" {
                flushLiteral()
                var j = i + 2
                while j + 1 < chars.count && !(chars[j] == "}" && chars[j + 1] == "}") {
                    j += 1
                }
                guard j + 1 < chars.count else {
                    throw TemplateEngineError.malformedVariable(String(chars[i...]))
                }
                let name = String(chars[i + 2..<j]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard isValidVariableName(name) else {
                    throw TemplateEngineError.malformedVariable(name)
                }
                tokens.append(.variable(name))
                i = j + 2
                continue
            }

            literal.append(chars[i])
            i += 1
        }

        flushLiteral()
        return tokens
    }

    static func validate(_ template: String, allowed: Set<String>) throws {
        let tokens = try parse(template)
        try validate(tokens: tokens, allowed: allowed, allowsAPIKey: false)
    }

    static func validateHeaderTemplate(_ template: String, allowed: Set<String> = []) throws {
        let tokens = try parse(template)
        try validate(tokens: tokens, allowed: allowed, allowsAPIKey: true)
    }

    static func render(_ tokens: [Token], values: [String: Any]) throws -> String {
        let sourceText = tokens.map { tokenText($0) }.joined()
        var usedSentinels: Set<String> = []
        var sentinelByName: [String: String] = [:]
        var sentinelValues: [String: Any] = [:]

        for token in tokens {
            guard case .variable(let name) = token, sentinelByName[name] == nil else { continue }
            guard let value = values[name] else {
                throw TemplateEngineError.missingValue(name)
            }
            let sentinel = makeSentinel(excluding: sourceText, used: usedSentinels, values: values)
            usedSentinels.insert(sentinel)
            sentinelByName[name] = sentinel
            sentinelValues[sentinel] = value
        }

        // A template that is only one variable stays on the plain branch: a string
        // value is inserted verbatim, an object/array as compact JSON.
        let onlyVariable: Bool = {
            guard tokens.count == 1, case .variable = tokens[0] else { return false }
            return true
        }()

        if !onlyVariable {
            // Build the JSON probe with context-aware sentinels: a variable inside
            // a JSON string keeps the bare sentinel, a variable in value position
            // gets a quoted sentinel so the probe stays parseable JSON.
            var working = ""
            var inString = false
            var escaping = false
            func appendLiteral(_ char: Character) {
                working.append(char)
                if inString {
                    if escaping {
                        escaping = false
                    } else if char == "\\" {
                        escaping = true
                    } else if char == "\"" {
                        inString = false
                    }
                } else if char == "\"" {
                    inString = true
                }
            }
            for token in tokens {
                switch token {
                case .literal(let text):
                    for char in text { appendLiteral(char) }
                case .escapedOpen:
                    appendLiteral("{")
                    appendLiteral("{")
                case .escapedClose:
                    appendLiteral("}")
                    appendLiteral("}")
                case .variable(let name):
                    let sentinel = sentinelByName[name] ?? ""
                    if inString {
                        working += sentinel
                    } else {
                        working += "\"\(sentinel)\""
                    }
                }
            }

            if let json = try? JSONSerialization.jsonObject(with: Data(working.utf8), options: [.fragmentsAllowed]) {
                let resolved = try resolveJSON(json, sentinelValues: sentinelValues)
                guard let data = try? JSONSerialization.data(withJSONObject: resolved, options: [.fragmentsAllowed]),
                      let output = String(data: data, encoding: .utf8) else {
                    throw TemplateEngineError.renderingFailed("could not serialize JSON output")
                }
                return output
            }
        }

        return renderPlain(tokens, values: values)
    }

    private static func isValidVariableName(_ name: String) -> Bool {
        name.range(of: #"^@?[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
    }

    private static func validate(tokens: [Token], allowed: Set<String>, allowsAPIKey: Bool) throws {
        for token in tokens {
            guard case .variable(let name) = token else { continue }
            if name.hasPrefix("@") {
                if allowsAPIKey && name == "@apiKey" { continue }
                throw TemplateEngineError.illegalVariable(name)
            }
            guard allowed.contains(name) else {
                throw TemplateEngineError.unknownVariable(name)
            }
        }
    }

    private static func tokenText(_ token: Token) -> String {
        switch token {
        case .literal(let text):
            return text
        case .variable(let name):
            return "{{\(name)}}"
        case .escapedOpen:
            return "{{"
        case .escapedClose:
            return "}}"
        }
    }

    private static func makeSentinel(excluding template: String, used: Set<String>, values: [String: Any]) -> String {
        var candidate = ""
        repeat {
            candidate = "__RELAY_SENTINEL_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))__"
        } while template.contains(candidate)
            || used.contains(candidate)
            || values.values.contains(where: { String(describing: $0).contains(candidate) })
        return candidate
    }

    private static func resolveJSON(_ value: Any, sentinelValues: [String: Any]) throws -> Any {
        if let text = value as? String {
            if let raw = sentinelValues[text] { return raw }
            var result = text
            for (sentinel, raw) in sentinelValues where result.contains(sentinel) {
                result = result.replacingOccurrences(of: sentinel, with: textualForm(raw))
            }
            return result
        }
        if let object = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, nested) in object {
                result[key] = try resolveJSON(nested, sentinelValues: sentinelValues)
            }
            return result
        }
        if let array = value as? [Any] {
            return try array.map { try resolveJSON($0, sentinelValues: sentinelValues) }
        }
        return value
    }

    private static func renderPlain(_ tokens: [Token], values: [String: Any]) -> String {
        var output = ""
        for token in tokens {
            switch token {
            case .literal(let text):
                output += text
            case .escapedOpen:
                output += "{{"
            case .escapedClose:
                output += "}}"
            case .variable(let name):
                output += textualForm(values[name] ?? NSNull())
            }
        }
        return output
    }

    private static func textualForm(_ value: Any) -> String {
        if let text = value as? String { return text }
        if value is NSNull { return "null" }
        if type(of: value) == Bool.self, let bool = value as? Bool {
            return bool ? "true" : "false"
        }
        if let number = value as? NSNumber { return number.stringValue }
        return compactJSON(value) ?? String(describing: value)
    }

    private static func compactJSON(_ value: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: []),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }
}
