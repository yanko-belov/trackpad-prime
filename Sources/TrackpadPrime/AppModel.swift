import AppKit
import Combine
import ServiceManagement
import SwiftUI
import TrackpadPrimeCore

enum PreviewScenario: String, CaseIterable {
    case current, ready, setup, unavailable, paused, testing
}

@MainActor
final class AppModel: ObservableObject {
    let isPreview: Bool
    let previewScenario: PreviewScenario
    @Published var configuration: Configuration {
        didSet {
            guard configuration != oldValue else { return }
            if !isPreview, let data = try? JSONEncoder().encode(configuration) {
                UserDefaults.standard.set(data, forKey: "configuration.v1")
            }
            cancelGestures()
            updateMonitoring()
        }
    }
    @Published private(set) var monitoring = false
    @Published private(set) var deviceStatus = "Waiting for setup"
    @Published private(set) var deviceCount = 0
    @Published private(set) var activeEdge: TrackpadPrimeCore.Edge?
    @Published var selectedTab = PanelTab.controls {
        didSet { if selectedTab != .status { setTesting(false) } }
    }
    @Published private(set) var lastAction = "No gesture recognised yet"
    @Published private(set) var recognisedCount = 0
    @Published private(set) var testContact: Contact?
    @Published private(set) var testing = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var loginMessage: String?
    @Published private(set) var notice: String?
    @Published private(set) var diagnosticsCopied = false
    @Published private(set) var inputSummary = "Waiting for a touch"
    @Published var gestureMapExpanded = false
    let controls = SystemControls()
    let updater = Updater()
    private let monitor = TrackpadMonitor()
    private let pointer = PointerHold()
    private let mouseInput = MouseInputCapture()
    private var coordinator = GestureCoordinator()
    private var cornerClicks = CornerClickRecognizer()
    private var pointerExpected = false
    private var inputGeneration: UInt64 = 0
    private var timer: Timer?
    private var refreshObservation: AnyCancellable?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var systemAsleep = false
    private var sessionActive = true
    private var lastHealthCheck = 0.0
    private var lastControlsRefresh = 0.0
    private var lastContactUpdate = 0.0
    private var monitoringPolicy = MonitoringPolicy()
    @Published private(set) var captureUnavailable = false
    private var wakeRestartPending = false
    private static let disconnectedNotice = "Trackpad disconnected. Trackpad Prime reconnects when it’s available."

