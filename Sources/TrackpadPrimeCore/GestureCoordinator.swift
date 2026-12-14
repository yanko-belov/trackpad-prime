import Foundation

/// Arbitrates multiple trackpads and keeps pointer release independent of hardware callbacks.
public struct GestureCoordinator {
    public private(set) var activeDevice: Int?
    public private(set) var activeEdge: Edge?
    /// The first eligible touch owns capture, even before a control activates.
    public private(set) var holdingDevice: Int?
    public var pointerHoldRequested: Bool { holdingDevice != nil }
    private var recognizers: [Int: GestureRecognizer] = [:]
    private var touchingDevices: Set<Int> = []
    private var lastHeldFrameAt: Double?
    private var previousConfiguration: Configuration?

    public init() {}

    public mutating func process(device: Int, contacts: [Contact], time: Double, receivedAt: Double,
                                 configuration: Configuration, modifiers: Modifiers = Modifiers()) -> [GestureEvent] {
        var config = configuration
        config.sanitize()
        var events: [GestureEvent] = []
        if let previousConfiguration, previousConfiguration != config {
            events += cancelUntilLift()
        }
        previousConfiguration = config
        if contacts.isEmpty { touchingDevices.remove(device) }
        else { touchingDevices.insert(device) }

        guard receivedAt.isFinite, receivedAt >= 0 else {
            if holdingDevice == device { events += cancelUntilLift() }
            var recognizer = recognizers[device] ?? GestureRecognizer()
            _ = recognizer.cancelUntilLift()
            recognizers[device] = recognizer
            return events
        }

        var recognizer = recognizers[device] ?? GestureRecognizer()
        if let holdingDevice, holdingDevice != device {
            // Candidate capture owns the device from the first frame. A touch
            // on another trackpad must lift before it can take over.
            _ = recognizer.cancelUntilLift()
            if contacts.isEmpty {
                _ = recognizer.process(contacts: [], time: time, configuration: config, modifiers: modifiers)
            }
            recognizers[device] = recognizer
            return events
        }

        if holdingDevice == device, let lastHeldFrameAt, receivedAt < lastHeldFrameAt {
            events += cancelUntilLift()
            if contacts.isEmpty {
                _ = recognizers[device]?.process(contacts: [], time: time, configuration: config, modifiers: modifiers)
            }
            return events
        }

        let recognized = recognizer.process(contacts: contacts, time: time, configuration: config, modifiers: modifiers)
        recognizers[device] = recognizer
        if recognizer.pointerHoldRequested, holdingDevice == nil {
            holdingDevice = device
            for other in Array(recognizers.keys) where other != device {
                if touchingDevices.contains(other) { _ = recognizers[other]?.cancelUntilLift() }
                else { _ = recognizers[other]?.reset() }
            }
        }
        for event in recognized {
            switch event {
            case .began(let edge):
                guard holdingDevice == device else { continue }
                activeDevice = device
                activeEdge = edge
                events.append(event)
            case .adjust:
                if activeDevice == device { events.append(event) }
            case .shortcut:
                if holdingDevice == nil || holdingDevice == device { events.append(event) }
            case .ended:
                // Release once below, including candidates that never began.
                break
            }
        }
        if holdingDevice == device {
            if recognizer.pointerHoldRequested { lastHeldFrameAt = receivedAt }
            else {
                holdingDevice = nil
                activeDevice = nil
                activeEdge = nil
                lastHeldFrameAt = nil
                events.append(.ended)
            }
        }
        return events
    }

    /// Candidate touches also expire. Other devices cannot keep a hold alive.
    public mutating func tick(now: Double, timeout: Double = 0.6) -> [GestureEvent] {
        guard holdingDevice != nil, let lastHeldFrameAt else { return [] }
        guard now.isFinite, timeout.isFinite, timeout > 0,
              now >= lastHeldFrameAt, now - lastHeldFrameAt < timeout else {
            return cancelUntilLift()
        }
        return []
    }

    public mutating func cancelUntilLift() -> [GestureEvent] {
        let wasHolding = holdingDevice != nil
        for device in Array(recognizers.keys) {
            if touchingDevices.contains(device) { _ = recognizers[device]?.cancelUntilLift() }
            else { _ = recognizers[device]?.reset() }
        }
        activeDevice = nil
        activeEdge = nil
        holdingDevice = nil
        lastHeldFrameAt = nil
        return wasHolding ? [.ended] : []
    }

    /// Use when beginning a new hardware monitoring session.
    public mutating func reset() -> [GestureEvent] {
        let events = cancelUntilLift()
        recognizers.removeAll()
        touchingDevices.removeAll()
        previousConfiguration = nil
        return events
    }
}
