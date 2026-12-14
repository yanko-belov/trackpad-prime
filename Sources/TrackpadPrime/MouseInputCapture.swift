import AppKit
import ApplicationServices
import TrackpadPrimeCore

/// A button/scroll tap, separate from PointerHold's earlier HID motion filter.
/// Only accepted shortcuts or edge controls consume events; no input is logged.
@MainActor
final class MouseInputCapture {
    var onMouseDown: ((Modifiers) -> Bool)?
    var shouldSuppressScroll: (() -> Bool)?
    var onFailure: ((String) -> Void)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var buttons = MouseButtonGate()
    private(set) var lastError: String?
    var isActive: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    var hasForwardedButtons: Bool { buttons.hasForwardedButtons }
    var hasCapturedButtons: Bool { buttons.hasCapturedButtons }

    func start() -> Bool {
        if isActive { return true }
        stop()
        guard AXIsProcessTrusted() else {
            lastError = "Allow Accessibility to capture shortcut clicks."
            return false
        }
        // The tap may be installed while an application already owns a drag.
        // Keep those button lifetimes forwarded until their matching ups.
        for number in 0..<32 {
            if let button = CGMouseButton(rawValue: UInt32(number)),
               CGEventSource.buttonState(.combinedSessionState, button: button) {
                _ = buttons.down(number, capture: false)
            }
        }
        let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                   .otherMouseDown, .otherMouseUp, .leftMouseDragged,
                                   .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                return MainActor.assumeIsolated {
                    let capture = Unmanaged<MouseInputCapture>.fromOpaque(context).takeUnretainedValue()
                    return capture.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            lastError = "macOS could not capture shortcut clicks. Check Accessibility, then choose Reconnect."
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            lastError = "macOS could not schedule click capture. Choose Reconnect."
            return false
        }
        self.tap = tap; self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard isActive else { stop(); lastError = "macOS did not enable click capture."; return false }
        lastError = nil
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; buttons.reset()
    }

    /// Forgets clicks whose release never reached the tap, such as one dropped
    /// while macOS had the tap disabled. A stale forwarded click cancels every
    /// edge gesture; a stale captured one would swallow the next real click.
    /// Hardware state sits upstream of this tap, so consumed clicks still count.
    func releaseStaleButtons() {
        for number in buttons.pressedButtons {
            guard let button = CGMouseButton(rawValue: UInt32(number)),
                  !CGEventSource.buttonState(.hidSystemState, button: button) else { continue }
            _ = buttons.up(number)
        }
    }

    func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // macOS disables a tap whose callback ran late. Re-arm it at once,
            // or every later click and edge gesture stays dead until Reconnect.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            let message = "macOS paused input capture for a moment. Lift your finger to continue."
            lastError = message
            onFailure?(message)
            return false
        }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if buttons.isPressed(button) { return buttons.captures(button) }
            let flags = event.flags
            let modifiers = Modifiers(option: flags.contains(.maskAlternate), shift: flags.contains(.maskShift), fn: flags.contains(.maskSecondaryFn))
            let capture = !buttons.hasForwardedButtons && (onMouseDown?(modifiers) ?? false)
            return buttons.down(button, capture: capture)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return buttons.up(button)
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            // A drag whose down predates capture already belongs to another
            // app. Preserve that decision until its physical release.
            if !buttons.isPressed(button) { _ = buttons.down(button, capture: false) }
            return buttons.captures(button)
        case .scrollWheel:
            return !buttons.hasForwardedButtons && (shouldSuppressScroll?() ?? false)
        default: return false
        }
    }

    deinit {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }
}
