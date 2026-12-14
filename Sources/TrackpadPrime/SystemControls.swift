import AppKit
import ApplicationServices
import Combine
import CoreAudio
import Darwin
import TrackpadPrimeCore

enum SystemCapabilityState: String, Codable {
    case available, unavailable, permissionRequired, unverified
}

struct SystemCapabilityStatus: Identifiable, Codable, Equatable {
    let id: String
    let title: String
    let state: SystemCapabilityState
    let detail: String
}

/// Local system controls. This type neither observes keys nor sends network requests.
@MainActor
final class SystemControls: ObservableObject {
    @Published private(set) var volume: Double?
    @Published private(set) var brightness: Double?
    // macOS has no supported public keyboard-backlight level API.
    let keyboardBrightness: Double? = nil
    @Published private(set) var isMuted = false
    @Published private(set) var accessibilityGranted = false
    @Published private(set) var lastError: String?
    @Published private(set) var capabilities: [SystemCapabilityStatus] = []
    @Published private(set) var canSetVolume = false
    @Published private(set) var canSetBrightness = false

    private let displays = DisplayBrightness()
    private var refreshPending = false
    private lazy var missionControlURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.exposelauncher")
    private lazy var launchpadURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.launchpad.launcher")

    init() {
        refresh()
    }

