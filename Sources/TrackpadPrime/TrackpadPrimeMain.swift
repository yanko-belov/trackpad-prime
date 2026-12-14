import AppKit
import Carbon
import Combine
import SwiftUI
import TrackpadPrimeCore

@main
struct TrackpadPrimeMain {
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--diagnose") {
            let controls = SystemControls()
            let monitor = TrackpadMonitor()
            let report = DiagnosticReport(controls: controls, trackpad: monitor.diagnostics, probe: TrackpadMonitor.probe(), testing: false)
            if arguments.contains("--json") { print(report.jsonString) }
            else {
                print("Trackpad Prime — read-only diagnostics (monitoring is not started)")
                print("Accessibility for this diagnostic process: \(report.accessibilityGranted ? "allowed" : "not allowed")")
                print("Check Status in the running app for its own permission and input capture.")
                print("Trackpad backend: \(report.trackpadProbe ?? "Unknown")")
                for capability in report.capabilities { print("\(capability.title): \(capability.state.rawValue) — \(capability.detail)") }
                print("Network: \(report.network). No analytics or persistent gesture logs.")
            }
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if arguments.contains("--render-preview") {
            renderPreview(arguments)
            return
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }

    @MainActor private static func renderPreview(_ arguments: [String]) {
        func value(_ option: String) -> String? {
            guard let index = arguments.firstIndex(of: option), arguments.count > index + 1,
                  !arguments[index + 1].hasPrefix("--") else { return nil }
            return arguments[index + 1]
        }
        guard let output = value("--render-preview") else { fail("--render-preview requires an output PNG path") }
        let scenarioName = value("--scenario") ?? "current"
        guard let scenario = PreviewScenario(rawValue: scenarioName) else { fail("Unknown preview scenario: \(scenarioName)") }
        let appearanceName = value("--appearance") ?? "system"
        guard let appearance = Appearance(rawValue: appearanceName) else { fail("Unknown appearance: \(appearanceName)") }
        let tabName = value("--tab") ?? (arguments.contains("--privacy") ? "privacy" : arguments.contains("--gestures") ? "gestures" : scenario == .testing ? "status" : "controls")
        guard let tab = PanelTab.allCases.first(where: { $0.rawValue.lowercased() == tabName }) else { fail("Unknown panel: \(tabName)") }
        let model = AppModel(preview: true, scenario: scenario, appearance: appearance)
        model.selectedTab = tab
        let appearanceNameForPreview: NSAppearance.Name = arguments.contains("--increase-contrast")
            ? (appearance == .dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua)
            : (appearance == .dark ? .darkAqua : .aqua)
        if let nativeAppearance = NSAppearance(named: appearanceNameForPreview), appearance != .system {
            NSApp.appearance = nativeAppearance
        }
        let frame = NSRect(x: 0, y: 0, width: 420, height: 730)
        let root = ControlPanel(model: model, openWindow: nil)
            .environment(\.previewAccessibilityOptions, PreviewAccessibilityOptions(
                // AppKit's offscreen bitmap capture omits GPU-composited glass
                // and can drop adjacent content. Capture our native solid fallback;
                // only a live window can verify the actual glass appearance.
                reduceTransparency: true,
                increasedContrast: arguments.contains("--increase-contrast")))
        let view = NSHostingView(rootView: root)
        view.frame = frame
        view.wantsLayer = true
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fail("Could not allocate preview") }
        // First populate lazily created scroll content. SwiftUI can rasterize
        // text at 1x in a detached view, even on a Retina screen.
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        func prepare(_ layer: CALayer) {
            // Text is drawn from the layer origin. Keep image-backed layers
            // intact so icons and disclosure arrows retain their own pixels.
            if layer.contentsGravity == .topLeft, layer.contentsScale < scale {
                layer.contentsScale = scale
                layer.setNeedsDisplay()
            }
            layer.sublayers?.forEach(prepare)
        }
        if let layer = view.layer { prepare(layer) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { fail("Could not encode preview") }
        do { try data.write(to: URL(fileURLWithPath: output)) }
        catch { fail("Could not write preview: \(error)") }
        print("Rendered \(tabName) / \(scenarioName) / \(appearanceName) with solid preview materials. No input monitoring, preference writes, or system actions. Liquid Glass styling and backdrop refraction require a live window.")
        model.shutdown()
    }
    private static func fail(_ message: String) -> Never { fputs("\(message)\n", stderr); exit(2) }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSPopoverDelegate, AppPresenceHost {
    private var model: AppModel!
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var window: NSWindow?
    private var visibilityObservation: AnyCancellable?
    private lazy var presence = AppPresenceCoordinator(host: self)
    private let closedMenuIcon = MenuBarIcon.make(panelOpen: false)
    private let openMenuIcon = MenuBarIcon.make(panelOpen: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A deliberate Finder/Spotlight launch always reopens the controls,
        // including after both icons have been hidden. Login starts quietly.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let loginLaunch = event?.eventID == kAEOpenApplication &&
            event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        model = AppModel()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = NSSize(width: 400, height: 700)
        popover.contentViewController = NSHostingController(rootView: ControlPanel(model: model, openWindow: { [weak self] in self?.showWindow(activate: true) }))
        installMainMenu()
        presence.apply(showInDock: model.configuration.showInDock, showInMenuBar: model.configuration.showInMenuBar)
        visibilityObservation = model.$configuration
            .removeDuplicates { $0.showInDock == $1.showInDock && $0.showInMenuBar == $1.showInMenuBar }
            .dropFirst()
            // Published emits before didSet. Apply after SwiftUI finishes the
            // switch action, so removing its popover cannot interrupt the edit.
            .receive(on: RunLoop.main)
            .sink { [weak self] configuration in
                self?.presence.apply(showInDock: configuration.showInDock, showInMenuBar: configuration.showInMenuBar)
            }
        if !loginLaunch || CommandLine.arguments.contains("--show-window") {
            showWindow(activate: true)
        }
        UserDefaults.standard.set(true, forKey: "hasLaunched")
    }

    private func installMainMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem(); menu.addItem(appItem)
        let appMenu = NSMenu(title: "Trackpad Prime"); appItem.submenu = appMenu
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self; appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Trackpad Prime", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Trackpad Prime", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let viewItem = NSMenuItem(); menu.addItem(viewItem)
        let viewMenu = NSMenu(title: "View"); viewItem.submenu = viewMenu
        for (index, tab) in PanelTab.allCases.enumerated() {
            let item = NSMenuItem(title: tab.rawValue, action: #selector(showPane(_:)), keyEquivalent: String(index + 1))
            item.target = self; item.representedObject = tab.rawValue
            viewMenu.addItem(item)
        }
        let windowItem = NSMenuItem(); menu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window"); windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = menu
    }

    var isPopoverShown: Bool { popover.isShown }
    func revealSettingsWindow() { showWindow(activate: true) }
    func reportPresenceError(_ message: String) { model.reportAppPresenceError(message) }

    func setDockVisible(_ visible: Bool) -> Bool {
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return true }
        let wasVisible = !NSApp.isHidden && window?.isVisible == true && window?.isMiniaturized == false
        let wasKey = window?.isKeyWindow == true
        guard NSApp.setActivationPolicy(policy) else { return false }
        // Changing activation policy can order out a window. Keep the settings
        // that contain the switch visible, without activating a background app.
        if wasVisible {
            window?.orderFront(nil)
            if wasKey { window?.makeKey(); NSApp.activate(ignoringOtherApps: true) }
        }
        return true
    }

