// Appended to the production source files by test-bridge.sh so private relay
// behavior can be exercised without making test hooks public in the app.
private final class FakePointerHoldBackend {
    var accessibility = true
    var acquisitionFails = false
    var enabledOnAcquisition = true
    var failWhileAcquiring = false
    var timeoutWhileScheduling = false
    var disableWhileScheduling = false
    var useBackgroundWatchdog = false
    let watchdogFinished = DispatchSemaphore(value: 0)

    private let lock = NSLock()
    private var acquisitions = 0
    private var releases = 0
    private var cancellations = 0
    private var activeLeases: Set<Int> = []
    private(set) var anchors: [CGPoint?] = []
    private(set) var intervals: [TimeInterval] = []
    private(set) var timeouts: [() -> Void] = []
    private(set) var failures: [(String) -> Void] = []

    var acquisitionCount: Int { lock.lock(); defer { lock.unlock() }; return acquisitions }
    var releaseCount: Int { lock.lock(); defer { lock.unlock() }; return releases }
    var cancellationCount: Int { lock.lock(); defer { lock.unlock() }; return cancellations }

    var dependencies: PointerHold.Dependencies {
        PointerHold.Dependencies(
            hasAccessibility: { self.accessibility },
            acquire: { anchor, failure in
                self.lock.lock()
                self.acquisitions += 1
                let identifier = self.acquisitions
                self.anchors.append(anchor)
                self.failures.append(failure)
                self.lock.unlock()
                if self.acquisitionFails { return .failure(.init(message: "Synthetic acquisition failure")) }
                if self.enabledOnAcquisition {
                    self.lock.lock()
                    self.activeLeases.insert(identifier)
                    self.lock.unlock()
                }
                if self.failWhileAcquiring { failure("Synthetic disable during acquisition") }
                return .success(PointerHold.Lease(
                    isEnabled: {
                        self.lock.lock()
                        defer { self.lock.unlock() }
                        return self.activeLeases.contains(identifier)
                    },
                    release: {
                        self.lock.lock()
                        self.releases += 1
                        self.activeLeases.remove(identifier)
                        self.lock.unlock()
                    }
                ))
            },
            scheduleTimeout: { interval, action in
                self.intervals.append(interval)
                self.timeouts.append(action)
                if self.timeoutWhileScheduling { action() }
                if self.disableWhileScheduling {
                    self.lock.lock()
                    self.activeLeases.removeAll()
                    self.lock.unlock()
                }
                let cancel: () -> Void
                if self.useBackgroundWatchdog {
                    // Exercise the real scheduler against a fake lease. No real
                    // permission check, event tap, cursor warp, or HID call runs.
                    cancel = PointerHold.Dependencies.live.scheduleTimeout(0.03) {
                        action()
                        self.watchdogFinished.signal()
                    }
                } else { cancel = {} }
                return {
                    self.lock.lock()
                    self.cancellations += 1
                    self.lock.unlock()
                    cancel()
                }
            }
        )
    }
}

