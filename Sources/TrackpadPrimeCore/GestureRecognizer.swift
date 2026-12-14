import Foundation

public struct Contact: Equatable, Sendable {
    public let id: Int
    public let x: Double
    public let y: Double
    public init(id: Int, x: Double, y: Double) { self.id = id; self.x = x; self.y = y }
}
public struct Modifiers: Sendable {
    public var option: Bool
    public var shift: Bool
    public var fn: Bool
    public init(option: Bool = false, shift: Bool = false, fn: Bool = false) { self.option = option; self.shift = shift; self.fn = fn }
}
public enum GestureEvent: Equatable, Sendable {
    case began(Edge)
    case adjust(ControlKind, direction: Int, fine: Bool)
    case shortcut(ShortcutAction)
    /// Also used by GestureCoordinator when an unactivated pointer hold ends.
    case ended
}

/// A deterministic, device-independent recognizer. Touch frames never leave memory.
/// A gesture must BEGIN at an edge; ordinary center-to-edge movement cannot activate it.
public struct GestureRecognizer {
    private struct Session {
        var first: Contact
        var last: Contact
        var started: Double
        var configuration: Configuration
        var edge: Edge?
        var active = false
        var travelled = 0.0
        var remainder = 0.0
    }
    private var session: Session?
    private var blockedUntilLift = false
    private var lastTap: (time: Double, configuration: Configuration)?
    private var previousFrameTime: Double?
    public init() {}

    /// Capture an eligible edge touch before movement can move the system cursor.
    /// The caller decides whether the user's pointer-hold preference is enabled.
    public var pointerHoldRequested: Bool {
        guard let session, let edge = session.edge else { return false }
        return session.configuration.isEnabled(edge)
    }

    public mutating func reset() -> [GestureEvent] {
        let wasActive = session?.active == true
        session = nil; blockedUntilLift = false; lastTap = nil; previousFrameTime = nil
        return wasActive ? [.ended] : []
    }

    /// Release any active control and require a physical lift before another gesture.
    public mutating func cancelUntilLift() -> [GestureEvent] {
        let events = reset()
        blockedUntilLift = true
        return events
    }

    public mutating func process(contacts: [Contact], time: Double, configuration config: Configuration, modifiers: Modifiers = Modifiers()) -> [GestureEvent] {
        var config = config
        config.sanitize()
        guard time.isFinite, time >= 0, previousFrameTime.map({ time >= $0 }) ?? true else {
            let events = reset()
            blockedUntilLift = !contacts.isEmpty
            return events
        }
        previousFrameTime = time
        if let session, session.configuration != config {
            let events = reset()
            blockedUntilLift = !contacts.isEmpty
            return events
        }
        let modifierAllowed = config.requiredModifier == .none || (config.requiredModifier == .option && modifiers.option) || (config.requiredModifier == .fn && modifiers.fn)
        guard config.enabled && modifierAllowed else {
            let events = reset()
            blockedUntilLift = !contacts.isEmpty
            return events
        }
        if contacts.isEmpty {
            defer { session = nil; blockedUntilLift = false }
            guard let s = session else { return [] }
            if s.active { lastTap = nil; return [.ended] }
            guard !blockedUntilLift, time >= s.started, time - s.started <= 0.25, s.travelled < 0.025 else { lastTap = nil; return [] }
            // Corners use a physical click, handled separately so the click can
            // be consumed before it reaches another app. Retain the opt-in tap
            // gesture only in the middle of the bottom edge.
            let cornerWidth = max(0.10, config.edgeWidth)
            guard config.bottomDoubleTap, s.edge == .bottom,
                  s.first.x > cornerWidth, s.first.x < 1 - cornerWidth else { lastTap = nil; return [] }
            if let previous = lastTap, previous.configuration == config,
               time >= previous.time, time - previous.time <= 0.36 {
                lastTap = nil
                return [.shortcut(.playPause)]
            }
            lastTap = (time, config)
            return []
        }
        guard contacts.count == 1, let contact = contacts.first,
              contact.x.isFinite, contact.y.isFinite, (0...1).contains(contact.x), (0...1).contains(contact.y) else {
            let events = session?.active == true ? [GestureEvent.ended] : []
            session = nil; lastTap = nil; blockedUntilLift = true
            return events
        }
        guard !blockedUntilLift else { return [] }
        guard var s = session else {
            let edge = edgeAt(contact, width: config.edgeWidth)
            let allowed = edge != .left && edge != .right || contact.y <= config.activeArea
            session = Session(first: contact, last: contact, started: time, configuration: config,
                              edge: allowed ? edge : nil)
            return []
        }
        guard s.first.id == contact.id, time >= s.started else {
            let events = reset(); blockedUntilLift = true; return events
        }
        s.travelled = max(s.travelled, hypot(contact.x - s.first.x, contact.y - s.first.y))
        defer { session = s }
        guard let edge = s.edge, config.isEnabled(edge) else { s.last = contact; return [] }
        let vertical = edge == .left || edge == .right
        let along = vertical ? contact.y - s.first.y : contact.x - s.first.x
        let cross = vertical ? contact.x - s.first.x : contact.y - s.first.y
        if !s.active {
            // A mostly perpendicular move belongs to normal pointer navigation.
            if abs(cross) > 0.045 && abs(cross) > abs(along) {
                s.edge = nil; s.last = contact; return []
            }
            let threshold = edge == .bottom ? 0.12 : 0.025
            guard abs(along) >= threshold, abs(along) >= abs(cross) * 1.25 else { s.last = contact; return [] }
            s.active = true; lastTap = nil
            s.remainder = along
            s.last = contact
            if edge == .bottom {
                return [.began(edge), .shortcut(along > 0 ? .nextTrack : .previousTrack)]
            }
            return [.began(edge)] + steps(session: &s, config: config, modifiers: modifiers)
        }
        let delta = vertical ? contact.y - s.last.y : contact.x - s.last.x
        s.last = contact
        if edge == .bottom { return [] } // One track per deliberate swipe.
        s.remainder += delta
        return steps(session: &s, config: config, modifiers: modifiers)
    }

    private func steps(session: inout Session, config: Configuration, modifiers: Modifiers) -> [GestureEvent] {
        guard let edge = session.edge, let control = config.control(for: edge) else { return [] }
        let sensitivity = config.sensitivity.isFinite ? max(0.5, min(2, config.sensitivity)) : 1
        let step = 0.035 / sensitivity
        let count = min(8, Int(abs(session.remainder) / step))
        guard count > 0 else { return [] }
        let direction = session.remainder > 0 ? 1 : -1
        // Discard whole steps above the per-frame limit. They must not play back
        // later while the finger is stationary or moving in the other direction.
        session.remainder = session.remainder.truncatingRemainder(dividingBy: step)
        return Array(repeating: .adjust(control, direction: direction, fine: config.preciseSliding || (modifiers.shift && modifiers.option)), count: count)
    }
    private func edgeAt(_ contact: Contact, width: Double) -> Edge? {
        let candidates: [(Edge, Double)] = [(.left, contact.x), (.right, 1-contact.x), (.bottom, contact.y), (.top, 1-contact.y)]
        guard let nearest = candidates.min(by: { $0.1 < $1.1 }), nearest.1 <= width else { return nil }
        return nearest.0
    }
}
