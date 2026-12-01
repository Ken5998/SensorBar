import AppKit
import Combine
import SwiftUI

/// Draws the menu bar icon: coloured count badges when something is wrong,
/// a template symbol (that follows the menu bar appearance) otherwise.
@MainActor
enum StatusIcon {
    private struct Badge {
        let count: Int
        let fill: NSColor
        let text: NSColor
    }

    static func image(summary: StatusSummary, prefs: Preferences, hasServers: Bool) -> NSImage {
        var badges: [Badge] = []
        if summary.alarms > 0 {
            badges.append(Badge(count: summary.alarms, fill: .systemRed, text: .white))
        }
        if prefs.showWarningsInMenuBar, summary.warning > 0 {
            badges.append(Badge(count: summary.warning, fill: .systemYellow, text: .black))
        }
        if prefs.showUnusualInMenuBar, summary.unusual > 0 {
            badges.append(Badge(count: summary.unusual, fill: .systemOrange, text: .white))
        }
        if !badges.isEmpty {
            let image = badgeImage(badges)
            image.accessibilityDescription = tooltip(summary: summary, hasServers: hasServers)
            return image
        }

        let allFailing = summary.enabledServers > 0 && summary.failingServers == summary.enabledServers
        let symbolName = (hasServers && allFailing) ? "exclamationmark.triangle" : "waveform.path.ecg"
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SensorBar") ?? NSImage()
        let image = base.withSymbolConfiguration(configuration) ?? base
        image.isTemplate = true
        return image
    }

    static func tooltip(summary: StatusSummary, hasServers: Bool) -> String {
        guard hasServers else {
            return L("SensorBar: no PRTG server configured", "SensorBar: nessun server PRTG configurato")
        }
        var parts: [String] = []
        if summary.alarms > 0 { parts.append("\(summary.alarms) down") }
        if summary.warning > 0 { parts.append("\(summary.warning) warning") }
        if summary.unusual > 0 { parts.append(L("\(summary.unusual) unusual", "\(summary.unusual) insoliti")) }
        if summary.acknowledged > 0 { parts.append(L("\(summary.acknowledged) acknowledged", "\(summary.acknowledged) confermati")) }
        if summary.failingServers > 0 {
            parts.append(L("\(summary.failingServers) server(s) unreachable", "\(summary.failingServers) server non raggiungibili"))
        }
        if parts.isEmpty {
            parts.append(summary.hasLoaded ? L("all sensors OK", "tutti i sensori OK") : L("loading…", "caricamento…"))
        }
        return "SensorBar: " + parts.joined(separator: ", ")
    }

    private static func badgeImage(_ badges: [Badge]) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        let height: CGFloat = 16
        let padding: CGFloat = 5
        let spacing: CGFloat = 3

        let labels = badges.map { badge in
            NSAttributedString(string: "\(badge.count)", attributes: [.font: font, .foregroundColor: badge.text])
        }
        let widths = labels.map { max(ceil($0.size().width) + padding * 2, height) }
        let totalWidth = widths.reduce(0, +) + spacing * CGFloat(max(0, badges.count - 1))

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for (index, badge) in badges.enumerated() {
                let rect = NSRect(x: x, y: 0, width: widths[index], height: height)
                badge.fill.setFill()
                NSBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
                let label = labels[index]
                let size = label.size()
                label.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
                x += widths[index] + spacing
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Owns the status item and the popover with the alarm list.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let openSettings: () -> Void
    private let openWindow: () -> Void
    private var cancellables = Set<AnyCancellable>()

    init(model: AppModel, openSettings: @escaping () -> Void, openWindow: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
        self.openWindow = openWindow
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let panel = PanelView(
            openSettings: { [weak self] in self?.showSettingsFromPanel() },
            openWindow: { [weak self] in self?.showWindowFromPanel() }
        )
            .environmentObject(model)
            .environmentObject(model.prefs)
        popover.contentViewController = NSHostingController(rootView: panel)
        popover.contentSize = NSSize(width: PanelView.width, height: PanelView.height)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
        }

        updateIcon(summary: model.summary, hasServers: !model.servers.isEmpty)

        model.$summary
            .combineLatest(model.$servers)
            .receive(on: RunLoop.main)
            .sink { [weak self] value in
                self?.updateIcon(summary: value.0, hasServers: !value.1.isEmpty)
            }
            .store(in: &cancellables)

        model.prefs.objectWillChange
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateIcon(summary: self.model.summary, hasServers: !self.model.servers.isEmpty)
            }
            .store(in: &cancellables)
    }

    private func updateIcon(summary: StatusSummary, hasServers: Bool) {
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.image(summary: summary, prefs: model.prefs, hasServers: hasServers)
        button.toolTip = StatusIcon.tooltip(summary: summary, hasServers: hasServers)
    }

    @objc private func handleClick(_ sender: Any?) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem.button else { return }
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        model.refreshIfStale()
    }

    private func showMenu() {
        if popover.isShown {
            popover.performClose(nil)
        }
        let menu = NSMenu()
        menu.addItem(withTitle: L("Open SensorBar Window", "Apri finestra SensorBar"), action: #selector(windowFromMenu), keyEquivalent: "0").target = self
        menu.addItem(withTitle: L("Refresh Now", "Aggiorna ora"), action: #selector(refreshNow), keyEquivalent: "r").target = self
        menu.addItem(withTitle: L("Settings…", "Impostazioni…"), action: #selector(settingsFromMenu), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Quit SensorBar", "Esci da SensorBar"), action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func showSettingsFromPanel() {
        popover.performClose(nil)
        openSettings()
    }

    private func showWindowFromPanel() {
        popover.performClose(nil)
        openWindow()
    }

    @objc private func windowFromMenu() {
        openWindow()
    }

    @objc private func refreshNow() {
        Task { await self.model.refreshAll() }
    }

    @objc private func settingsFromMenu() {
        openSettings()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
