import Foundation

/// Matches physical click-down events to a fresh, stationary corner contact.
/// The caller owns click-down/up suppression; raw touch frames never emit actions.
public struct CornerClickRecognizer {
    private struct Candidate {
        let device: Int
        let first: Contact
        let corner: Corner
        var receivedAt: Double
    }

    private var candidate: Candidate?
    private var touchingDevices: Set<Int> = []
    private var blockedUntilLift = false
    private var previousFrameTimes: [Int: Double] = [:]
    private var previousHostTime: Double?
    private var previousConfiguration: Configuration?

    public init() {}

    /// Track contacts even when the required modifier is not currently pressed.
    /// `receivedAt` and `click(now:)` must use the same monotonic host clock.
    public mutating func process(device: Int, contacts: [Contact], time: Double,
                                 receivedAt: Double, configuration: Configuration) {
        let config = prepare(configuration)
        guard validTime(time), validTime(receivedAt),
              previousFrameTimes[device].map({ time >= $0 }) ?? true,
              previousHostTime.map({ receivedAt >= $0 }) ?? true else {
            // An invalid frame, including an invalid empty frame, is not proof
            // of a physical lift. A subsequent valid empty frame must rearm it.
            touchingDevices.insert(device)
            invalidateClocks()
            return
        }
        previousFrameTimes[device] = time
        previousHostTime = receivedAt

        if contacts.isEmpty {
            touchingDevices.remove(device)
            if candidate?.device == device { candidate = nil }
            if touchingDevices.isEmpty { blockedUntilLift = false }
            return
        }
        touchingDevices.insert(device)
        guard contacts.count == 1, let contact = contacts.first,
              contact.x.isFinite, contact.y.isFinite,
              (0...1).contains(contact.x), (0...1).contains(contact.y),
              touchingDevices.count == 1 else {
            cancelUntilLift()
            return
        }
        guard !blockedUntilLift else { return }
        guard config.enabled, config.cornersEnabled,
              let corner = corner(at: contact, width: max(0.10, config.edgeWidth)),
              config.action(for: corner) != .none else {
            cancelUntilLift()
            return
        }

        if var candidate {
            guard candidate.device == device, candidate.first.id == contact.id,
                  candidate.corner == corner,
                  hypot(contact.x - candidate.first.x, contact.y - candidate.first.y) < 0.025 else {
                cancelUntilLift()
                return
            }
            candidate.receivedAt = receivedAt
            self.candidate = candidate
        } else {
            candidate = Candidate(device: device, first: contact, corner: corner, receivedAt: receivedAt)
        }
    }

    /// Returns an action only for a matching physical click. A successful click
    /// cannot repeat until every tracked contact has physically lifted.
    public mutating func click(now: Double, configuration: Configuration,
                               modifiers: Modifiers = Modifiers()) -> ShortcutAction? {
        let config = prepare(configuration)
        guard validTime(now), previousHostTime.map({ now >= $0 }) ?? true else {
            invalidateClocks()
            return nil
        }
        previousHostTime = now
        guard config.enabled, config.cornersEnabled else {
            cancelUntilLift()
            return nil
        }
        guard !blockedUntilLift, let candidate,
              touchingDevices == [candidate.device] else { return nil }
        guard now >= candidate.receivedAt, now - candidate.receivedAt <= 0.25 else {
            cancelUntilLift()
            return nil
        }
        let modifierAllowed = config.requiredModifier == .none
            || (config.requiredModifier == .option && modifiers.option)
            || (config.requiredModifier == .fn && modifiers.fn)
        guard modifierAllowed else { return nil }
        let action = config.action(for: candidate.corner)
        guard action != .none else { return nil }
        cancelUntilLift()
        return action
    }

    /// Cancel held contacts without swallowing the next touch when already idle.
    public mutating func cancelUntilLift() {
        candidate = nil
        blockedUntilLift = !touchingDevices.isEmpty
    }

    /// Begin a new monitoring session, including new device/host clock origins.
    public mutating func reset() { self = Self() }

    private mutating func prepare(_ configuration: Configuration) -> Configuration {
        var config = configuration
        config.sanitize()
        if let previousConfiguration, previousConfiguration != config { cancelUntilLift() }
        previousConfiguration = config
        return config
    }

    private mutating func invalidateClocks() {
        cancelUntilLift()
        // A restarted clock may establish its new origin only while the touch
        // remains blocked; a valid physical lift is still required to rearm.
        previousFrameTimes.removeAll()
        previousHostTime = nil
    }

    private func validTime(_ time: Double) -> Bool { time.isFinite && time >= 0 }

    private func corner(at contact: Contact, width: Double) -> Corner? {
        if contact.x <= width {
            if contact.y <= width { return .bottomLeft }
            if contact.y >= 1 - width { return .topLeft }
        }
        if contact.x >= 1 - width {
            if contact.y <= width { return .bottomRight }
            if contact.y >= 1 - width { return .topRight }
        }
        return nil
    }
}
