import Foundation

/// How SensorBar authenticates against the PRTG HTTP API.
public enum PRTGAuth: Equatable, Sendable {
    /// API key created under Setup > Account Settings > API Keys (sent as `apitoken`).
    case apiToken(String)
    /// Username plus passhash (`/api/getpasshash.htm`). Also used by PRTG Hosted Monitor.
    case passhash(username: String, passhash: String)
    /// Username plus password. Only used once, to fetch the passhash.
    case password(username: String, password: String)

    var queryItems: [(String, String)] {
        switch self {
        case .apiToken(let token):
            return [("apitoken", token)]
        case .passhash(let username, let passhash):
            return [("username", username), ("passhash", passhash)]
        case .password(let username, let password):
            return [("username", username), ("password", password)]
        }
    }
}

/// Everything needed to talk to one PRTG core server.
public struct PRTGConnection: Equatable, Sendable {
    public var baseURL: URL
    public var auth: PRTGAuth
    /// Accept self-signed or otherwise untrusted TLS certificates for this server.
    public var allowsUntrustedCertificates: Bool

    public init(baseURL: URL, auth: PRTGAuth, allowsUntrustedCertificates: Bool = false) {
        self.baseURL = baseURL
        self.auth = auth
        self.allowsUntrustedCertificates = allowsUntrustedCertificates
    }

    /// Turns what a user typed ("prtg.local", "https://prtg/index.htm", …) into a base URL.
    public static func normalizeBaseURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = "https://" + text
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }

        components.scheme = scheme
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil

        var path = components.path
        for suffix in ["/index.htm", "/welcome.htm", "/home", "/public/login.htm"] {
            if path.lowercased().hasSuffix(suffix) {
                path = String(path.dropLast(suffix.count))
            }
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        components.path = path
        return components.url
    }
}

/// Builds PRTG API URLs. Kept separate from the client so it can be unit tested.
public struct PRTGRequestBuilder: Sendable {
    public let connection: PRTGConnection

    public init(connection: PRTGConnection) {
        self.connection = connection
    }

    public func url(path: String, query: [(String, String)], includeAuth: Bool = true) -> URL? {
        var items = query
        if includeAuth {
            items += connection.auth.queryItems
        }
        return Self.url(base: connection.baseURL, path: path, query: items)
    }

    public func request(path: String, query: [(String, String)], includeAuth: Bool = true) -> URLRequest? {
        guard let url = url(path: path, query: query, includeAuth: includeAuth) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        return request
    }

    /// Link to an object's page in the PRTG web interface.
    public static func webURL(base: URL, objectID: Int, kind: PRTGObjectKind = .sensor) -> URL? {
        url(base: base, path: kind.webPage, query: [("id", String(objectID))])
    }

    static func url(base: URL, path: String, query: [(String, String)]) -> URL? {
        var prefix = base.absoluteString
        while prefix.hasSuffix("/") {
            prefix.removeLast()
        }
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        let encoded = encode(query)
        return URL(string: prefix + normalizedPath + (encoded.isEmpty ? "" : "?" + encoded))
    }

    /// RFC 3986 query encoding. Unlike `URLQueryItem` this also escapes `+`, `&` and `=`,
    /// so passwords and acknowledge messages reach PRTG unchanged.
    public static func encode(_ items: [(String, String)]) -> String {
        items.map { escape($0.0) + "=" + escape($0.1) }.joined(separator: "&")
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func escape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }
}
