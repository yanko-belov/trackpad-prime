import Foundation

private enum PresenceEffect: Equatable {
    case revealWindow
    case dock(Bool)
    case menuBar(Bool)
    case error
}

/// A deliberately non-idempotent menu host makes duplicate show requests visible.
/// It performs no AppKit calls and never opens a window or changes system state.
@MainActor
private final class FakePresenceHost: AppPresenceHost {
    var isPopoverShown = false
    var isWindowVisible = false
    var dockVisible = false
    var menuItemCount = 0
    var maximumMenuItemCount = 0
    var remainingDockFailures = 0
    var effects: [PresenceEffect] = []
    var errors: [String] = []

    func revealSettingsWindow() {
        effects.append(.revealWindow)
        isWindowVisible = true
        isPopoverShown = false
    }

    func setDockVisible(_ visible: Bool) -> Bool {
        effects.append(.dock(visible))
        if remainingDockFailures > 0 {
            remainingDockFailures -= 1
            return false
        }
        dockVisible = visible
        return true
    }

    func setMenuBarVisible(_ visible: Bool) {
        effects.append(.menuBar(visible))
        if visible {
            menuItemCount += 1
            maximumMenuItemCount = max(maximumMenuItemCount, menuItemCount)
        } else {
            menuItemCount = 0
            isPopoverShown = false
        }
    }

    func reportPresenceError(_ message: String) {
        effects.append(.error)
        errors.append(message)
    }
}

@MainActor
private final class PresenceTests {
    private var assertions = 0
    private var scenarios = 0
    private var scenario = ""
    private let states = [(false, false), (false, true), (true, false), (true, true)]

