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

    /// Parses a `/api/table.json?content=probes|groups|devices` reply.
    public static func objects(from data: Data, kind: PRTGObjectKind) throws -> [PRTGObject] {
        let key = kind == .probe ? "probes" : kind.rawValue + "s"
        return try rows(from: data, key: key).compactMap { PRTGObject(record: $0, kind: kind) }
    }

    /// Parses a `/api/table.json?content=messages` reply (the log), newest first as PRTG sends it.
    public static func logEntries(from data: Data) throws -> [PRTGLogEntry] {
        try rows(from: data, key: "messages").enumerated().map { PRTGLogEntry(index: $0.offset, record: $0.element) }
    }

    /// Extracts the id of the object PRTG redirects to, e.g. after `duplicateobject.htm`:
    /// `/device.htm?id=1234`, or a login page whose `loginurl` holds that address.
    public static func objectID(fromRedirect location: String) -> Int? {
        var text = location
        for _ in 0..<2 {
            if let match = text.range(of: #"[?&]id=(\d+)"#, options: .regularExpression) {
                let digits = text[match].drop(while: { !$0.isNumber })
                return Int(digits)
            }
            guard let decoded = text.removingPercentEncoding, decoded != text else { break }
            text = decoded
        }
        return nil
    }

    /// The array of rows in a table.json reply. Falls back to the first array in the
    /// object when the key differs between PRTG versions.
    static func rows(from data: Data, key: String) throws -> [LenientRecord] {
        guard case .object(let object) = try decodeRoot(data) else {
            throw PRTGError.invalidResponse("table.json is not a JSON object")
        }
        let record = LenientRecord(object)
        var list = record.value(key)
        if list == nil {
            list = object.first(where: { entry in
                if case .array = entry.value { return true }
                return false
            })?.value
        }
        guard let list else {
            throw PRTGError.invalidResponse("missing \"\(key)\" in table.json")
        }
        guard case .array(let items) = list else {
            throw PRTGError.invalidResponse("\"\(key)\" is not an array")
        }
        return items.compactMap { item in
            guard case .object(let fields) = item else { return nil }
            return LenientRecord(fields)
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
