import XCTest
@testable import TrackpadPrimeCore

final class GestureCoordinatorTests: XCTestCase {
    private func point(_ y: Double, id: Int = 1) -> Contact { Contact(id: id, x: 0.98, y: y) }

    @discardableResult
    private func frame(_ coordinator: inout GestureCoordinator, device: Int = 1,
                       _ contacts: [Contact], at time: Double, receivedAt: Double? = nil,
                       config: Configuration = Configuration(), modifiers: Modifiers = Modifiers()) -> [GestureEvent] {
        coordinator.process(device: device, contacts: contacts, time: time, receivedAt: receivedAt ?? time,
                            configuration: config, modifiers: modifiers)
    }

    private func activate(_ coordinator: inout GestureCoordinator, device: Int = 1, at time: Double = 0) {
        XCTAssertEqual(frame(&coordinator, device: device, [point(0.3)], at: time), [])
        XCTAssertEqual(frame(&coordinator, device: device, [point(0.34)], at: time + 0.01), [
            .began(.right), .adjust(.volume, direction: 1, fine: false)
        ])
    }

    func testClaimAndLiftUpdateStateAndReleaseExactlyOnce() {
        var coordinator = GestureCoordinator()
        activate(&coordinator)
        XCTAssertEqual(coordinator.activeDevice, 1)
        XCTAssertEqual(coordinator.activeEdge, .right)
        XCTAssertEqual(frame(&coordinator, [], at: 0.1), [.ended])
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(coordinator.activeEdge, nil)
        XCTAssertEqual(frame(&coordinator, [], at: 0.2), [])
        XCTAssertEqual(coordinator.tick(now: 10), [])
    }