    func refresh() {
        // Poll permission even while the panel is closed so a grant takes
        // effect without relaunching. Publish only actual state transitions.
        let authorized = AXIsProcessTrusted()
        if authorized != accessibilityGranted { accessibilityGranted = authorized }
        let device = AudioOutput.defaultDevice
        let level = device.flatMap(AudioOutput.volume)
        let mute = device.flatMap(AudioOutput.muteState)
        let muteReadable = mute != nil
        let volumeWritable = level != nil && device.map(AudioOutput.canSetVolume) == true
        let displayLevel = displays.read()
        let brightnessWritable = displayLevel != nil && displays.canSet
        if volume != level { volume = level }
        if isMuted != (mute ?? false) { isMuted = mute ?? false }
        if canSetVolume != volumeWritable { canSetVolume = volumeWritable }
        if brightness != displayLevel { brightness = displayLevel }
        if canSetBrightness != brightnessWritable { canSetBrightness = brightnessWritable }
        let eventState: SystemCapabilityState = accessibilityGranted && CGPreflightPostEventAccess() ? .available : .permissionRequired
        let statuses: [SystemCapabilityStatus] = [
            .init(id: "eventPosting", title: "System shortcuts", state: eventState,
                  detail: eventState == .available ? "macOS allows synthetic control events; delivery has no confirmation API." : "Allow Accessibility before using gestures or media shortcuts."),
            .init(id: "volumeReading", title: "Volume reading", state: volume != nil ? .available : .unavailable,
                  detail: volume != nil ? "Reads the current output through CoreAudio." : "The selected output does not expose a software volume level."),
            .init(id: "volumeSetting", title: "Volume slider", state: canSetVolume ? .available : .unavailable,
                  detail: canSetVolume ? "The selected output reports writable volume controls." : "The selected output does not offer a readable, writable software volume control."),
            .init(id: "muteReading", title: "Mute reading", state: muteReadable ? .available : .unavailable,
                  detail: muteReadable ? "Reads the output's mute state." : "The selected output does not report its mute state."),
            .init(id: "brightnessReading", title: "Display brightness", state: brightness != nil ? .available : .unavailable, detail: displays.readStatus),
            .init(id: "brightnessSetting", title: "Brightness slider", state: canSetBrightness ? .unverified : .unavailable,
                  detail: canSetBrightness ? "Brightness is readable and the setter is present. A write is checked only when you use the slider." : "No compatible brightness slider is available for this display."),
            .init(id: "keyboardBrightness", title: "Keyboard backlight", state: .unverified,
                  detail: "Sends macOS backlight keys. No supported level-reading or hardware-capability API is available."),
            .init(id: "mediaKeys", title: "Media keys", state: eventState == .available ? .unverified : .permissionRequired,
                  detail: "Play, pause, and track commands depend on the active media app. macOS does not confirm delivery."),
            .init(id: "haptics", title: "Haptic feedback", state: .unverified,
                  detail: "Uses AppKit feedback patterns. Hardware and system preferences determine whether feedback is produced."),
            .init(id: "missionControl", title: "Mission Control", state: missionControlURL != nil ? .available : .unavailable,
                  detail: missionControlURL != nil ? "The system Mission Control application is installed." : "The system Mission Control application was not found."),
            .init(id: "launchpad", title: "Applications shortcut", state: launchpadURL != nil ? .available : .unavailable,
                  detail: launchpadURL != nil ? "The system Launchpad application is installed." : "This macOS version does not provide the Launchpad application.")
        ]
        if capabilities != statuses { capabilities = statuses }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    /// True means both event objects were submitted, not that macOS or the
    /// target device acknowledged a physical level change.
    @discardableResult
    func adjust(control: ControlKind, direction: Int, fine: Bool) -> Bool {
        guard direction != 0 else { return false }
        guard canPostEvents() else { return false }
        let key: Int
        switch control {
        case .volume: key = direction > 0 ? 0 : 1
        case .brightness: key = direction > 0 ? 2 : 3
        case .keyboardLight: key = direction > 0 ? 21 : 22
        }
        // NX_KEYTYPE_* media events go through macOS itself, including its HUD.
        // Shift-Option is the system's quarter-step adjustment modifier.
        guard postMediaKey(key, modifiers: fine ? [.shift, .option] : []) else { return false }
        refreshAfterSystemAction()
        return true
    }

    @discardableResult
    func perform(action: ShortcutAction) -> Bool {
        guard action != .none, canPostEvents() else { return false }
        let submitted: Bool
        switch action {
        case .none: return false
        case .mute: submitted = postMediaKey(7)
        case .playPause: submitted = postMediaKey(16)
        case .nextTrack: submitted = postMediaKey(17)
        case .previousTrack: submitted = postMediaKey(18)
        case .missionControl:
            submitted = openSystemApplication(url: missionControlURL, name: "Mission Control")
        case .showDesktop:
            submitted = postKey(103, flags: .maskSecondaryFn) // F11; respects system shortcut settings.
        case .launchpad:
            submitted = openSystemApplication(url: launchpadURL, name: "Launchpad")
        case .lockScreen:
            submitted = postKey(12, flags: [.maskControl, .maskCommand]) // Control-Command-Q
        case .screenshot:
            submitted = postKey(23, flags: [.maskShift, .maskCommand]) // Shift-Command-5 opens Screenshot.
        }
        if submitted { refreshAfterSystemAction() }
        return submitted
    }

    func setVolume(_ value: Double) {
        guard value.isFinite else { lastError = "Volume must be a finite value."; return }
        guard let device = AudioOutput.defaultDevice else { lastError = "No audio output is available."; return }
        lastError = AudioOutput.setVolume(min(max(value, 0), 1), device: device)
            ? nil : "The selected audio output does not offer a software volume control."
        refresh()
    }

    func setBrightness(_ value: Double) {
        guard value.isFinite else { lastError = "Brightness must be a finite value."; return }
        lastError = displays.set(min(max(value, 0), 1))
            ? nil : "This display does not offer a compatible brightness control."
        refresh()
    }

    func dismissError() { lastError = nil }

    func playHaptic(_ strength: HapticStrength) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch strength {
        case .off: return
        case .light: pattern = .alignment
        case .medium: pattern = .levelChange
        case .strong: pattern = .generic
        }
        // Public AppKit offers patterns, not arbitrary hardware intensity.
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    private func canPostEvents() -> Bool {
        accessibilityGranted = AXIsProcessTrusted()
        guard accessibilityGranted && CGPreflightPostEventAccess() else {
            lastError = "Allow Trackpad Prime in Accessibility to use trackpad shortcuts."
            return false
        }
        lastError = nil
        return true
    }

    private func postMediaKey(_ key: Int, modifiers: NSEvent.ModifierFlags = []) -> Bool {
        // The layout is defined by IOKit/hidsystem/IOLLEvent.h:
        // subtype 8 = auxiliary controls; key type in high word; state in byte 1.
        var events: [CGEvent] = []
        for state in [0xA, 0xB] {
            let flags = NSEvent.ModifierFlags(rawValue: UInt(state << 8)).union(modifiers)
            guard let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: (key << 16) | (state << 8),
                data2: -1
            )?.cgEvent else {
                lastError = "macOS could not create the requested media-key event."
                return false
            }
            events.append(event)
        }
        // Construct both before posting, so allocation failure cannot leave a
        // synthetic key pressed without a corresponding release.
        events.forEach { $0.post(tap: .cghidEventTap) }
        return true
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags) -> Bool {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else {
            lastError = "macOS could not create the requested shortcut event."
            return false
        }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func openSystemApplication(url: URL?, name: String) -> Bool {
        guard let url else {
            lastError = "\(name) is not available on this version of macOS."
            return false
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { [weak self] _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { self?.lastError = "macOS could not open \(name)." }
        }
        return true
    }

    private func refreshAfterSystemAction() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.refreshPending = false
            self?.refresh()
        }
    }
}