@MainActor
private func runRuntimeTests() {
    var assertions = 0
    func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        assertions += 1
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
    func drainMainQueue() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.035))
    }

    do {
        let relay = TrackpadFrameRelay()
        var received: [[TrackpadContact]] = []
        var interruptions = 0
        relay.deliver = { contacts, _, _ in received.append(contacts) }
        relay.interrupted = { _ in interruptions += 1 }
        let contact = TrackpadContact(id: 1, x: 0.02, y: 0.5)
        for index in 0..<200 { relay.enqueue([contact], timestamp: Double(index), device: 0) }
        relay.enqueue([], timestamp: 201, device: 0)
        drainMainQueue()
        expect(interruptions == 1, "overflow reports one interruption")
        expect(relay.discardedFrames == 192, "overflow discards bounded batches")
        expect(received.first?.first?.x.isNaN == true, "overflow cancels before fresh data")
        expect(received.last?.isEmpty == true, "fresh physical lift is preserved after cancellation")
        expect(received.count <= 65, "the relay bounds delivered backlog")
        relay.invalidate()
    }
    do {
        let relay = TrackpadFrameRelay()
        var received: [[TrackpadContact]] = []
        relay.deliver = { contacts, _, _ in received.append(contacts) }
        relay.enqueue([], timestamp: 1, device: 0)
        Thread.sleep(forTimeInterval: 0.17)
        drainMainQueue()
        expect(received.count == 1, "stale lift emits only one cancellation")
        expect(received.first?.first?.x.isNaN == true, "stale lift cannot rearm a recognizer")
        expect(relay.discardedFrames == 1, "stale lift is counted as discarded")
        relay.invalidate()
    }
    do {
        let relay = TrackpadFrameRelay()
        var received = 0
        relay.deliver = { _, _, _ in received += 1 }
        relay.enqueue([TrackpadContact(id: 1, x: 0.1, y: 0.3)], timestamp: 1, device: 0)
        relay.invalidate()
        relay.enqueue([], timestamp: 2, device: 0)
        drainMainQueue()
        expect(received == 0, "stopped session cannot deliver queued or later frames")
    }
    do {
        let relay = TrackpadFrameRelay()
        var cancelledDevices: Set<Int> = []
        relay.deliver = { contacts, _, device in
            if contacts.first?.x.isNaN == true { cancelledDevices.insert(device) }
        }
        for index in 0..<65 {
            relay.enqueue([TrackpadContact(id: 1, x: 0.1, y: 0.3)], timestamp: Double(index), device: index % 2)
        }
        drainMainQueue()
        expect(cancelledDevices == [0, 1], "overflow cancels every affected device")
        relay.invalidate()
    }
    do {
        let relay = TrackpadFrameRelay()
        var delivered: [[TrackpadContact]] = []
        relay.deliver = { contacts, _, _ in delivered.append(contacts) }
        relay.enqueue([TrackpadContact(id: 1, x: 0.1, y: 0.3)], timestamp: 1, device: 0)
        relay.discardPending()
        drainMainQueue()
        expect(delivered.count == 1 && delivered.first?.first?.x.isNaN == true,
               "a connection change cancels pending frames instead of replaying them")
        relay.invalidate()
    }
    do {
        let monitor = TrackpadMonitor()
        let snapshot = monitor.diagnostics
        expect(!snapshot.isMonitoring && snapshot.deviceCount == 0, "diagnostic snapshot does not start monitoring")
        expect(!monitor.refreshHealth(), "health check cannot start a stopped monitor")
        monitor.stop()
        expect(!monitor.diagnostics.isMonitoring, "stopping an unstarted monitor is safe")
    }
    do {
        // These initializers only read system state. Invalid values and no-op
        // requests are rejected before reaching any system mutation path.
        let controls = SystemControls()
        expect(!controls.capabilities.isEmpty, "read-only diagnostics describe system capabilities")
        expect(Set(controls.capabilities.map(\.id)).count == controls.capabilities.count, "capability identifiers are unique")
        expect(controls.capabilities.allSatisfy { !$0.title.isEmpty && !$0.detail.isEmpty }, "every capability explains its state")
        expect(!controls.canSetVolume || controls.volume != nil, "volume slider requires a real level")
        expect(!controls.canSetBrightness || controls.brightness != nil, "brightness slider requires a real level")
        expect(controls.keyboardBrightness == nil, "keyboard level is not invented")
        let snapshot = TrackpadMonitor().diagnostics
        let command = DiagnosticReport(controls: controls, trackpad: snapshot, probe: "test", testing: false)
        expect(command.accessibilityScope == "diagnosticProcess", "a CLI permission result is process-specific")
        expect(!command.jsonString.contains("inputCaptureActive"), "the CLI makes no claim about the live app's tap")
        for captured in [false, true] {
            let app = DiagnosticReport(controls: controls, trackpad: snapshot, probe: nil, testing: false,
                                       inputCaptureActive: captured)
            let payload = try! JSONSerialization.jsonObject(with: Data(app.jsonString.utf8)) as! [String: Any]
            expect(payload["accessibilityScope"] as? String == "runningApp", "the app identifies its own permission")
            expect(payload["inputCaptureActive"] as? Bool == captured, "click capture is distinct from Accessibility")
        }
        controls.setVolume(.nan)
        expect(controls.lastError != nil, "invalid volume surfaces an error before writing")
        controls.dismissError()
        expect(controls.lastError == nil, "errors can be dismissed")
        controls.setBrightness(.infinity)
        expect(controls.lastError != nil, "invalid brightness surfaces an error before writing")
        controls.dismissError()
        expect(!controls.adjust(control: .volume, direction: 0, fine: false), "zero adjustment posts no events")
        expect(!controls.perform(action: .none), "no-op shortcut posts no events")
        let pointer = PointerHold()
        expect(!pointer.isActive && pointer.lastError == nil, "constructing pointer hold cannot suppress movement")
        pointer.end()
        expect(!pointer.isActive, "ending an inactive pointer hold is safe")
        let data = try! JSONEncoder().encode(controls.capabilities)
        expect(!data.isEmpty, "capability metadata supports local diagnostics serialization")
    }
    do {
        let fake = FakePointerHoldBackend()
        fake.accessibility = false
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(!pointer.begin(), "missing Accessibility refuses pointer hold")
        expect(fake.acquisitionCount == 0 && fake.intervals.isEmpty, "denied permission cannot acquire or schedule a hold")
        expect(pointer.lastError != nil, "missing permission is visible")
        pointer.end()
        expect(fake.releaseCount == 0, "an unacquired hold never releases somebody else's resource")
    }
    do {
        let fake = FakePointerHoldBackend()
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(!pointer.begin(at: CGPoint(x: CGFloat.infinity, y: 1)), "invalid anchor is rejected")
        expect(fake.acquisitionCount == 0, "invalid anchor cannot reach the pointer backend")
        fake.acquisitionFails = true
        expect(!pointer.begin(), "HID acquisition failure is returned")
        expect(pointer.lastError == "Synthetic acquisition failure", "backend acquisition failure is visible")
        expect(fake.intervals.isEmpty && !pointer.isActive, "failed acquisition leaves no timer or active lease")
        pointer.end()
        expect(pointer.lastError == "Synthetic acquisition failure", "ending a failed hold preserves its explanation")
    }
    do {
        let fake = FakePointerHoldBackend()
        fake.enabledOnAcquisition = false
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(!pointer.begin(), "a created but disabled tap is not reported as active")
        expect(fake.releaseCount == 1 && fake.intervals.isEmpty, "a disabled lease is immediately released")
        expect(pointer.lastError != nil, "disabled acquisition has a visible error")
    }
    do {
        let fake = FakePointerHoldBackend()
        let pointer = PointerHold(dependencies: fake.dependencies)
        let anchor = CGPoint(x: -120, y: 450)
        expect(pointer.begin(at: anchor) && pointer.isActive, "valid acquisition activates the hold")
        expect(fake.anchors.first! == anchor, "Quartz anchor including negative display coordinates reaches the backend")
        expect(fake.intervals == [12], "successful acquisition schedules the twelve-second safety limit")
        expect(pointer.begin(), "repeated begin is idempotent")
        expect(fake.acquisitionCount == 1 && fake.intervals == [12], "repeated begin cannot extend the safety deadline")
        pointer.end()
        expect(!pointer.isActive && fake.releaseCount == 1 && fake.cancellationCount == 1, "finger-up releases the lease and cancels timeout")
        pointer.end()
        expect(fake.releaseCount == 1 && fake.cancellationCount == 1, "repeated end cannot release twice")
    }
    do {
        let fake = FakePointerHoldBackend()
        var pointer: PointerHold? = PointerHold(dependencies: fake.dependencies)
        weak var weakPointer = pointer
        expect(pointer!.begin(), "deinit scenario acquires a fake hold")
        pointer = nil
        expect(weakPointer == nil, "scheduled callbacks do not retain the pointer controller")
        weakPointer = nil
        expect(fake.releaseCount == 1 && fake.cancellationCount == 1, "deinit releases an active hold and its timeout")
        fake.timeouts[0]()
        expect(fake.releaseCount == 1, "late timeout after deinit cannot release twice")
    }
    do {
        let fake = FakePointerHoldBackend()
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(pointer.begin(), "timeout scenario acquires a fake hold")
        fake.timeouts[0]()
        expect(!pointer.isActive && fake.releaseCount == 1, "timeout releases the lease without a physical lift")
        expect(pointer.lastError?.contains("safety timeout") == true, "timeout reports why hold ended")
        pointer.end()
        expect(pointer.lastError?.contains("safety timeout") == true, "finger-up preserves timeout explanation")
        expect(pointer.begin() && pointer.lastError == nil, "a new successful hold clears the old error")
        fake.timeouts[0]()
        fake.failures[0]("Late failure from an old tap")
        expect(pointer.isActive && fake.releaseCount == 1 && pointer.lastError == nil,
               "late callbacks from an old generation cannot release or mark the new hold failed")
        pointer.end()
    }
    do {
        let fake = FakePointerHoldBackend()
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(pointer.begin(), "OS-disable scenario acquires a fake hold")
        fake.failures[0]("Synthetic system disable")
        expect(!pointer.isActive && fake.releaseCount == 1 && fake.cancellationCount == 1,
               "OS disable releases the owned resource and cancels watchdog")
        expect(pointer.lastError == "Synthetic system disable", "OS disable remains visible")
        fake.failures[0]("Duplicate disable")
        expect(fake.releaseCount == 1 && pointer.lastError == "Synthetic system disable",
               "duplicate OS disable is harmless")
    }
    do {
        let fake = FakePointerHoldBackend()
        fake.failWhileAcquiring = true
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(!pointer.begin(), "synchronous disable during acquisition cannot succeed")
        expect(fake.releaseCount == 1 && fake.intervals.isEmpty, "racing acquisition failure releases the newly returned lease")
        expect(pointer.lastError == "Synthetic disable during acquisition", "acquisition race preserves its failure")
    }
    do {
        let fake = FakePointerHoldBackend()
        fake.timeoutWhileScheduling = true
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(!pointer.begin(), "timeout before scheduler returns cannot claim an active hold")
        expect(fake.releaseCount == 1 && fake.cancellationCount == 1, "timeout scheduling race releases and cancels exactly once")
    }
    do {
        let fake = FakePointerHoldBackend()
        fake.disableWhileScheduling = true
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(!pointer.begin(), "a tap disabled at the end of setup cannot claim successful hold")
        expect(fake.releaseCount == 1 && fake.cancellationCount == 1,
               "late setup failure immediately releases the lease and timer")
        expect(pointer.lastError != nil, "late setup failure has an explanation")
    }
    do {
        let fake = FakePointerHoldBackend()
        fake.useBackgroundWatchdog = true
        let pointer = PointerHold(dependencies: fake.dependencies)
        expect(pointer.begin(), "background-watchdog scenario acquires a fake hold")
        // Blocking the main thread models a stalled UI. The real scheduler must
        // release the fake lease without requiring a main-run-loop iteration.
        expect(fake.watchdogFinished.wait(timeout: .now() + 1) == .success,
               "watchdog runs while the main thread is blocked")
        expect(!pointer.isActive && fake.releaseCount == 1 && fake.cancellationCount == 1,
               "off-main watchdog releases the fake hold exactly once")
        expect(pointer.lastError?.contains("safety timeout") == true, "off-main timeout records its explanation safely")
    }
    print("Passed \(assertions) Swift runtime assertions (synthetic relay frames and read-only system diagnostics).")
}
MainActor.assumeIsolated { runRuntimeTests() }
