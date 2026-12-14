/// Determines when the native input sources need attention. This uses the
/// running app's own permission check, never the result of a CLI invocation.
public struct MonitoringPolicy {
    public enum Action: Equatable {
        case suspend, wait, start, restoreCapture
    }

    private var nextStart: Double?
    public init() {}

    public mutating func reset() { nextStart = nil }

    public mutating func action(now: Double, enabled: Bool, testing: Bool,
                                sessionActive: Bool, accessibility: Bool,
                                monitoring: Bool, capturing: Bool) -> Action {
        guard sessionActive, testing || (enabled && accessibility) else {
            // Granting access, unpausing or returning to the desktop should
            // take effect immediately, even after an unsuccessful start.
            reset()
            return .suspend
        }
        if monitoring {
            reset()
            // The trackpad and click tap have independent lifetimes.
            return accessibility && !capturing ? .restoreCapture : .wait
        }
        if let nextStart, now < nextStart { return .wait }
        nextStart = now + 5
        return .start
    }
}
