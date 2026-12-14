import Foundation

/// Keeps the settings window reachable when its menu-bar anchor is removed.
/// The host owns AppKit effects; tests exercise transitions without changing the desktop.
@MainActor
protocol AppPresenceHost: AnyObject {
    var isPopoverShown: Bool { get }
    func revealSettingsWindow()
    func setDockVisible(_ visible: Bool) -> Bool
    func setMenuBarVisible(_ visible: Bool)
    func reportPresenceError(_ message: String)
}

@MainActor
final class AppPresenceCoordinator {
    private weak var host: AppPresenceHost?
    private var appliedDockVisibility: Bool?
    private var appliedMenuBarVisibility: Bool?

    init(host: AppPresenceHost) { self.host = host }

    func apply(showInDock: Bool, showInMenuBar: Bool) {
        guard let host else { return }
        // Transfer the open settings UI before removing its anchor or changing
        // activation policy (which may dismiss a popover). Both hidden remains
        // supported, and closing the window never quits the app.
        if host.isPopoverShown && (!showInMenuBar || appliedDockVisibility != showInDock) {
            host.revealSettingsWindow()
        }
        if appliedMenuBarVisibility != showInMenuBar {
            host.setMenuBarVisible(showInMenuBar)
            appliedMenuBarVisibility = showInMenuBar
        }
        if appliedDockVisibility != showInDock {
            if host.setDockVisible(showInDock) { appliedDockVisibility = showInDock }
            else { host.reportPresenceError("macOS could not change Dock visibility. Try the switch again.") }
        }
    }
}
