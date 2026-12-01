import AppKit
import PRTGKit
import UserNotifications

/// Posts macOS notifications for new alarms. Clicking one opens the sensor in PRTG.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// `UNUserNotificationCenter` crashes in a bare executable without a bundle id
    /// (for example under `swift run`), so notifications are only used inside the .app.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func setUp() {
        center?.delegate = self
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        guard let center else { return false }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            return false
        }
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        guard let center else { return .denied }
        let settings = await center.notificationSettings()
        return settings.authorizationStatus
    }

    func deliver(_ events: [AlarmEvent], server: ServerConfig, prefs: Preferences) {
        guard prefs.notificationsEnabled, center != nil, !events.isEmpty else { return }

        let relevant = events.filter { event in
            guard event.sensor.priority >= prefs.minimumPriority else { return false }
            switch event.kind {
            case .alarm: return true
            case .warning: return prefs.notifyWarnings
            case .recovered: return prefs.notifyRecoveries
            }
        }
        guard !relevant.isEmpty else { return }

        // Avoid a wall of banners when many sensors change at once (e.g. a probe goes down).
        if relevant.count > 5 {
            let alarms = relevant.filter { $0.kind == .alarm }.count
            let warnings = relevant.filter { $0.kind == .warning }.count
            let recovered = relevant.filter { $0.kind == .recovered }.count
            var parts: [String] = []
            if alarms > 0 { parts.append(L("\(alarms) new alarms", "\(alarms) nuovi allarmi")) }
            if warnings > 0 { parts.append(L("\(warnings) new warnings", "\(warnings) nuovi warning")) }
            if recovered > 0 { parts.append(L("\(recovered) cleared", "\(recovered) rientrati")) }
            post(
                title: server.displayName,
                subtitle: "",
                body: parts.joined(separator: ", "),
                url: server.webURL(),
                threadID: server.id.uuidString,
                sound: prefs.notificationSound && alarms > 0
            )
            return
        }

        for event in relevant {
            let sensor = event.sensor
            let title: String
            switch event.kind {
            case .alarm:
                title = "🔴 \(sensor.status.label): \(sensor.name)"
            case .warning:
                title = "🟡 \(sensor.status.label): \(sensor.name)"
            case .recovered:
                title = "🟢 " + L("Cleared: ", "Rientrato: ") + sensor.name
            }
            let location = [sensor.device, server.displayName].filter { !$0.isEmpty }.joined(separator: " · ")
            post(
                title: title,
                subtitle: location,
                body: event.kind == .recovered ? L("No longer in alarm.", "Non è più in allarme.") : sensor.message,
                url: server.webURL(objectID: sensor.id),
                threadID: server.id.uuidString,
                sound: prefs.notificationSound && event.kind != .recovered
            )
        }
    }

    func sendTest() async {
        guard center != nil else { return }
        await requestAuthorization()
        post(
            title: "SensorBar",
            subtitle: L("Test notification", "Notifica di prova"),
            body: L("Notifications are working.", "Le notifiche funzionano."),
            url: nil,
            threadID: "test",
            sound: true
        )
    }

    private func post(title: String, subtitle: String, body: String, url: URL?, threadID: String, sound: Bool) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        if !subtitle.isEmpty {
            content.subtitle = subtitle
        }
        content.body = body
        content.threadIdentifier = threadID
        if sound {
            content.sound = .default
        }
        if let url {
            content.userInfo = ["url": url.absoluteString]
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request) { _ in }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let link = response.notification.request.content.userInfo["url"] as? String
        if let link, let url = URL(string: link) {
            Task { @MainActor in
                NSWorkspace.shared.open(url)
            }
        }
        completionHandler()
    }
}
