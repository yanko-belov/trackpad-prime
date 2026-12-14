/// Keeps a captured click paired even if its key, touch, or app setting changes
/// between mouse-down and mouse-up. A click already delivered to an app stays
/// delivered for its whole lifetime.
public struct MouseButtonGate {
    private var buttons: [Int: Bool] = [:]
    public init() {}
    public var hasForwardedButtons: Bool { buttons.values.contains(false) }
    public var hasCapturedButtons: Bool { buttons.values.contains(true) }
    public func isPressed(_ button: Int) -> Bool { buttons[button] != nil }
    public func captures(_ button: Int) -> Bool { buttons[button] == true }
    public var pressedButtons: [Int] { Array(buttons.keys) }

    /// Returns true to consume this event, false to forward it unchanged.
    public mutating func down(_ button: Int, capture: Bool) -> Bool {
        if let captured = buttons[button] { return captured }
        buttons[button] = capture
        return capture
    }
    public mutating func up(_ button: Int) -> Bool {
        buttons.removeValue(forKey: button) ?? false
    }
    public mutating func reset() { buttons.removeAll() }
}
