import Foundation
import PRTGKit
import Security

/// How a server's secret is stored. "Username and password" is only offered in the
/// editor: the password is exchanged for a passhash and never stored.
enum AuthMethod: String, Codable, CaseIterable, Identifiable {
    case apiToken
    case passhash

    var id: String { rawValue }
}

/// A configured PRTG server. Secrets are kept in the Keychain, not here.
struct ServerConfig: Codable, Identifiable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var url: String
    var authMethod: AuthMethod = .apiToken
    var username: String = ""
    var allowsUntrustedCertificates: Bool = false
    var isEnabled: Bool = true

    var baseURL: URL? {
        PRTGConnection.normalizeBaseURL(url)
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return baseURL?.host ?? L("Untitled server", "Server senza nome")
    }

    var keychainAccount: String {
        "server-\(id.uuidString)"
    }

    func connection(secret: String) -> PRTGConnection? {
        guard let baseURL, !secret.isEmpty else { return nil }
        let auth: PRTGAuth
        switch authMethod {
        case .apiToken:
            auth = .apiToken(secret)
        case .passhash:
            guard !username.isEmpty else { return nil }
            auth = .passhash(username: username, passhash: secret)
        }
        return PRTGConnection(baseURL: baseURL, auth: auth, allowsUntrustedCertificates: allowsUntrustedCertificates)
    }

    func webURL(objectID: Int? = nil, kind: PRTGObjectKind = .sensor) -> URL? {
        guard let baseURL else { return nil }
        guard let objectID, objectID > 0 else { return baseURL }
        return PRTGRequestBuilder.webURL(base: baseURL, objectID: objectID, kind: kind)
    }
}

extension ServerConfig {
    enum CodingKeys: String, CodingKey {
        case id, name, url, authMethod, username, allowsUntrustedCertificates, isEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        authMethod = try container.decodeIfPresent(AuthMethod.self, forKey: .authMethod) ?? .apiToken
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        allowsUntrustedCertificates = try container.decodeIfPresent(Bool.self, forKey: .allowsUntrustedCertificates) ?? false
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

/// Persists the server list (without secrets) in UserDefaults.
enum ServerStore {
    private static let key = "servers.v1"

    static func load(from defaults: UserDefaults = .standard) -> [ServerConfig] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ServerConfig].self, from: data)) ?? []
    }

    static func save(_ servers: [ServerConfig], to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Minimal wrapper around the login Keychain for API keys and passhashes.
enum Keychain {
    private static let service = "io.github.ken5998.sensorbar"

    struct Failure: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            let message = SecCopyErrorMessageString(status, nil) as String?
            return L("Keychain error", "Errore del Portachiavi") + " \(status)" + (message.map { ": \($0)" } ?? "")
        }
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func read(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery(account: account) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var query = baseQuery(account: account)
            query[kSecValueData as String] = data
            query[kSecAttrLabel as String] = "SensorBar (PRTG)"
            let addStatus = SecItemAdd(query as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw Failure(status: addStatus) }
        } else if status != errSecSuccess {
            throw Failure(status: status)
        }
    }

    static func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}