private enum AudioOutput {
    static var defaultDevice: AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static func volume(_ device: AudioDeviceID) -> Double? {
        if let main = readFloat(device, element: kAudioObjectPropertyElementMain) {
            return Double(main)
        }
        return channels(device).compactMap { readFloat(device, element: $0) }.max().map(Double.init)
    }

    static func muteState(_ device: AudioDeviceID) -> Bool? {
        if let main = readMute(device, element: kAudioObjectPropertyElementMain) { return main }
        let states = channels(device).compactMap { readMute(device, element: $0) }
        return states.isEmpty ? nil : states.allSatisfy { $0 }
    }

    static func canSetVolume(_ device: AudioDeviceID) -> Bool {
        if isSettable(device, selector: kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain) { return true }
        let readable = channels(device).filter { readFloat(device, element: $0) != nil }
        return !readable.isEmpty && readable.allSatisfy {
            isSettable(device, selector: kAudioDevicePropertyVolumeScalar, element: $0)
        }
    }

    static func setVolume(_ value: Double, device: AudioDeviceID) -> Bool {
        if writeFloat(Float32(value), device: device, element: kAudioObjectPropertyElementMain) {
            return value == 0 || unmute(device, element: kAudioObjectPropertyElementMain)
        }
        let elements = channels(device)
        let existing = elements.compactMap { element -> (AudioObjectPropertyElement, Float32)? in
            readFloat(device, element: element).map { (element, $0) }
        }
        let peak = existing.map(\.1).max() ?? 0
        guard !existing.isEmpty, existing.allSatisfy({
            isSettable(device, selector: kAudioDevicePropertyVolumeScalar, element: $0.0)
        }) else { return false }
        var wrote = false
        var succeeded = true
        for (element, current) in existing {
            // Preserve a user's channel balance when no main control exists.
            let adjusted = peak > 0 ? Float32(value) * current / peak : Float32(value)
            if writeFloat(adjusted, device: device, element: element) {
                wrote = true
                if value > 0 { succeeded = unmute(device, element: element) && succeeded }
            } else { succeeded = false }
        }
        if wrote && value > 0 { succeeded = unmute(device, element: kAudioObjectPropertyElementMain) && succeeded }
        return wrote && succeeded
    }

    private static func address(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    private static func channels(_ device: AudioDeviceID) -> [AudioObjectPropertyElement] {
        var property = address(kAudioDevicePropertyPreferredChannelsForStereo, kAudioObjectPropertyElementMain)
        var channels: [UInt32] = [1, 2]
        var size = UInt32(MemoryLayout<UInt32>.size * 2)
        let result = channels.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(device, &property, 0, nil, &size, $0.baseAddress!)
        }
        guard result == noErr, size == UInt32(MemoryLayout<UInt32>.size * 2),
              channels.allSatisfy({ $0 > 0 && $0 < 1024 }) else { return [1, 2] }
        return Array(Set(channels)).sorted()
    }

    private static func readFloat(_ device: AudioDeviceID, element: AudioObjectPropertyElement) -> Float32? {
        var property = address(kAudioDevicePropertyVolumeScalar, element)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectHasProperty(device, &property),
              AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr,
              size == UInt32(MemoryLayout<Float32>.size),
              value.isFinite, (0...1).contains(value) else { return nil }
        return value
    }

    private static func isSettable(_ device: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Bool {
        var property = address(selector, element)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(device, &property) &&
            AudioObjectIsPropertySettable(device, &property, &settable) == noErr && settable.boolValue
    }

    private static func writeFloat(_ value: Float32, device: AudioDeviceID, element: AudioObjectPropertyElement) -> Bool {
        var property = address(kAudioDevicePropertyVolumeScalar, element)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &property),
              AudioObjectIsPropertySettable(device, &property, &settable) == noErr, settable.boolValue else { return false }
        var value = value
        return AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    private static func readMute(_ device: AudioDeviceID, element: AudioObjectPropertyElement) -> Bool? {
        var property = address(kAudioDevicePropertyMute, element)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(device, &property),
              AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr,
              size == UInt32(MemoryLayout<UInt32>.size) else { return nil }
        return value != 0
    }

    private static func unmute(_ device: AudioDeviceID, element: AudioObjectPropertyElement) -> Bool {
        var property = address(kAudioDevicePropertyMute, element)
        guard AudioObjectHasProperty(device, &property) else { return true }
        if readMute(device, element: element) == false { return true }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &property, &settable) == noErr, settable.boolValue else { return false }
        var value: UInt32 = 0
        return AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}

/// DisplayServices is an optional macOS private framework. Missing symbols,
/// unsupported displays, and failed reads produce nil, never a simulated level.
private final class DisplayBrightness {
    private typealias GetBrightness = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (UInt32, Float) -> Int32
    private let handle: UnsafeMutableRawPointer?
    private let getter: GetBrightness?
    private let setter: SetBrightness?
    private(set) var readStatus = "Display brightness has not been checked."
    var canSet: Bool { setter != nil }

