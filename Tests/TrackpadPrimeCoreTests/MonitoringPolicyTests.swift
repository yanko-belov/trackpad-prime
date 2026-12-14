import XCTest
@testable import TrackpadPrimeCore

final class MonitoringPolicyTests: XCTestCase {
    private var policy = MonitoringPolicy()

    private func action(_ now: Double, enabled: Bool = true, testing: Bool = false,
                        active: Bool = true, authorized: Bool = true,
                        monitoring: Bool = false, capturing: Bool = false) -> MonitoringPolicy.Action {
        policy.action(now: now, enabled: enabled, testing: testing, sessionActive: active,
                      accessibility: authorized, monitoring: monitoring, capturing: capturing)
    }

    func testGrantAfterDenialStartsWithoutRestartOrRetryDelay() {
        XCTAssertEqual(action(0), .start)
        XCTAssertEqual(action(1, authorized: false), .suspend)
        XCTAssertEqual(action(2), .start)
        XCTAssertEqual(action(3, monitoring: true, capturing: true), .wait)
    }

    func testRevocationStopsEvenWhenOldCaptureStillLooksActive() {
        XCTAssertEqual(action(0, monitoring: true, capturing: true), .wait)
        XCTAssertEqual(action(1, authorized: false, monitoring: true, capturing: true), .suspend)
        XCTAssertEqual(action(2, authorized: false), .suspend)
        XCTAssertEqual(action(3), .start)
    }

    func testMissingClickCaptureDoesNotRestartAHealthyTrackpad() {
        for tick in 1...100 {
            XCTAssertEqual(action(Double(tick), monitoring: true), .restoreCapture)
        }
        XCTAssertEqual(action(101, monitoring: true, capturing: true), .wait)
        XCTAssertEqual(action(102, monitoring: true), .restoreCapture)
    }

    func testDeviceFailuresAreRateLimitedButReconnectOverridesWait() {
        XCTAssertEqual(action(10), .start)
        XCTAssertEqual(action(14.99), .wait)
        XCTAssertEqual(action(15), .start)
        policy.reset()
        XCTAssertEqual(action(15.1), .start)
    }

    func testReturningToDesktopStartsImmediatelyAndRespectsPause() {
        XCTAssertEqual(action(1), .start)
        XCTAssertEqual(action(2, active: false), .suspend)
        XCTAssertEqual(action(3), .start)
        XCTAssertEqual(action(4, enabled: false, monitoring: true, capturing: true), .suspend)
        XCTAssertEqual(action(12, enabled: false), .suspend)
        XCTAssertEqual(action(13), .start)
    }

    func testTestingCanRunWithoutPermissionButCannotRestoreClickCapture() {
        XCTAssertEqual(action(0, enabled: false, testing: true, authorized: false), .start)
        XCTAssertEqual(action(1, testing: true, authorized: false, monitoring: true), .wait)
        XCTAssertEqual(action(2, testing: true, active: false, monitoring: true), .suspend)
        XCTAssertEqual(action(3, authorized: false), .suspend)
    }
}