    func setMenuBarVisible(_ visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem = item
            if let button = item.button {
                button.target = self; button.action = #selector(togglePopover)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.setAccessibilityLabel("Trackpad Prime")
                button.setAccessibilityHelp("Open trackpad controls. Right-click to open the window.")
            }
            updateMenuBarIcon()
        } else if let item = statusItem {
            popover.performClose(nil)
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func updateMenuBarIcon() {
        guard let button = statusItem?.button else { return }
        let panelOpen = !NSApp.isHidden && (popover.isShown || (window?.isVisible == true && window?.isMiniaturized == false))
        button.image = panelOpen ? openMenuIcon : closedMenuIcon
        button.highlight(popover.isShown)
        button.toolTip = "Trackpad Prime — " + (panelOpen ? "controls open" : "trackpad controls")
    }

    @objc private func togglePopover() {
        if NSApp.currentEvent?.type == .rightMouseUp { showWindow(activate: true); return }
        if popover.isShown { popover.performClose(nil) }
        else if let button = statusItem?.button {
            model.refreshStatus()
            if NSApp.isHidden { NSApp.unhide(nil) }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
        updateMenuBarIcon()
    }
    @objc private func showSettings() { model.selectedTab = .general; showWindow(activate: true) }
    @objc private func showPane(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let tab = PanelTab(rawValue: name) else { return }
        model.selectedTab = tab
        if !popover.isShown { showWindow(activate: true) }
    }
    private func showWindow(activate: Bool) {
        popover.performClose(nil)
        if window == nil {
            let controller = NSHostingController(rootView: ControlPanel(model: model, openWindow: nil))
            let newWindow = NSWindow(contentViewController: controller)
            newWindow.title = "Trackpad Prime"
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            newWindow.titlebarAppearsTransparent = true
            newWindow.titleVisibility = .hidden
            newWindow.isReleasedWhenClosed = false
            newWindow.contentMinSize = NSSize(width: 400, height: 600)
            newWindow.setContentSize(NSSize(width: 420, height: min(730, (NSScreen.main?.visibleFrame.height ?? 800) - 60)))
            newWindow.delegate = self
            newWindow.center()
            window = newWindow
        }
        model.refreshStatus()
        if activate {
            if NSApp.isHidden { NSApp.unhide(nil) }
            window?.deminiaturize(nil)
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else { window?.orderFront(nil) }
        updateMenuBarIcon()
    }
    func popoverDidShow(_ notification: Notification) { updateMenuBarIcon() }
    func popoverDidClose(_ notification: Notification) { model.setTesting(false); updateMenuBarIcon() }
    func windowWillClose(_ notification: Notification) {
        model.setTesting(false)
        // willClose arrives before AppKit updates isVisible.
        DispatchQueue.main.async { [weak self] in self?.updateMenuBarIcon() }
    }
    func windowDidMiniaturize(_ notification: Notification) { model.setTesting(false); updateMenuBarIcon() }
    func windowDidDeminiaturize(_ notification: Notification) { updateMenuBarIcon() }
    func windowDidBecomeKey(_ notification: Notification) { updateMenuBarIcon() }
    func applicationDidHide(_ notification: Notification) { updateMenuBarIcon() }
    func applicationDidUnhide(_ notification: Notification) { updateMenuBarIcon() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow(activate: true)
        return false // The reopen was handled, including when both icons are hidden.
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        visibilityObservation?.cancel()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        model.shutdown()
    }
}
