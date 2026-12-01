import Combine
import Foundation

/// User preferences, persisted in UserDefaults.
@MainActor
final class Preferences: ObservableObject {
    private enum Keys {
        static let refreshInterval = "refreshInterval"
        static let notificationsEnabled = "notificationsEnabled"
        static let notifyWarnings = "notifyWarnings"
        static let notifyRecoveries = "notifyRecoveries"
        static let notificationSound = "notificationSound"
        static let minimumPriority = "minimumPriority"
        static let showWarningsInMenuBar = "showWarningsInMenuBar"
        static let showUnusualInMenuBar = "showUnusualInMenuBar"
        static let showAcknowledged = "showAcknowledged"
    }

    private let defaults: UserDefaults

    /// Seconds between two polls of every server.
    @Published var refreshInterval: Double = 60 {
        didSet { defaults.set(refreshInterval, forKey: Keys.refreshInterval) }
    }

    @Published var notificationsEnabled: Bool = true {
        didSet { defaults.set(notificationsEnabled, forKey: Keys.notificationsEnabled) }
    }

    @Published var notifyWarnings: Bool = false {
        didSet { defaults.set(notifyWarnings, forKey: Keys.notifyWarnings) }
    }

    @Published var notifyRecoveries: Bool = true {
        didSet { defaults.set(notifyRecoveries, forKey: Keys.notifyRecoveries) }
    }

    @Published var notificationSound: Bool = true {
        didSet { defaults.set(notificationSound, forKey: Keys.notificationSound) }
    }

    /// Only notify for sensors with at least this PRTG priority (1-5).
    @Published var minimumPriority: Int = 1 {
        didSet { defaults.set(minimumPriority, forKey: Keys.minimumPriority) }
    }

    @Published var showWarningsInMenuBar: Bool = true {
        didSet { defaults.set(showWarningsInMenuBar, forKey: Keys.showWarningsInMenuBar) }
    }

    @Published var showUnusualInMenuBar: Bool = false {
        didSet { defaults.set(showUnusualInMenuBar, forKey: Keys.showUnusualInMenuBar) }
    }

    @Published var showAcknowledged: Bool = true {
        didSet { defaults.set(showAcknowledged, forKey: Keys.showAcknowledged) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.refreshInterval: 60.0,
            Keys.notificationsEnabled: true,
            Keys.notifyWarnings: false,
            Keys.notifyRecoveries: true,
            Keys.notificationSound: true,
            Keys.minimumPriority: 1,
            Keys.showWarningsInMenuBar: true,
            Keys.showUnusualInMenuBar: false,
            Keys.showAcknowledged: true,
        ])
        refreshInterval = max(15, defaults.double(forKey: Keys.refreshInterval))
        notificationsEnabled = defaults.bool(forKey: Keys.notificationsEnabled)
        notifyWarnings = defaults.bool(forKey: Keys.notifyWarnings)
        notifyRecoveries = defaults.bool(forKey: Keys.notifyRecoveries)
        notificationSound = defaults.bool(forKey: Keys.notificationSound)
        minimumPriority = min(5, max(1, defaults.integer(forKey: Keys.minimumPriority)))
        showWarningsInMenuBar = defaults.bool(forKey: Keys.showWarningsInMenuBar)
        showUnusualInMenuBar = defaults.bool(forKey: Keys.showUnusualInMenuBar)
        showAcknowledged = defaults.bool(forKey: Keys.showAcknowledged)
    }
}
