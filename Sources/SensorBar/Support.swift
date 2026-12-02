import AppKit
import PRTGKit
import SwiftUI

// MARK: - Localization

/// SensorBar ships in English and Italian. Strings live next to the code that uses
/// them, which keeps the SwiftPM build free of resource bundles.
enum L10n {
    static let isItalian: Bool = (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("it")
}

/// Returns the Italian text when the user's preferred language is Italian, otherwise the English one.
func L(_ english: String, _ italian: String) -> String {
    L10n.isItalian ? italian : english
}

// MARK: - App info

enum AppInfo {
    static let bundleIdentifier = Bundle.main.bundleIdentifier ?? "io.github.ken5998.sensorbar"
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    static let repositoryURL = URL(string: "https://github.com/Ken5998/SensorBar")!
}

// MARK: - Status presentation

extension SensorStatus {
    var color: Color {
        Color(nsColor: nsColor)
    }

    var nsColor: NSColor {
        switch self {
        case .down:
            return .systemRed
        case .downPartial:
            return NSColor.systemRed.blended(withFraction: 0.35, of: .white) ?? .systemRed
        case .downAcknowledged:
            // A faded red: clearly a Down, but set apart from the ones nobody has taken yet.
            return NSColor.systemRed.blended(withFraction: 0.5, of: .systemGray) ?? .systemRed
        case .warning:
            return .systemYellow
        case .unusual:
            return .systemOrange
        case .up:
            return .systemGreen
        case .pausedByUser, .pausedByDependency, .pausedBySchedule, .pausedByLicense, .pausedUntil:
            return .systemBlue
        default:
            return .systemGray
        }
    }

    var label: String {
        switch self {
        case .down: return "Down"
        case .downPartial: return L("Down (partial)", "Down (parziale)")
        case .downAcknowledged: return L("Down (acknowledged)", "Down (confermato)")
        case .warning: return "Warning"
        case .unusual: return L("Unusual", "Insolito")
        case .up: return "Up"
        case .unknown: return L("Unknown", "Sconosciuto")
        case .collecting: return L("Collecting", "In raccolta")
        case .noProbe: return L("No probe", "Nessuna sonda")
        case .pausedByUser, .pausedByDependency, .pausedBySchedule, .pausedByLicense, .pausedUntil:
            return L("Paused", "In pausa")
        case .unspecified: return "-"
        }
    }
}

// MARK: - Errors

enum ErrorText {
    static func describe(_ error: Error) -> String {
        guard let error = error as? PRTGError else {
            return error.localizedDescription
        }
        switch error {
        case .invalidURL:
            return L("The server URL is not valid.", "L'URL del server non è valido.")
        case .unauthorized(let message):
            let base = L(
                "Login refused: check the API key or the username and passhash.",
                "Accesso negato: controlla l'API key oppure utente e passhash."
            )
            return base + (message.map { " (\($0))" } ?? "")
        case .http(let status, let message):
            return "HTTP \(status)" + (message.map { ": \($0)" } ?? "")
        case .invalidResponse(let detail):
            return L("Unexpected response from the server", "Risposta inattesa dal server") + " (\(detail))."
        case .untrustedCertificate:
            return L(
                "The server certificate is not trusted. If it is self-signed, enable “Accept self-signed certificates” for this server.",
                "Il certificato del server non è attendibile. Se è self-signed, attiva “Accetta certificati self-signed” per questo server."
            )
        case .tls(let detail):
            return L("Secure connection failed: ", "Connessione sicura non riuscita: ") + detail
        case .timedOut:
            return L("The server did not respond in time.", "Il server non ha risposto in tempo.")
        case .cannotConnect(let detail):
            return L("Cannot reach the server: ", "Impossibile raggiungere il server: ") + detail
        case .network(let detail):
            return detail
        }
    }
}
