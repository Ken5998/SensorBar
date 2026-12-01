import Foundation

/// A lenient JSON value.
///
/// PRTG is loose with types: the same field can be a number on one server and a
/// string on another, and zero is often sent as an empty string. Decoding into
/// this enum first and converting on access keeps the parser tolerant.
public enum JSONValue: Decodable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public var stringValue: String? {
        switch self {
        case .string(let value):
            return value
        case .number(let value):
            if value.isFinite, value.rounded() == value, abs(value) < 1e15 {
                return String(Int64(value))
            }
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        default:
            return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let value):
            return value
        case .string(let value):
            return Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
        case .bool(let value):
            return value ? 1 : 0
        default:
            return nil
        }
    }

    public var intValue: Int? {
        guard let value = doubleValue, value.isFinite, abs(value) < 9e15 else { return nil }
        return Int(value)
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let value):
            return value
        case .number(let value):
            return value != 0
        case .string(let value):
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1":
                return true
            case "false", "no", "0", "":
                return false
            default:
                return nil
            }
        default:
            return nil
        }
    }
}

/// A JSON object with case-insensitive keys and lenient accessors.
struct LenientRecord {
    private let values: [String: JSONValue]

    init(_ object: [String: JSONValue]) {
        var lowered: [String: JSONValue] = [:]
        for (key, value) in object {
            lowered[key.lowercased()] = value
        }
        values = lowered
    }

    func value(_ key: String) -> JSONValue? {
        values[key.lowercased()]
    }

    func string(_ key: String) -> String? {
        value(key)?.stringValue
    }

    func nonEmptyString(_ key: String) -> String? {
        guard let text = string(key)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    func int(_ key: String) -> Int? {
        value(key)?.intValue
    }

    func bool(_ key: String) -> Bool? {
        value(key)?.boolValue
    }
}
