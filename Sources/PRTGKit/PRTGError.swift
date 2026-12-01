import Foundation

public enum PRTGError: Error, Equatable, Sendable {
    case invalidURL
    case unauthorized(String?)
    case http(status: Int, message: String?)
    case invalidResponse(String)
    case untrustedCertificate
    case tls(String)
    case timedOut
    case cannotConnect(String)
    case network(String)

    init(urlError: URLError) {
        switch urlError.code {
        case .serverCertificateUntrusted,
             .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid:
            self = .untrustedCertificate
        case .secureConnectionFailed:
            self = .tls(urlError.localizedDescription)
        case .timedOut:
            self = .timedOut
        case .cannotFindHost,
             .cannotConnectToHost,
             .dnsLookupFailed,
             .notConnectedToInternet,
             .networkConnectionLost:
            self = .cannotConnect(urlError.localizedDescription)
        case .userAuthenticationRequired:
            self = .unauthorized(nil)
        default:
            self = .network(urlError.localizedDescription)
        }
    }
}

extension PRTGError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The server URL is not valid."
        case .unauthorized(let message):
            return "Authentication failed" + (message.map { ": \($0)" } ?? ".")
        case .http(let status, let message):
            return "HTTP \(status)" + (message.map { ": \($0)" } ?? "")
        case .invalidResponse(let detail):
            return "Unexpected response from the server (\(detail))."
        case .untrustedCertificate:
            return "The server certificate is not trusted."
        case .tls(let detail):
            return "Secure connection failed: \(detail)"
        case .timedOut:
            return "The server did not respond in time."
        case .cannotConnect(let detail):
            return "Cannot reach the server: \(detail)"
        case .network(let detail):
            return detail
        }
    }
}