    private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        if !condition() {
            fputs("FAIL: \(scenario): \(message)\n", stderr)
            exit(1)
        }
    }

    private func check(_ name: String, _ body: () -> Void) {
        scenario = name
        scenarios += 1
        body()
    }

    func run() {
        check("all four initial visibility combinations") {
            for (dock, menuBar) in states {
                let host = FakePresenceHost()
                let coordinator = AppPresenceCoordinator(host: host)
                coordinator.apply(showInDock: dock, showInMenuBar: menuBar)
                expect(host.dockVisible == dock, "Dock must match its initial preference")
                expect(host.menuItemCount == (menuBar ? 1 : 0), "menu bar must match its initial preference")
                expect(!host.isWindowVisible, "initial visibility must not open settings")
                expect(host.effects.filter { $0 == .dock(dock) }.count == 1, "initial Dock state must be applied once")
                expect(host.effects.filter { $0 == .menuBar(menuBar) }.count == 1, "initial menu state must be applied once")
                expect(host.errors.isEmpty, "successful visibility changes must not report errors")
            }
        }

        check("every transition between the four visibility combinations") {
            for (oldDock, oldMenuBar) in states {
                for (newDock, newMenuBar) in states {
                    let host = FakePresenceHost()
                    let coordinator = AppPresenceCoordinator(host: host)
                    coordinator.apply(showInDock: oldDock, showInMenuBar: oldMenuBar)
                    host.effects.removeAll()
                    host.isWindowVisible = true
                    coordinator.apply(showInDock: newDock, showInMenuBar: newMenuBar)
                    expect(host.dockVisible == newDock, "Dock must reach the requested state")
                    expect(host.menuItemCount == (newMenuBar ? 1 : 0), "menu bar must reach the requested state")
                    expect(host.isWindowVisible, "an open settings window must remain available")
                    expect(!host.effects.contains(.revealWindow), "closed popovers must not trigger window activation")
                    expect(host.effects.filter { $0 == .dock(newDock) }.count == (oldDock == newDock ? 0 : 1),
                           "only a changed Dock preference must reach the host")
                    expect(host.effects.filter { $0 == .menuBar(newMenuBar) }.count == (oldMenuBar == newMenuBar ? 0 : 1),
                           "only a changed menu preference must reach the host")
                    expect(host.errors.isEmpty, "successful transitions must not report errors")
                }
            }
        }

        check("open popover transfers to a window before its anchor is removed") {
            for dock in [false, true] {
                let host = FakePresenceHost()
                let coordinator = AppPresenceCoordinator(host: host)
                coordinator.apply(showInDock: true, showInMenuBar: true)
                host.effects.removeAll()
                host.isPopoverShown = true
                coordinator.apply(showInDock: dock, showInMenuBar: false)
                expect(host.isWindowVisible, "settings must remain reachable, including when both icons are hidden")
                expect(!host.isPopoverShown && host.menuItemCount == 0, "the removed menu anchor must leave no popover")
                expect(host.dockVisible == dock, "window recovery must not override the Dock preference")
                let revealIndex = host.effects.firstIndex(of: .revealWindow)
                let removalIndex = host.effects.firstIndex(of: .menuBar(false))
                expect(revealIndex != nil && removalIndex != nil && revealIndex! < removalIndex!,
                       "the settings window must be revealed before the menu item is removed")
                expect(host.effects.filter { $0 == .revealWindow }.count == 1, "one popover needs one window reveal")
                host.effects.removeAll()
                coordinator.apply(showInDock: dock, showInMenuBar: false)
                expect(host.effects.isEmpty, "reapplying hidden-menu preferences must not reactivate the window")
            }
        }

        check("hiding a closed menu does not open a window") {
            for dock in [false, true] {
                let host = FakePresenceHost()
                let coordinator = AppPresenceCoordinator(host: host)
                coordinator.apply(showInDock: dock, showInMenuBar: true)
                host.effects.removeAll()
                coordinator.apply(showInDock: dock, showInMenuBar: false)
                expect(!host.isWindowVisible, "hiding a closed menu must stay unobtrusive")
                expect(host.menuItemCount == 0, "the closed menu item must be removed")
                expect(host.effects == [.menuBar(false)], "an unchanged Dock must not be changed during menu removal")
            }
        }

        check("Dock changes transfer an open popover before changing activation policy") {
            for dock in [false, true] {
                let host = FakePresenceHost()
                let coordinator = AppPresenceCoordinator(host: host)
                coordinator.apply(showInDock: !dock, showInMenuBar: true)
                host.effects.removeAll()
                host.isPopoverShown = true
                coordinator.apply(showInDock: dock, showInMenuBar: true)
                expect(host.isWindowVisible && !host.isPopoverShown, "Dock changes must keep open settings reachable")
                expect(host.dockVisible == dock, "the requested Dock change must still apply")
                expect(host.menuItemCount == 1, "keeping the menu visible must preserve one item")
                let revealIndex = host.effects.firstIndex(of: .revealWindow)
                let dockIndex = host.effects.firstIndex(of: .dock(dock))
                expect(revealIndex != nil && dockIndex != nil && revealIndex! < dockIndex!,
                       "the settings window must be revealed before changing activation policy")
                expect(!host.effects.contains(.menuBar(true)), "the existing menu item must not be recreated")
            }
        }

        check("unchanged visible-menu preferences leave an open popover alone") {
            for dock in [false, true] {
                let host = FakePresenceHost()
                let coordinator = AppPresenceCoordinator(host: host)
                coordinator.apply(showInDock: dock, showInMenuBar: true)
                host.effects.removeAll()
                host.isPopoverShown = true
                coordinator.apply(showInDock: dock, showInMenuBar: true)
                expect(host.isPopoverShown && !host.isWindowVisible, "unchanged presence must not interrupt the popover")
                expect(host.effects.isEmpty, "unchanged preferences must not cause host effects")
            }
        }

        check("Dock failures report errors and retry until successful") {
            let host = FakePresenceHost()
            let coordinator = AppPresenceCoordinator(host: host)
            host.remainingDockFailures = 2
            for attempt in 1...2 {
                coordinator.apply(showInDock: true, showInMenuBar: true)
                expect(!host.dockVisible, "failed Dock changes must leave the actual state unchanged")
                expect(host.errors.count == attempt, "each failed Dock attempt must report an error")
                expect(host.effects.filter { $0 == .dock(true) }.count == attempt, "failed Dock changes must be retried")
                expect(host.menuItemCount == 1, "Dock failure must not undo or duplicate the successful menu change")
            }
            expect(host.errors.allSatisfy { !$0.isEmpty }, "presence failures must provide a user-facing explanation")
            coordinator.apply(showInDock: true, showInMenuBar: true)
            expect(host.dockVisible, "a later successful retry must apply the Dock state")
            expect(host.errors.count == 2, "successful retries must not add another error")
            expect(host.effects.filter { $0 == .dock(true) }.count == 3, "retry must happen after two failures")
            host.effects.removeAll()
            coordinator.apply(showInDock: true, showInMenuBar: true)
            expect(host.effects.isEmpty, "a successful retry must be cached")

            host.remainingDockFailures = 1
            coordinator.apply(showInDock: false, showInMenuBar: false)
            expect(host.dockVisible && host.menuItemCount == 0, "a failed Dock hide must not prevent hiding the menu")
            expect(host.errors.count == 3, "a failed Dock hide must also report an error")
            coordinator.apply(showInDock: false, showInMenuBar: false)
            expect(!host.dockVisible, "a failed Dock hide must be retried")
            expect(host.effects.filter { $0 == .dock(false) }.count == 2, "both Dock hide attempts must reach the host")
        }

        check("reversing a failed Dock change preserves the last successful state") {
            let host = FakePresenceHost()
            let coordinator = AppPresenceCoordinator(host: host)
            coordinator.apply(showInDock: true, showInMenuBar: true)
            host.remainingDockFailures = 1
            coordinator.apply(showInDock: false, showInMenuBar: false)
            expect(host.dockVisible && host.menuItemCount == 0, "only the successful menu change must take effect")
            host.effects.removeAll()
            coordinator.apply(showInDock: true, showInMenuBar: false)
            expect(host.effects.isEmpty, "returning to the actual Dock state needs no redundant change")
            expect(host.errors.count == 1, "reversal must not repeat the prior failure")
        }

        check("repeated menu toggles never accumulate items") {
            let host = FakePresenceHost()
            let coordinator = AppPresenceCoordinator(host: host)
            coordinator.apply(showInDock: false, showInMenuBar: false)
            host.effects.removeAll()
            for _ in 0..<12 {
                coordinator.apply(showInDock: false, showInMenuBar: true)
                coordinator.apply(showInDock: false, showInMenuBar: true)
                expect(host.menuItemCount == 1, "repeated show requests must create only one item")
                coordinator.apply(showInDock: false, showInMenuBar: false)
                coordinator.apply(showInDock: false, showInMenuBar: false)
                expect(host.menuItemCount == 0, "repeated hide requests must leave no item")
            }
            expect(host.maximumMenuItemCount == 1, "the host must never have duplicate menu items")
            expect(host.effects.filter { $0 == .menuBar(true) }.count == 12, "each show transition must have exactly one effect")
            expect(host.effects.filter { $0 == .menuBar(false) }.count == 12, "each hide transition must have exactly one effect")
            expect(!host.isWindowVisible, "closed-menu toggles must not open settings")
        }

        check("an unexpected open popover is recovered even when preferences are unchanged") {
            let host = FakePresenceHost()
            let coordinator = AppPresenceCoordinator(host: host)
            coordinator.apply(showInDock: false, showInMenuBar: false)
            host.effects.removeAll()
            host.isPopoverShown = true
            coordinator.apply(showInDock: false, showInMenuBar: false)
            expect(host.isWindowVisible && !host.isPopoverShown, "recovery must depend on current presentation state")
            expect(host.effects == [.revealWindow], "recovery must not repeat cached visibility effects")
        }

        check("the coordinator does not retain its host") {
            var host: FakePresenceHost? = FakePresenceHost()
            let coordinator = AppPresenceCoordinator(host: host!)
            coordinator.apply(showInDock: false, showInMenuBar: true)
            expect(isKnownUniquelyReferenced(&host), "the coordinator must not retain its host")
            host = nil
            coordinator.apply(showInDock: true, showInMenuBar: false)
        }

        print("Passed \(scenarios) app-presence scenarios (\(assertions) assertions; isolated fake host, no desktop changes).")
    }
}

MainActor.assumeIsolated { PresenceTests().run() }
