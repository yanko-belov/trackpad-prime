import Foundation
import MultitouchBridge

struct TrackpadContact: Sendable, Equatable {
    let id: Int
    let x: Double
    let y: Double
}

struct TrackpadDiagnostics: Codable {
    let isMonitoring: Bool
    let deviceCount: Int
    let runningStateKnown: Bool
    let hasReceivedFrame: Bool
    let invalidFrames: Int
    let discardedFrames: Int
    let status: String
}

/// The callback owns a relay, never a raw contact buffer or unretained monitor.
/// A bounded queue prevents memory growth while the main thread is busy. Any
/// dropped/stale frame cancels that device until a fresh, explicit finger-up.
private final class TrackpadFrameRelay: @unchecked Sendable {
    private struct Frame {
        let contacts: [TrackpadContact]
        let timestamp: Double
        let device: Int
        let queuedAt: Double
    }
    @MainActor var deliver: (([TrackpadContact], Double, Int) -> Void)?
    @MainActor var interrupted: ((String) -> Void)?
    private let lock = NSLock()
    private var pending: [Frame] = []
    private var droppedDevices: Set<Int> = []
    private var scheduled = false
    private var accepting = true
    private var discarded = 0

    var discardedFrames: Int {
        lock.lock()
        defer { lock.unlock() }
        return discarded
    }

    func invalidate() {
        lock.lock()
        accepting = false
        pending.removeAll()
        droppedDevices.removeAll()
        lock.unlock()
    }

    func discardPending() {
        lock.lock()
        droppedDevices.formUnion(pending.map(\.device))
        discarded += pending.count
        pending.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    func enqueue(_ contacts: [TrackpadContact], timestamp: Double, device: Int) {
        let frame = Frame(contacts: contacts, timestamp: timestamp, device: device,
                          queuedAt: ProcessInfo.processInfo.systemUptime)
        lock.lock()
        guard accepting else { lock.unlock(); return }
        if pending.count >= 64 {
            droppedDevices.formUnion(pending.map(\.device))
            discarded += pending.count
            pending.removeAll(keepingCapacity: true)
        }
        pending.append(frame)
        let shouldSchedule = !scheduled
        scheduled = true
        lock.unlock()
        if shouldSchedule {
            DispatchQueue.main.async { [self] in drain() }
        }
    }

    @MainActor
    private func drain() {
        lock.lock()
        let frames = pending
        let dropped = droppedDevices
        pending.removeAll(keepingCapacity: true)
        droppedDevices.removeAll()
        scheduled = false
        let active = accepting
        lock.unlock()
        guard active else { return }

        let now = ProcessInfo.processInfo.systemUptime
        var cancelled = dropped
        var staleCount = 0
        for frame in frames where now - frame.queuedAt > 0.15 {
            cancelled.insert(frame.device)
            staleCount += 1
        }
        if staleCount > 0 {
            lock.lock()
            discarded += staleCount
            lock.unlock()
        }
        if !cancelled.isEmpty {
            interrupted?("Trackpad delivery was delayed. Lift every finger before starting another gesture.")
            for device in cancelled {
                deliver?([TrackpadContact(id: -1, x: .nan, y: .nan)], .nan, device)
            }
        }
        for frame in frames where now - frame.queuedAt <= 0.15 {
            deliver?(frame.contacts, frame.timestamp, frame.device)
        }
    }
}

private let trackpadFrameCallback: TLMTFrameCallback = { contacts, count, timestamp, device, context in
    guard let context else { return }
    let relay = Unmanaged<TrackpadFrameRelay>.fromOpaque(context).takeUnretainedValue()
    let snapshot: [TrackpadContact]
    if let contacts, count > 0 {
        snapshot = UnsafeBufferPointer(start: contacts, count: Int(count)).map {
            TrackpadContact(id: Int($0.identifier), x: $0.x, y: $0.y)
        }
    } else {
        snapshot = []
    }
    relay.enqueue(snapshot, timestamp: timestamp, device: Int(device))
}

@MainActor
final class TrackpadMonitor {
    var onFrame: (([TrackpadContact], Double, Int) -> Void)?
    var onInterruption: ((String) -> Void)?
    private(set) var status = "Trackpad monitoring is off."
    private(set) var deviceCount = 0