    init(preview: Bool = false, scenario: PreviewScenario = .current, appearance: Appearance? = nil) {
        isPreview = preview
        previewScenario = scenario
        var stored = preview ? Configuration() : UserDefaults.standard.data(forKey: "configuration.v1")
            .flatMap { try? JSONDecoder().decode(Configuration.self, from: $0) } ?? Configuration()
        stored.sanitize()
        if let appearance { stored.appearance = appearance }
        if preview && scenario == .paused { stored.enabled = false }
        configuration = stored
        refreshObservation = controls.objectWillChange.merge(with: updater.objectWillChange)
            .sink { [weak self] _ in self?.objectWillChange.send() }
        updater.isIdle = { [weak self] in self?.isIdle ?? true }
        monitor.onFrame = { [weak self] contacts, time, device in self?.receive(contacts, time: time, device: device) }
        monitor.onInterruption = { [weak self] reason in
            guard let self else { return }
            self.cancelGestures()
            self.notice = reason
        }
        mouseInput.onMouseDown = { [weak self] modifiers in self?.receiveClick(modifiers: modifiers) ?? false }
        mouseInput.shouldSuppressScroll = { [weak self] in
            guard let self, self.monitoring, !self.testing, self.configuration.enabled else { return false }
            return self.coordinator.pointerHoldRequested && self.configuration.allows(self.currentModifiers)
        }
        // The tap re-arms itself; only the gesture in progress is lost.
        mouseInput.onFailure = { [weak self] _ in self?.cancelGestures() }
        controls.refresh()
        if preview {
            deviceStatus = "Input monitoring is off in this preview."
            if scenario == .testing {
                selectedTab = .status; testing = true
                testContact = Contact(id: 1, x: 0.96, y: 0.58)
                activeEdge = .right; recognisedCount = 3
                lastAction = "Sound up recognised — no action sent"
            }
            return
        }
        refreshLoginStatus()
        updateMonitoring()
        timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) { model in
            model.systemAsleep = true; model.setTesting(false); model.stopMonitoring()
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { model in
            model.systemAsleep = false; model.updateMonitoring(); model.restartAfterWake()
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification) { model in
            model.restartAfterWake()
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidResignActiveNotification) { model in
            model.sessionActive = false; model.setTesting(false); model.stopMonitoring()
        }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidBecomeActiveNotification) { model in
            model.sessionActive = true; model.updateMonitoring()
        }
        observe(.default, NSApplication.didBecomeActiveNotification) { model in model.refreshStatus() }
    }

    var accessibilityGranted: Bool { isPreview && previewScenario != .current ? previewScenario != .setup : controls.accessibilityGranted }
    var isReady: Bool {
        if isPreview { return [.ready, .testing].contains(previewScenario) }
        return monitoring && (testing || (controls.accessibilityGranted && !captureUnavailable))
    }
    var volume: Double? { isPreview && previewScenario != .current ? 0.42 : controls.volume }
    var brightness: Double? { isPreview && previewScenario != .current ? 0.68 : controls.brightness }
    var isMuted: Bool { isPreview && previewScenario != .current ? false : controls.isMuted }
    var canSetVolume: Bool { !testing && (isPreview ? volume != nil : controls.canSetVolume) }
    var canSetBrightness: Bool { !testing && (isPreview ? brightness != nil : controls.canSetBrightness) }
    var status: String {
        if isPreview && previewScenario == .current { return "Preview · monitoring off" }
        if testing { return "Testing · no system changes" }
        if !configuration.enabled { return "Gestures paused" }
        if systemAsleep || !sessionActive { return "Waiting for your session" }
        if !accessibilityGranted { return "Accessibility needed" }
        if captureUnavailable { return "Reconnecting input…" }
        guard isReady else { return "Trackpad unavailable" }
        switch configuration.requiredModifier {
        case .none: return "Trackpad ready"
        case .fn: return "Trackpad ready · Hold Fn"
        case .option: return "Trackpad ready · Hold Option"
        }
    }
    var statusColor: Color {
        if testing { return .blue }
        if !configuration.enabled { return .secondary }
        return isReady ? .green : .orange
    }
    var colorScheme: ColorScheme? {
        switch configuration.appearance { case .system: return nil; case .light: return .light; case .dark: return .dark }
    }
    var connectedTrackpads: Int { isPreview && [.ready, .testing].contains(previewScenario) ? 1 : deviceCount }
    var diagnostics: TrackpadDiagnostics { monitor.diagnostics }
    var clickCaptureActive: Bool { mouseInput.isActive }
    var capabilities: [SystemCapabilityStatus] { controls.capabilities }
    var errorMessage: String? { notice ?? controls.lastError }

    func refreshStatus() {
        guard !isPreview else { return }
        controls.refresh(); refreshLoginStatus(); updateMonitoring()
        deviceCount = monitor.deviceCount
        inputSummary = monitor.diagnostics.hasReceivedFrame ? "Touch input received" : "Waiting for a touch"
    }
    func reconnect() {
        guard !isPreview else { return }
        stopMonitoring(); controls.refresh(); updateMonitoring()
    }
    func checkForUpdates() {
        guard !isPreview else { return }
        Task { await updater.check() }
    }
    /// The updater relaunches only between gestures.
    var isIdle: Bool { !testing && !pointerExpected && activeEdge == nil }
    func installUpdate() {
        guard !isPreview else { return }
        if case .available(let release) = updater.state {
            if updater.canInstall { Task { await updater.install(release) } } else { NSWorkspace.shared.open(release.pageURL) }
        }
    }
    func shutdown() {
        timer?.invalidate(); timer = nil
        observers.forEach { $0.0.removeObserver($0.1) }; observers.removeAll()
        stopMonitoring()
        mouseInput.stop()
    }
    func setTesting(_ enabled: Bool) {
        guard testing != enabled else { return }
        cancelGestures()
        testing = enabled; recognisedCount = 0; testContact = nil
        lastAction = enabled ? "Slide an edge or click a corner" : "No gesture recognised yet"
        updateMonitoring()
    }
    func resetTest() { cancelGestures(); recognisedCount = 0; lastAction = "Slide an edge or click a corner" }
    func dismissError() { notice = nil; controls.dismissError() }
    func reportAppPresenceError(_ message: String) {
        guard !isPreview else { return }
        notice = message
    }
    func requestAccessibility() {
        guard !isPreview else { return }
        controls.requestAccessibility(); controls.openAccessibilitySettings()
        updateMonitoring()
    }
    func showAppInFinder() {
        guard !isPreview else { return }
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
    func setVolume(_ value: Double) { guard !isPreview && !testing else { return }; controls.setVolume(value) }
    func setBrightness(_ value: Double) { guard !isPreview && !testing else { return }; controls.setBrightness(value) }
    func perform(_ action: ShortcutAction) { guard !isPreview && !testing else { return }; controls.perform(action: action) }
    func restoreGestureDefaults() {
        let appearance = configuration.appearance
        var defaults = Configuration(); defaults.appearance = appearance
        defaults.enabled = configuration.enabled
        defaults.showInDock = configuration.showInDock
        defaults.showInMenuBar = configuration.showInMenuBar
        configuration = defaults
    }
    func setLaunchAtLogin(_ enabled: Bool) {
        guard !isPreview else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            refreshLoginStatus()
        } catch { refreshLoginStatus(); loginMessage = error.localizedDescription }
    }
    func openLoginSettings() { guard !isPreview else { return }; SMAppService.openSystemSettingsLoginItems() }
    func copyDiagnostics() {
        guard !isPreview else { return }
        let report = DiagnosticReport(controls: controls, trackpad: monitor.diagnostics, probe: nil, testing: testing,
                                      inputCaptureActive: mouseInput.isActive)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report.jsonString, forType: .string)
        diagnosticsCopied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.diagnosticsCopied = false }
    }
    private func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled || status == .requiresApproval
        loginMessage = status == .requiresApproval ? "Approval needed in System Settings → Login Items." : nil
    }
    private func observe(_ center: NotificationCenter, _ name: Notification.Name, perform: @escaping (AppModel) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { perform(self) } }
        }
        observers.append((center, token))
    }
    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        if !coordinator.tick(now: now).isEmpty {
            cancelGestures()
            notice = "The touch stream stopped. Lift your finger before trying again."
        }
        if pointerExpected && (!pointer.isActive || !configuration.allows(currentModifiers)) {
            let failure = pointer.isActive ? nil : pointer.lastError
            cancelGestures()
            if let failure { notice = failure }
        }
        if now - lastControlsRefresh >= 1 {
            lastControlsRefresh = now
            controls.refresh()
            mouseInput.releaseStaleButtons()
            updateMonitoring()
            if configuration.checkForUpdates {
                updater.tick(installAutomatically: configuration.installUpdatesAutomatically, idle: isIdle)
            }
        }
        if now - lastHealthCheck >= 5 {
            lastHealthCheck = now
            if monitoring {
                if monitor.refreshHealth() {
                    deviceStatus = monitor.status
                } else {
                    let reason = monitor.status
                    stopMonitoring(); deviceStatus = reason
                    notice = Self.disconnectedNotice
                }
            }
            deviceCount = monitor.deviceCount
            inputSummary = monitor.diagnostics.hasReceivedFrame ? "Touch input received" : "Waiting for a touch"
        }
    }
    private func updateMonitoring() {
        guard !isPreview else { return }
        let authorized = controls.accessibilityGranted
        let action = monitoringPolicy.action(now: ProcessInfo.processInfo.systemUptime,
            enabled: configuration.enabled, testing: testing, sessionActive: !systemAsleep && sessionActive,
            accessibility: authorized, monitoring: monitoring, capturing: mouseInput.isActive)
        // A consumed mouse-down must keep its matching mouse-up. Once the
        // pair is complete, a paused session no longer needs a click tap.
        if (!authorized || action == .suspend) && !mouseInput.hasCapturedButtons && mouseInput.isActive {
            mouseInput.stop()
        }
        switch action {
        case .suspend:
            if monitoring || deviceStatus != "Paused" || captureUnavailable { stopMonitoring() }
            return
        case .wait:
            if captureUnavailable && mouseInput.isActive { captureUnavailable = false }
            return
        case .restoreCapture:
            if !testing && !captureUnavailable { cancelGestures() }
            let unavailable = !mouseInput.start()
            if captureUnavailable != unavailable { captureUnavailable = unavailable }
            return
        case .start:
            break
        }
        captureUnavailable = authorized && !mouseInput.start()
        if captureUnavailable && !testing {
            deviceStatus = "Input capture unavailable"
            return
        }
        _ = coordinator.reset()
        cornerClicks.reset()
        monitoring = monitor.start(); deviceStatus = monitor.status; deviceCount = monitor.deviceCount
        if !monitoring && !mouseInput.hasCapturedButtons { mouseInput.stop() }
        if monitoring && notice == Self.disconnectedNotice { notice = nil }
    }
    /// Trackpads can return as new devices after sleep, so the old session
    /// receives nothing. Reopen them once the hardware has settled.
    /// A slide already under way is left alone; the restart waits for it.
    private func restartAfterWake() {
        guard !wakeRestartPending else { return }
        wakeRestartPending = true
        func attempt(after delay: Double) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                guard !self.systemAsleep else { self.wakeRestartPending = false; return }
                guard self.activeEdge == nil && !self.pointerExpected else { attempt(after: 1); return }
                self.wakeRestartPending = false
                if self.monitoring { self.stopMonitoring() }
                self.updateMonitoring()
            }
        }
        attempt(after: 2)
    }
    private func stopMonitoring() {
        monitoringPolicy.reset()
        cancelGestures(); monitor.stop(); _ = coordinator.reset()
        cornerClicks.reset()
        if !mouseInput.hasCapturedButtons { mouseInput.stop() }
        captureUnavailable = false
        monitoring = false; deviceCount = 0; deviceStatus = "Paused"
    }
    private func cancelGestures() {
        inputGeneration &+= 1
        _ = coordinator.cancelUntilLift()
        cornerClicks.cancelUntilLift()
        if activeEdge != nil { activeEdge = nil }
        if testContact != nil { testContact = nil }
        pointer.end(); pointerExpected = false
    }
    private var currentModifiers: Modifiers {
        let flags = NSEvent.modifierFlags
        return Modifiers(option: flags.contains(.option), shift: flags.contains(.shift), fn: flags.contains(.function))
    }
    private func receiveClick(modifiers: Modifiers) -> Bool {
        guard monitoring else { return false }
        var config = configuration
        if testing { config.enabled = true }
        if let action = cornerClicks.click(now: ProcessInfo.processInfo.systemUptime, configuration: config, modifiers: modifiers) {
            _ = coordinator.cancelUntilLift()
            pointer.end(); pointerExpected = false; activeEdge = nil
            if testing {
                recognisedCount += 1
                lastAction = "\(action.title) recognised — no action sent"
                return false
            }
            // Return from the event tap before posting a system action. The
            // accepted down and its matching up are both consumed by the tap.
            inputGeneration &+= 1
            let generation = inputGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, self.inputGeneration == generation, self.monitoring,
                      self.configuration.enabled, !self.testing else { return }
                self.sendShortcut(action)
            }
            return true
        }
        guard !testing, config.enabled, config.allows(modifiers) else { return false }
        return coordinator.pointerHoldRequested
    }
    private func sendShortcut(_ action: ShortcutAction) {
        recognisedCount += 1
        if controls.perform(action: action) {
            lastAction = "\(action.title) sent"
            controls.playHaptic(configuration.haptics)
        }
    }
    private func receive(_ contacts: [TrackpadContact], time: Double, device: Int) {
        guard monitoring else { return }
        let pointerAnchor = !testing && configuration.holdPointer && !pointerExpected ? CGEvent(source: nil)?.location : nil
        let now = ProcessInfo.processInfo.systemUptime
        if testing && (contacts.isEmpty || now - lastContactUpdate > 1.0 / 30.0) {
            let first = contacts.first
            testContact = first.flatMap { $0.x.isFinite && $0.y.isFinite ? Contact(id: $0.id, x: $0.x, y: $0.y) : nil }
            lastContactUpdate = now
        }
        var gestureConfiguration = configuration
        if testing { gestureConfiguration.enabled = true }
        let normalized = contacts.map { Contact(id: $0.id, x: $0.x, y: $0.y) }
        cornerClicks.process(device: device, contacts: normalized, time: time, receivedAt: now, configuration: gestureConfiguration)
        let events = coordinator.process(device: device, contacts: normalized,
            time: time, receivedAt: now, configuration: gestureConfiguration,
            modifiers: currentModifiers)
        if !testing {
            guard mouseInput.isActive, !mouseInput.hasForwardedButtons else {
                cancelGestures()
                if !mouseInput.isActive && !captureUnavailable { captureUnavailable = true }
                return
            }
            if coordinator.pointerHoldRequested && configuration.holdPointer {
                if pointerExpected {
                    guard pointer.isActive else {
                        let error = pointer.lastError
                        cancelGestures(); notice = error ?? "Pointer capture stopped. Lift your finger before trying again."
                        return
                    }
                } else {
                    guard pointer.begin(at: pointerAnchor) else {
                        let error = pointer.lastError
                        cancelGestures(); notice = error ?? "Pointer capture is unavailable. No control action was sent."
                        return
                    }
                    pointerExpected = true
                }
            } else {
                pointer.end(); pointerExpected = false
            }
        }
        if activeEdge != coordinator.activeEdge { activeEdge = coordinator.activeEdge }
        for event in events {
            switch event {
            case .began: break
            case .adjust(let control, let direction, let fine):
                recognisedCount += 1
                let description = "\(control.title) \(direction > 0 ? "up" : "down")"
                if testing { lastAction = "\(description) recognised — no action sent" }
                else if controls.adjust(control: control, direction: direction, fine: fine) {
                    lastAction = "\(description) sent\(fine ? " · fine step" : "")"
                    controls.playHaptic(configuration.haptics)
                }
            case .shortcut(let action):
                if testing { recognisedCount += 1; lastAction = "\(action.title) recognised — no action sent" }
                else { sendShortcut(action) }
            case .ended: break // Capture follows candidate ownership, including pre-activation touches.
            }
        }
    }
}