    func testOtherDeviceCannotKeepMissingActiveDeviceAlive() {
        var coordinator = GestureCoordinator()
        activate(&coordinator)
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.3)], at: 0.2), [])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.7)], at: 0.59), [])
        XCTAssertEqual(coordinator.tick(now: 0.62), [.ended])
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(coordinator.tick(now: 1), [])
        XCTAssertEqual(frame(&coordinator, [point(0.4)], at: 1.1), [])
        XCTAssertEqual(frame(&coordinator, [point(0.5)], at: 1.2), [])
        frame(&coordinator, [], at: 1.3)
        activate(&coordinator, at: 1.4)
    }

    func testOnlyActiveDeviceFramesRefreshWatchdog() {
        var coordinator = GestureCoordinator()
        activate(&coordinator)
        XCTAssertEqual(frame(&coordinator, [point(0.34)], at: 0.5), [])
        XCTAssertEqual(coordinator.tick(now: 0.9), [])
        XCTAssertEqual(coordinator.activeDevice, 1)
        XCTAssertEqual(coordinator.tick(now: 1.11), [.ended])
    }

    func testOtherDeviceMustLiftBeforeTakingOver() {
        var coordinator = GestureCoordinator()
        activate(&coordinator)
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.3)], at: 0.02), [])
        XCTAssertEqual(frame(&coordinator, [], at: 0.03), [.ended])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.4)], at: 0.04), [])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.5)], at: 0.05), [])
        frame(&coordinator, device: 2, [], at: 0.06)
        activate(&coordinator, device: 2, at: 0.07)
        XCTAssertEqual(coordinator.activeDevice, 2)
    }

    func testClaimCancelsTouchesThatStartedOnOtherDeviceEarlier() {
        var coordinator = GestureCoordinator()
        frame(&coordinator, [point(0.3)], at: 0)
        frame(&coordinator, device: 2, [point(0.3)], at: 0.01)
        XCTAssertEqual(frame(&coordinator, [point(0.34)], at: 0.02).first, .began(.right))
        frame(&coordinator, [], at: 0.03)
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.5)], at: 0.04), [])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.7)], at: 0.05), [])
        frame(&coordinator, device: 2, [], at: 0.06)
        activate(&coordinator, device: 2, at: 0.07)
    }

    func testSuppressedCornerTouchCannotBecomeARawTapShortcut() {
        var coordinator = GestureCoordinator()
        activate(&coordinator)
        let corner = [Contact(id: 1, x: 0.98, y: 0.98)]
        frame(&coordinator, device: 2, corner, at: 0.02)
        frame(&coordinator, [], at: 0.03)
        XCTAssertEqual(frame(&coordinator, device: 2, [], at: 0.04), [])
        frame(&coordinator, device: 2, corner, at: 0.05)
        XCTAssertEqual(frame(&coordinator, device: 2, [], at: 0.06), [.ended])
        frame(&coordinator, device: 2, corner, at: 0.15)
        XCTAssertEqual(frame(&coordinator, device: 2, [], at: 0.16), [.ended])
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(coordinator.activeEdge, nil)
    }

    func testSettingsChangeFromAnyDeviceCancelsActiveAndHeldTouches() {
        var coordinator = GestureCoordinator()
        activate(&coordinator)
        frame(&coordinator, device: 2, [point(0.3)], at: 0.02)
        var config = Configuration()
        config.swapSides = true
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.4)], at: 0.03, config: config), [.ended])
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(frame(&coordinator, [point(0.4)], at: 0.04, config: config), [])
        XCTAssertEqual(frame(&coordinator, [point(0.5)], at: 0.05, config: config), [])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.5)], at: 0.06, config: config), [])
        frame(&coordinator, [], at: 0.07, config: config)
        frame(&coordinator, [point(0.3)], at: 0.08, config: config)
        XCTAssertEqual(frame(&coordinator, [point(0.34)], at: 0.09, config: config), [
            .began(.right), .adjust(.brightness, direction: 1, fine: false)
        ])
    }

    func testCancellingIdleDevicesDoesNotSwallowTheirNextGesture() {
        var coordinator = GestureCoordinator()
        frame(&coordinator, [], at: 0)
        XCTAssertEqual(coordinator.cancelUntilLift(), [])
        activate(&coordinator, at: 0.1)
        frame(&coordinator, [], at: 0.2)
        activate(&coordinator, device: 2, at: 0.3)
        frame(&coordinator, device: 2, [], at: 0.4)
        activate(&coordinator, at: 0.5)
    }

    func testCancellationClearsIdleBottomTapHistory() {
        var coordinator = GestureCoordinator()
        var config = Configuration()
        config.bottomDoubleTap = true
        let bottom = [Contact(id: 1, x: 0.5, y: 0.02)]
        frame(&coordinator, bottom, at: 0, config: config)
        XCTAssertEqual(frame(&coordinator, [], at: 0.05, config: config), [.ended])
        XCTAssertEqual(coordinator.cancelUntilLift(), [])
        frame(&coordinator, bottom, at: 0.1, config: config)
        XCTAssertEqual(frame(&coordinator, [], at: 0.15, config: config), [.ended])
        frame(&coordinator, bottom, at: 0.2, config: config)
        XCTAssertEqual(frame(&coordinator, [], at: 0.25, config: config), [.shortcut(.playPause), .ended])
    }

    func testResetStartsANewMonitoringSessionAndClock() {
        var coordinator = GestureCoordinator()
        activate(&coordinator, at: 100)
        frame(&coordinator, device: 2, [point(0.3)], at: 100.1)
        XCTAssertEqual(coordinator.reset(), [.ended])
        XCTAssertEqual(coordinator.reset(), [])
        XCTAssertEqual(coordinator.activeDevice, nil)
        activate(&coordinator, device: 2, at: 0)
    }

    func testInvalidHostClockReleasesPointerAndBlocksUntilLift() {
        for invalid in [Double.nan, Double.infinity, -1, 0.005] {
            var coordinator = GestureCoordinator()
            activate(&coordinator)
            XCTAssertEqual(frame(&coordinator, [point(0.4)], at: 0.02, receivedAt: invalid), [.ended])
            XCTAssertEqual(coordinator.activeDevice, nil)
            XCTAssertEqual(frame(&coordinator, [point(0.5)], at: 0.03), [])
            XCTAssertEqual(frame(&coordinator, [point(0.6)], at: 0.04), [])
            frame(&coordinator, [], at: 0.05)
            activate(&coordinator, at: 0.06)
        }
    }

    func testInvalidWatchdogInputsFailClosed() {
        for (now, timeout) in [(Double.nan, 0.6), (0.1, Double.infinity), (0.1, 0), (0.1, -1), (0.005, 0.6)] {
            var coordinator = GestureCoordinator()
            activate(&coordinator)
            XCTAssertEqual(coordinator.tick(now: now, timeout: timeout), [.ended])
            XCTAssertEqual(coordinator.activeDevice, nil)
            XCTAssertEqual(coordinator.cancelUntilLift(), [])
        }
    }

    func testSeededAdversarialFramesPreserveEventAndPointerInvariants() {
        var coordinator = GestureCoordinator()
        var seed: UInt64 = 0x74_72_61_63_6B
        func next(_ bound: UInt64) -> UInt64 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (seed >> 32) % bound
        }
        var active = false
        var activationCount = 0
        var config = Configuration()
        for index in 0..<4_000 {
            let time = Double(index) * 0.01
            let device = Int(next(3))
            let operation = next(20)
            let events: [GestureEvent]
            let wasHolding = coordinator.pointerHoldRequested
            if operation == 0 { events = coordinator.cancelUntilLift() }
            else if operation == 1 { events = coordinator.reset() }
            else if operation == 2 { events = coordinator.tick(now: time) }
            else {
                if operation == 3 { config.swapSides.toggle() }
                if operation == 4 { config.enabled.toggle() }
                let contacts: [Contact]
                switch next(8) {
                case 0, 1: contacts = []
                case 2: contacts = [point(.nan)]
                case 3: contacts = [point(0.4), point(0.6, id: 2)]
                default: contacts = [point(Double(next(101)) / 100)]
                }
                events = frame(&coordinator, device: device, contacts, at: time, config: config)
                XCTAssertEqual(events.filter { if case .adjust = $0 { return true }; return false }.count <= 8, true)
            }
            for event in events {
                switch event {
                case .began:
                    XCTAssertEqual(active, false, "Duplicate begin at seeded frame \(index)")
                    active = true
                    activationCount += 1
                case .adjust(_, let direction, _):
                    XCTAssertEqual(active, true, "Adjustment without begin at seeded frame \(index)")
                    XCTAssertEqual(abs(direction), 1)
                case .ended:
                    XCTAssertEqual(wasHolding || active, true, "End without candidate or active gesture at seeded frame \(index)")
                    active = false
                case .shortcut: break
                }
            }
            XCTAssertEqual(coordinator.activeDevice != nil, active)
            XCTAssertEqual(coordinator.activeEdge != nil, active)
            XCTAssertEqual(coordinator.pointerHoldRequested, coordinator.holdingDevice != nil)
            if active { XCTAssertEqual(coordinator.holdingDevice, coordinator.activeDevice) }
        }
        XCTAssertEqual(activationCount > 20, true, "Seeded run must exercise active gestures as well as ignored input")
        let wasHolding = coordinator.pointerHoldRequested
        XCTAssertEqual(coordinator.reset(), wasHolding ? [.ended] : [])
    }

    func testFirstCandidateClaimsPointerBeforeActivationAndReleasesOnLift() {
        var coordinator = GestureCoordinator()
        XCTAssertEqual(frame(&coordinator, [point(0.3)], at: 0), [])
        XCTAssertEqual(coordinator.pointerHoldRequested, true)
        XCTAssertEqual(coordinator.holdingDevice, 1)
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(coordinator.activeEdge, nil)
        XCTAssertEqual(frame(&coordinator, [point(0.319)], at: 0.1), [])
        XCTAssertEqual(coordinator.holdingDevice, 1)
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(frame(&coordinator, [], at: 0.2), [.ended])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        XCTAssertEqual(coordinator.holdingDevice, nil)
        XCTAssertEqual(frame(&coordinator, [], at: 0.3), [])
    }

    func testCandidateOwnsTrackpadUntilLiftAndOtherDevicesMustLift() {
        var coordinator = GestureCoordinator()
        frame(&coordinator, [point(0.3)], at: 0)
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.3)], at: 0.1), [])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.5)], at: 0.2), [])
        XCTAssertEqual(coordinator.holdingDevice, 1)
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(frame(&coordinator, [], at: 0.3), [.ended])
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.6)], at: 0.4), [])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        frame(&coordinator, device: 2, [], at: 0.5)
        frame(&coordinator, device: 2, [point(0.3)], at: 0.6)
        XCTAssertEqual(coordinator.holdingDevice, 2)
        XCTAssertEqual(frame(&coordinator, device: 2, [point(0.34)], at: 0.7), [
            .began(.right), .adjust(.volume, direction: 1, fine: false)
        ])
    }

    func testRejectedCandidateReleasesBeforeAnyControlStarts() {
        var coordinator = GestureCoordinator()
        frame(&coordinator, [point(0.3)], at: 0)
        XCTAssertEqual(frame(&coordinator, [Contact(id: 1, x: 0.9, y: 0.3)], at: 0.1), [.ended])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        XCTAssertEqual(frame(&coordinator, [point(0.6)], at: 0.2), [])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        frame(&coordinator, device: 2, [point(0.3)], at: 0.3)
        XCTAssertEqual(coordinator.holdingDevice, 2)
    }

    func testCandidateWatchdogUsesOnlyItsOwnFramesAndExpiresWithoutActivation() {
        var coordinator = GestureCoordinator()
        frame(&coordinator, [point(0.3)], at: 0)
        frame(&coordinator, device: 2, [point(0.3)], at: 0.5)
        XCTAssertEqual(coordinator.tick(now: 0.61), [.ended])
        XCTAssertEqual(coordinator.holdingDevice, nil)
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(coordinator.tick(now: 1), [])
        XCTAssertEqual(frame(&coordinator, [point(0.5)], at: 1.1), [])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        frame(&coordinator, [], at: 1.2)
        frame(&coordinator, [point(0.3)], at: 1.3)
        XCTAssertEqual(coordinator.pointerHoldRequested, true)
        frame(&coordinator, [point(0.3)], at: 1.8)
        XCTAssertEqual(coordinator.tick(now: 2), [])
        XCTAssertEqual(coordinator.tick(now: 2.41), [.ended])
    }

    func testCandidateModifierReleaseCancelsWithoutProducingAnAdjustment() {
        var coordinator = GestureCoordinator()
        var config = Configuration()
        config.requiredModifier = .fn
        frame(&coordinator, [point(0.3)], at: 0, config: config, modifiers: Modifiers(fn: true))
        XCTAssertEqual(coordinator.pointerHoldRequested, true)
        XCTAssertEqual(frame(&coordinator, [point(0.31)], at: 0.1, config: config), [.ended])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        XCTAssertEqual(frame(&coordinator, [point(0.6)], at: 0.2, config: config, modifiers: Modifiers(fn: true)), [])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
    }

    func testCandidateInvalidFramesSettingsAndResetReleaseExactlyOnce() {
        for malformed in [[point(.nan)], [point(0.31, id: 2)], [point(0.3), point(0.3, id: 2)]] {
            var coordinator = GestureCoordinator()
            frame(&coordinator, [point(0.3)], at: 0)
            XCTAssertEqual(frame(&coordinator, malformed, at: 0.1), [.ended])
            XCTAssertEqual(coordinator.pointerHoldRequested, false)
            XCTAssertEqual(coordinator.cancelUntilLift(), [])
        }
        var coordinator = GestureCoordinator()
        frame(&coordinator, [point(0.3)], at: 0)
        var config = Configuration()
        config.volumeEnabled = false
        XCTAssertEqual(frame(&coordinator, [point(0.31)], at: 0.1, config: config), [.ended])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        _ = coordinator.reset()
        frame(&coordinator, [point(0.3)], at: 0)
        XCTAssertEqual(coordinator.reset(), [.ended])
        XCTAssertEqual(coordinator.reset(), [])
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
    }

    func testDisabledControlNeverCapturesPointerOrBlocksAnotherTrackpad() {
        var coordinator = GestureCoordinator()
        var config = Configuration()
        config.volumeEnabled = false
        frame(&coordinator, [point(0.3)], at: 0, config: config)
        XCTAssertEqual(coordinator.pointerHoldRequested, false)
        frame(&coordinator, device: 2, [Contact(id: 2, x: 0.02, y: 0.3)], at: 0.1, config: config)
        XCTAssertEqual(coordinator.holdingDevice, 2)
        XCTAssertEqual(coordinator.activeDevice, nil)
        XCTAssertEqual(frame(&coordinator, device: 2, [Contact(id: 2, x: 0.02, y: 0.34)], at: 0.2, config: config), [
            .began(.left), .adjust(.brightness, direction: 1, fine: false)
        ])
    }
}
