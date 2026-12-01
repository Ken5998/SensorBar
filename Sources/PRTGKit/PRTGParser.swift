import Foundation

/// Parses PRTG API responses.
public enum PRTGParser {
    /// Parses the `sensors` array of `/api/table.json?content=sensors`.
    public static func sensors(from data: Data) throws -> [PRTGSensor] {
        guard case .object(let object) = try decodeRoot(data) else {
            throw PRTGError.invalidResponse("table.json is not a JSON object")
        }
        let record = LenientRecord(object)
        guard let list = record.value("sensors") else {
            throw PRTGError.invalidResponse("missing \"sensors\" in table.json")
        }
        guard case .array(let items) = list else {
            throw PRTGError.invalidResponse("\"sensors\" is not an array")
        }
        return items.compactMap { item -> PRTGSensor? in
            guard case .object(let fields) = item else { return nil }
            return PRTGSensor(record: LenientRecord(fields))
        }
    }

    /// Parses `/api/getstatus.htm?id=0`.
    public static func systemStatus(from data: Data) throws -> PRTGSystemStatus {
        guard case .object(let object) = try decodeRoot(data) else {
            throw PRTGError.invalidResponse("getstatus is not a JSON object")
        }
        return PRTGSystemStatus(record: LenientRecord(object))
    }

    /// Extracts the error text from a PRTG error reply (XML `<error>` or JSON `error`).
    public static func errorMessage(from data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        if let start = text.range(of: "<error>", options: .caseInsensitive),
           let end = text.range(of: "</error>", options: .caseInsensitive, range: start.upperBound..<text.endIndex) {
            let message = HTMLText.plain(String(text[start.upperBound..<end.lowerBound]))
            return message.isEmpty ? nil : message
        }
        if let root = try? JSONDecoder().decode(JSONValue.self, from: data), case .object(let object) = root {
            let record = LenientRecord(object)
            return record.nonEmptyString("error") ?? record.nonEmptyString("message")
        }
        return nil
    }

    static func decodeRoot(_ data: Data) throws -> JSONValue {
        let decoder = JSONDecoder()
        if let value = try? decoder.decode(JSONValue.self, from: data) {
            return value
        }

        // Some PRTG versions emit raw control characters inside strings, which
        // strict JSON parsers reject. Replace them with spaces and try again.
        let text = String(decoding: data, as: UTF8.self)
        let space: Unicode.Scalar = " "
        var cleaned = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            cleaned.append(scalar.value < 0x20 ? space : scalar)
        }
        if let value = try? decoder.decode(JSONValue.self, from: Data(String(cleaned).utf8)) {
            return value
        }

        let lowered = text.lowercased()
        if lowered.contains("<html") || lowered.contains("<?xml") {
            if let message = errorMessage(from: data) {
                throw PRTGError.invalidResponse(message)
            }
            if lowered.contains("login") {
                throw PRTGError.unauthorized(nil)
            }
            throw PRTGError.invalidResponse("the server answered with HTML instead of JSON")
        }
        let snippet = String(text.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
        throw PRTGError.invalidResponse(snippet.isEmpty ? "empty response" : snippet)
    }
}
