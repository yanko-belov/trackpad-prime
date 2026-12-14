import XCTest
@testable import TrackpadPrimeCore

final class MouseButtonGateTests: XCTestCase {
    func testCapturedClickStaysConsumedAfterKeyAndGestureEnd() {
        var gate = MouseButtonGate()
        XCTAssertEqual(gate.down(0, capture: true), true)
        XCTAssertEqual(gate.captures(0), true)
        XCTAssertEqual(gate.down(0, capture: false), true)
        XCTAssertEqual(gate.up(0), true)
        XCTAssertEqual(gate.hasCapturedButtons, false)
        XCTAssertEqual(gate.up(0), false)
    }
    func testExistingAppDragIsNeverCapturedPartwayThrough() {
        var gate = MouseButtonGate()
        XCTAssertEqual(gate.down(0, capture: false), false)
        XCTAssertEqual(gate.hasForwardedButtons, true)
        XCTAssertEqual(gate.down(0, capture: true), false)
        XCTAssertEqual(gate.captures(0), false)
        XCTAssertEqual(gate.up(0), false)
        XCTAssertEqual(gate.hasForwardedButtons, false)
    }
    func testLeftAndSecondaryClicksRemainIndependent() {
        var gate = MouseButtonGate()
        XCTAssertEqual(gate.down(1, capture: true), true)
        XCTAssertEqual(gate.down(0, capture: false), false)
        XCTAssertEqual(gate.hasCapturedButtons, true)
        XCTAssertEqual(gate.hasForwardedButtons, true)
        XCTAssertEqual(gate.up(0), false)
        XCTAssertEqual(gate.captures(1), true)
        XCTAssertEqual(gate.up(1), true)
        XCTAssertEqual(gate.isPressed(1), false)
    }
    func testTapTeardownClearsBookkeepingWithoutInventingClicks() {
        var gate = MouseButtonGate()
        XCTAssertEqual(gate.down(0, capture: true), true)
        gate.reset()
        XCTAssertEqual(gate.up(0), false)
        XCTAssertEqual(gate.hasCapturedButtons, false)
        XCTAssertEqual(gate.hasForwardedButtons, false)
    }
}