    init() {
        let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL)
        handle = library
        getter = library.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetBrightness.self) }
        setter = library.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetBrightness.self) }
    }

    deinit {
        if let handle { dlclose(handle) }
    }

    func read() -> Double? {
        guard let getter else { readStatus = "The macOS brightness-reading interface is unavailable."; return nil }
        guard let display = controlledDisplay() else { readStatus = "No online display was found."; return nil }
        var level: Float = 0
        let result = getter(display, &level)
        guard result == 0 else { readStatus = "This display does not expose a compatible brightness level (status \(result))."; return nil }
        guard level.isFinite, (0...1).contains(level) else { readStatus = "macOS returned an invalid display brightness level."; return nil }
        readStatus = "Reads the display's hardware brightness through the optional macOS DisplayServices interface."
        return Double(level)
    }

    func set(_ value: Double) -> Bool {
        guard let display = controlledDisplay(), let setter else { return false }
        return setter(display, Float(value)) == 0
    }

    private func controlledDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displayIDs, &count) == .success else { return nil }
        // The built-in display is what standard brightness keys normally target.
        return displayIDs.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }
}

/// Holds pointer motion at the HID boundary, before WindowServer applies it.
/// No session-tap fallback, cursor disassociation, keyboard tap, or event log is
/// used. A denied HID tap fails visibly instead of claiming the cursor is held.
/// Begin/end run on the main thread; a separate watchdog releases the owned tap
/// even when the main run loop stalls. All release paths are idempotent.
final class PointerHold {
    struct Failure: Error {
        let message: String
    }

    /// The injected lease and scheduler let lifecycle tests exercise every
    /// failure/release path without creating a real tap or moving the pointer.
    struct Lease {
        let isEnabled: () -> Bool
        let release: () -> Void
    }
    struct Dependencies {
        let hasAccessibility: () -> Bool
        let acquire: (CGPoint?, @escaping (String) -> Void) -> Result<Lease, Failure>
        let scheduleTimeout: (TimeInterval, @escaping () -> Void) -> (() -> Void)

        static var live: Dependencies {
            Dependencies(
                hasAccessibility: { AXIsProcessTrusted() },
                acquire: { anchor, failure in PointerHoldTap.acquire(at: anchor, failure: failure) },
                scheduleTimeout: { interval, action in
                    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInitiated))
                    timer.schedule(deadline: .now() + interval, leeway: .nanoseconds(0))
                    timer.setEventHandler(handler: action)
                    timer.resume()
                    return { timer.setEventHandler {}; timer.cancel() }
                }
            )
        }
    }

    private let dependencies: Dependencies
    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var lease: Lease?
    private var cancelTimeout: (() -> Void)?
    private var error: String?

    init(dependencies: Dependencies = .live) {
        self.dependencies = dependencies
    }

    var lastError: String? {
        lock.lock()
        defer { lock.unlock() }
        return error
    }

    var isActive: Bool {
        lock.lock()
        let current = lease
        lock.unlock()
        return current?.isEnabled() ?? false
    }

    /// An optional anchor uses Quartz global display coordinates. It restores
    /// a captured initial location only after successful suppression, avoiding
    /// a visible tail of movement if recognition already consumed a frame.
    @discardableResult
    func begin(at anchor: CGPoint? = nil) -> Bool {
        precondition(Thread.isMainThread)
        guard !isActive else { return true } // Repeated begin never extends the deadline.
        release()
        guard anchor.map({ $0.x.isFinite && $0.y.isFinite }) ?? true else {
            setError("Pointer hold received an invalid cursor position.")
            return false
        }
        guard dependencies.hasAccessibility() else {
            setError("Pointer hold requires Accessibility permission.")
            return false
        }
        lock.lock()
        generation &+= 1
        let token = generation
        error = nil
        lock.unlock()

        let result = dependencies.acquire(anchor) { [weak self] message in
            self?.release(ifGeneration: token, error: message)
        }
        let acquired: Lease
        switch result {
        case .failure(let failure):
            release(ifGeneration: token, error: failure.message)
            return false
        case .success(let value): acquired = value
        }
        guard acquired.isEnabled() else {
            acquired.release()
            release(ifGeneration: token, error: "macOS did not enable pointer hold. Pointer movement remains available.")
            return false
        }
        lock.lock()
        guard generation == token else {
            lock.unlock()
            acquired.release()
            return false
        }
        lease = acquired
        lock.unlock()

        let cancel = dependencies.scheduleTimeout(12) { [weak self] in
            self?.release(ifGeneration: token,
                          error: "Pointer hold reached its safety timeout. Lift every finger to start another gesture.")
        }
        lock.lock()
        let stillCurrent = generation == token && lease != nil
        if stillCurrent { cancelTimeout = cancel }
        lock.unlock()
        guard stillCurrent else { cancel(); return false }
        guard isActive else {
            release(ifGeneration: token, error: "macOS disabled pointer hold during setup. Pointer movement remains available.")
            return false
        }
        return true
    }

    func end() {
        precondition(Thread.isMainThread)
        release()
    }

    private func setError(_ message: String) {
        lock.lock()
        error = message
        lock.unlock()
    }

    private func release(ifGeneration expected: UInt64? = nil, error message: String? = nil) {
        lock.lock()
        if let expected, generation != expected { lock.unlock(); return }
        generation &+= 1
        let previousLease = lease
        let cancel = cancelTimeout
        lease = nil
        cancelTimeout = nil
        if let message { error = message }
        lock.unlock()
        cancel?()
        previousLease?.release()
    }

    deinit { release() }
}