    private let bridge = TLMTMonitorCreate()
    private var relay: TrackpadFrameRelay?
    private var discardedFrames = 0

    var diagnostics: TrackpadDiagnostics {
        var snapshot = TLMTDiagnostics()
        TLMTMonitorCopyDiagnostics(bridge, &snapshot)
        return TrackpadDiagnostics(isMonitoring: snapshot.started, deviceCount: Int(snapshot.deviceCount),
                                   runningStateKnown: snapshot.runningStateKnown,
                                   hasReceivedFrame: snapshot.hasReceivedFrame,
                                   invalidFrames: Int(clamping: snapshot.invalidFrames),
                                   discardedFrames: discardedFrames + (relay?.discardedFrames ?? 0), status: status)
    }

    @discardableResult
    func start() -> Bool {
        if relay != nil { return refreshHealth() }
        guard let bridge else {
            status = "Unable to allocate trackpad monitor."
            return false
        }
        discardedFrames = 0
        let relay = TrackpadFrameRelay()
        relay.deliver = { [weak self] contacts, timestamp, device in
            if contacts.contains(where: { !$0.x.isFinite || !$0.y.isFinite }) {
                self?.onInterruption?("An invalid trackpad frame cancelled the gesture. Lift every finger to resume.")
            }
            self?.onFrame?(contacts, timestamp, device)
        }
        relay.interrupted = { [weak self] reason in self?.onInterruption?(reason) }
        let started = TLMTMonitorStart(bridge, trackpadFrameCallback, Unmanaged.passUnretained(relay).toOpaque())
        status = String(cString: TLMTMonitorStatus(bridge))
        deviceCount = Int(TLMTMonitorDeviceCount(bridge))
        if started {
            self.relay = relay
        } else {
            relay.deliver = nil
            relay.interrupted = nil
            relay.invalidate()
        }
        return started
    }

    /// Checks the existing session without restarting or opening any device.
    /// Call periodically (for example every five seconds), then offer Reconnect
    /// after failure. A lack of touch frames alone does not mean disconnection.
    @discardableResult
    func refreshHealth() -> Bool {
        guard relay != nil else { return false }
        let previousCount = deviceCount
        let healthy = TLMTMonitorCheckHealth(bridge)
        status = String(cString: TLMTMonitorStatus(bridge))
        deviceCount = Int(TLMTMonitorDeviceCount(bridge))
        if !healthy {
            invalidateRelay()
            onInterruption?(status)
        } else if deviceCount != previousCount {
            relay?.discardPending()
            onInterruption?("The connected trackpads changed. Lift every finger before starting another gesture.")
        }
        return healthy
    }

    func stop() {
        // Invalidate queued frames before allowing a subsequent start, so an
        // earlier session can never reach the gesture recognizer after restart.
        relay?.deliver = nil
        relay?.interrupted = nil
        relay?.invalidate()
        TLMTMonitorStop(bridge)
        invalidateRelay()
        deviceCount = 0
        status = String(cString: TLMTMonitorStatus(bridge))
    }

    private func invalidateRelay() {
        relay?.deliver = nil
        relay?.interrupted = nil
        relay?.invalidate()
        discardedFrames += relay?.discardedFrames ?? 0
        relay = nil
    }

    static func probe() -> String {
        var buffer = [CChar](repeating: 0, count: 512)
        TLMTProbe(&buffer, buffer.count)
        return String(cString: buffer)
    }

    deinit {
        relay?.invalidate()
        // Destroy waits for in-flight C callbacks before releasing the relay.
        TLMTMonitorDestroy(bridge)
    }
}