/// Owns the system objects separately from the lifecycle controller. Core
/// Graphics and CFRunLoop invalidation are safe from the watchdog queue; the
/// callback context remains retained until the main run loop has passed any
/// already-running callback. No global mouse/cursor association is changed.
private final class PointerHoldTap {
    private final class CallbackContext {
        let failure: (String) -> Void
        let anchor: CGPoint?
        init(failure: @escaping (String) -> Void, anchor: CGPoint?) { self.failure = failure; self.anchor = anchor }
    }
    private let lock = NSLock()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let context: CallbackContext

    private init(context: CallbackContext) { self.context = context }

    static func acquire(at anchor: CGPoint?, failure: @escaping (String) -> Void) -> Result<PointerHold.Lease, PointerHold.Failure> {
        let context = CallbackContext(failure: failure, anchor: anchor ?? CGEvent(source: nil)?.location)
        let resource = PointerHoldTap(context: context)
        let movementTypes: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = movementTypes.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, contextPointer in
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let contextPointer {
                        let context = Unmanaged<CallbackContext>.fromOpaque(contextPointer).takeUnretainedValue()
                        context.failure("macOS released pointer hold. Lift every finger to start another gesture.")
                    }
                    return Unmanaged.passUnretained(event)
                }
                // Intercept only movement, before HID events enter WindowServer.
                // Dropping the event hides it from apps, but on hardware the cursor
                // still moved once the finger left the edge strip. Pin it back.
                if let contextPointer,
                   let anchor = Unmanaged<CallbackContext>.fromOpaque(contextPointer).takeUnretainedValue().anchor,
                   event.location != anchor {
                    CGWarpMouseCursorPosition(anchor)
                }
                return nil
            },
            userInfo: Unmanaged.passUnretained(context).toOpaque()
        ) else {
            return .failure(.init(message: "macOS denied pointer hold at the HID level. This gesture was cancelled before sending any control action."))
        }
        resource.tap = tap
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            resource.release()
            return .failure(.init(message: "macOS could not schedule pointer hold. Pointer movement remains available."))
        }
        resource.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard resource.isEnabled else {
            resource.release()
            return .failure(.init(message: "macOS did not enable pointer hold. Pointer movement remains available."))
        }
        if let anchor {
            let result = CGWarpMouseCursorPosition(anchor)
            guard result == .success else {
                resource.release()
                return .failure(.init(message: "macOS could not restore the gesture's initial cursor position (status \(result.rawValue))."))
            }
        }
        return .success(PointerHold.Lease(isEnabled: { resource.isEnabled }, release: { resource.release() }))
    }

    private var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
    }

    private func release() {
        lock.lock()
        let previousTap = tap
        let previousSource = source
        tap = nil
        source = nil
        lock.unlock()
        if let previousTap {
            CGEvent.tapEnable(tap: previousTap, enable: false)
            CFMachPortInvalidate(previousTap)
        }
        if let previousSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), previousSource, .commonModes)
            CFRunLoopSourceInvalidate(previousSource)
        }
        if previousTap != nil {
            let retainedContext = context
            DispatchQueue.main.async { withExtendedLifetime(retainedContext) {} }
        }
    }

    deinit { release() }
}
