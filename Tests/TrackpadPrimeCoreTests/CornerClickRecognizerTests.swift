import XCTest
@testable import TrackpadPrimeCore

final class CornerClickRecognizerTests: XCTestCase {
    private var configured: Configuration {
        var config = Configuration()
        config.topLeft = .previousTrack
        config.topRight = .nextTrack
        config.bottomLeft = .mute
        config.bottomRight = .playPause
        return config
    }

    private func point(_ x: Double = 0.02, _ y: Double = 0.02, id: Int = 1) -> Contact {
        Contact(id: id, x: x, y: y)
    }

    private func frame(_ recognizer: inout CornerClickRecognizer, _ contacts: [Contact],
                       at time: Double, receivedAt: Double? = nil, device: Int = 1,
                       config: Configuration? = nil) {
        recognizer.process(device: device, contacts: contacts, time: time,
                           receivedAt: receivedAt ?? time, configuration: config ?? configured)
    }

    private func click(_ recognizer: inout CornerClickRecognizer, at time: Double,
                       config: Configuration? = nil, modifiers: Modifiers = Modifiers()) -> ShortcutAction? {
        recognizer.click(now: time, configuration: config ?? configured, modifiers: modifiers)
    }

    func testEveryConfiguredCornerUsesItsActionWithEachRequiredModifier() {
        let corners: [(Contact, ShortcutAction)] = [
            (point(), .mute), (point(0.98, 0.02), .playPause),
            (point(0.02, 0.98), .previousTrack), (point(0.98, 0.98), .nextTrack)
        ]
        let keys: [(RequiredModifier, Modifiers)] = [
            (.none, Modifiers()), (.option, Modifiers(option: true)), (.fn, Modifiers(fn: true))
        ]
        for (required, modifiers) in keys {
            for (contact, action) in corners {
                var config = configured
                config.requiredModifier = required
                var recognizer = CornerClickRecognizer()
                frame(&recognizer, [contact], at: 0, config: config)
                XCTAssertEqual(click(&recognizer, at: 0.01, config: config, modifiers: modifiers), action)
            }
        }
    }

    func testBothBottomCornersCanMuteWhileTopCornersRemainConfigurable() {
        var config = configured
        config.bottomRight = .mute
        config.topLeft = .screenshot
        config.topRight = .missionControl
        for (contact, action) in [(point(), ShortcutAction.mute), (point(0.98, 0.02), .mute),
                                  (point(0.02, 0.98), .screenshot), (point(0.98, 0.98), .missionControl)] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [contact], at: 0, config: config)
            XCTAssertEqual(click(&recognizer, at: 0.01, config: config), action)
        }
    }

    func testFingerCanRestBeforePressingTheRequiredModifierAtClickTime() {
        for (required, held, wrong) in [(RequiredModifier.option, Modifiers(option: true), Modifiers(fn: true)),
                                      (.fn, Modifiers(fn: true), Modifiers(option: true))] {
            var config = configured
            config.requiredModifier = required
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 0, config: config)
            frame(&recognizer, [point()], at: 10, config: config)
            XCTAssertEqual(click(&recognizer, at: 10.01, config: config), nil)
            XCTAssertEqual(click(&recognizer, at: 10.02, config: config, modifiers: wrong), nil)
            XCTAssertEqual(click(&recognizer, at: 10.03, config: config, modifiers: held), .mute)
        }
    }

    func testNoRequiredModifierAcceptsPlainClicksAndAdditionalKeys() {
        for modifiers in [Modifiers(), Modifiers(option: true), Modifiers(fn: true),
                          Modifiers(option: true, shift: true, fn: true)] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 0)
            XCTAssertEqual(click(&recognizer, at: 0.01, modifiers: modifiers), .mute)
        }
    }

    func testAcceptedClickRequiresLiftBeforeAnotherAction() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        XCTAssertEqual(click(&recognizer, at: 0.01), .mute)
        XCTAssertEqual(click(&recognizer, at: 0.02), nil)
        frame(&recognizer, [point()], at: 0.03)
        XCTAssertEqual(click(&recognizer, at: 0.04), nil)
        frame(&recognizer, [], at: 0.05)
        frame(&recognizer, [point()], at: 0.06)
        XCTAssertEqual(click(&recognizer, at: 0.07), .mute)
    }

    func testLiftWithoutClickLeavesNoPendingCornerAction() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        frame(&recognizer, [], at: 0.05)
        XCTAssertEqual(click(&recognizer, at: 0.06), nil)
        frame(&recognizer, [point()], at: 0.1)
        frame(&recognizer, [], at: 0.15)
        XCTAssertEqual(click(&recognizer, at: 0.16), nil)
        frame(&recognizer, [point()], at: 0.2)
        XCTAssertEqual(click(&recognizer, at: 0.21), .mute)
    }

    func testDisabledAndUnassignedCornersDoNotClaimClicks() {
        var disabled = configured
        disabled.enabled = false
        var disabledCorners = configured
        disabledCorners.cornersEnabled = false
        var unassigned = configured
        unassigned.bottomLeft = .none
        for config in [disabled, disabledCorners, unassigned] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 0, config: config)
            XCTAssertEqual(click(&recognizer, at: 0.01, config: config), nil)
            frame(&recognizer, [point()], at: 0.02)
            XCTAssertEqual(click(&recognizer, at: 0.03), nil)
            frame(&recognizer, [], at: 0.04)
            frame(&recognizer, [point()], at: 0.05)
            XCTAssertEqual(click(&recognizer, at: 0.06), .mute)
        }
    }

    func testCornerActionsAreIndependentOfEdgeControlAndPointerPreferences() {
        var config = configured
        config.volumeEnabled = false
        config.brightnessEnabled = false
        config.mediaEnabled = false
        config.keyboardEnabled = false
        config.holdPointer = false
        config.activeArea = 0.25
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point(0.98, 0.98)], at: 0, config: config)
        XCTAssertEqual(click(&recognizer, at: 0.01, config: config), .nextTrack)
    }

    func testStaleContactBlocksUntilLiftEvenIfFramesResume() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        XCTAssertEqual(click(&recognizer, at: 0.251), nil)
        frame(&recognizer, [point()], at: 0.26)
        XCTAssertEqual(click(&recognizer, at: 0.27), nil)
        frame(&recognizer, [], at: 0.28)
        frame(&recognizer, [point()], at: 0.29)
        XCTAssertEqual(click(&recognizer, at: 0.3), .mute)
        recognizer.reset()
        frame(&recognizer, [point()], at: 0)
        XCTAssertEqual(click(&recognizer, at: 0.25), .mute)
    }

    func testAnotherDevicesEmptyFramesCannotRefreshAStaleCandidate() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        frame(&recognizer, [], at: 0.24, device: 2)
        XCTAssertEqual(click(&recognizer, at: 0.26), nil)
    }

    func testSlidingOrLeavingTheCornerCannotRecoverWithoutLift() {
        for (start, moved) in [(point(), point(0.05, 0.02)), (point(), point(0.08, 0.08)),
                               (point(0.095, 0.02), point(0.105, 0.02)),
                               (point(0, 0.02), point(0.025, 0.02))] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [start], at: 0)
            frame(&recognizer, [moved], at: 0.01)
            frame(&recognizer, [start], at: 0.02)
            XCTAssertEqual(click(&recognizer, at: 0.03), nil)
            frame(&recognizer, [], at: 0.04)
            frame(&recognizer, [start], at: 0.05)
            XCTAssertEqual(click(&recognizer, at: 0.06), .mute)
        }
    }

    func testMovementIntoACornerCannotTurnAnExistingTouchIntoAShortcut() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point(0.105, 0.02)], at: 0)
        frame(&recognizer, [point(0.095, 0.02)], at: 0.01)
        XCTAssertEqual(click(&recognizer, at: 0.02), nil)
    }

    func testSmallStationaryMovementInsideTheSameCornerIsAllowed() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        frame(&recognizer, [point(0.03, 0.03)], at: 0.01)
        frame(&recognizer, [point(0.021, 0.021)], at: 0.02)
        XCTAssertEqual(click(&recognizer, at: 0.03), .mute)
    }

    func testChangedContactIdentityBlocksUntilLift() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        frame(&recognizer, [point(id: 2)], at: 0.01)
        frame(&recognizer, [point()], at: 0.02)
        XCTAssertEqual(click(&recognizer, at: 0.03), nil)
        frame(&recognizer, [], at: 0.04)
        frame(&recognizer, [point(id: 2)], at: 0.05)
        XCTAssertEqual(click(&recognizer, at: 0.06), .mute)
    }

    func testMultipleFingersRequireEveryFingerToLift() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 0)
        frame(&recognizer, [point(), point(0.5, 0.5, id: 2)], at: 0.01)
        frame(&recognizer, [point()], at: 0.02)
        XCTAssertEqual(click(&recognizer, at: 0.03), nil)
        frame(&recognizer, [], at: 0.04)
        frame(&recognizer, [point()], at: 0.05)
        XCTAssertEqual(click(&recognizer, at: 0.06), .mute)
    }

    func testMultipleDevicesRequireEveryDeviceToLiftBeforeEitherCanTakeOver() {
        for firstLift in [1, 2] {
            let secondLift = firstLift == 1 ? 2 : 1
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 0)
            frame(&recognizer, [point(0.5, 0.5)], at: 0.01, device: 2)
            XCTAssertEqual(click(&recognizer, at: 0.02), nil)
            frame(&recognizer, [], at: 0.03, device: firstLift)
            frame(&recognizer, [point()], at: 0.04, device: secondLift)
            XCTAssertEqual(click(&recognizer, at: 0.05), nil)
            frame(&recognizer, [], at: 0.06, device: secondLift)
            frame(&recognizer, [point()], at: 0.07, device: firstLift)
            XCTAssertEqual(click(&recognizer, at: 0.08), .mute)
        }
    }

    func testIdleDevicesAndIndependentDeviceClockOriginsDoNotBlockClicks() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [], at: 100, receivedAt: 0, device: 2)
        frame(&recognizer, [point()], at: 1, receivedAt: 0.01)
        frame(&recognizer, [], at: 101, receivedAt: 0.02, device: 2)
        XCTAssertEqual(click(&recognizer, at: 0.03), .mute)
    }

    func testInvalidCoordinatesBlockUntilAValidPhysicalLift() {
        for invalid in [point(.nan, 0.02), point(0.02, .infinity), point(-0.1, 0.02), point(0.02, 1.1)] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 0)
            frame(&recognizer, [invalid], at: 0.01)
            frame(&recognizer, [point()], at: 0.02)
            XCTAssertEqual(click(&recognizer, at: 0.03), nil)
            frame(&recognizer, [], at: 0.04)
            frame(&recognizer, [point()], at: 0.05)
            XCTAssertEqual(click(&recognizer, at: 0.06), .mute)
        }
    }

    func testInvalidFrameClocksIncludingEmptyFramesCannotRearmHeldContacts() {
        for invalid in [Double.nan, .infinity, -1] {
            for invalidHost in [false, true] {
                var recognizer = CornerClickRecognizer()
                frame(&recognizer, [point()], at: 0)
                frame(&recognizer, [], at: invalidHost ? 0.01 : invalid,
                      receivedAt: invalidHost ? invalid : 0.01)
                frame(&recognizer, [point()], at: 0.02)
                XCTAssertEqual(click(&recognizer, at: 0.03), nil)
                frame(&recognizer, [], at: 0.04)
                frame(&recognizer, [point()], at: 0.05)
                XCTAssertEqual(click(&recognizer, at: 0.06), .mute)
            }
        }
    }

    func testReversedDeviceOrHostClockRequiresLift() {
        for reversedHost in [false, true] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 10, receivedAt: 20)
            frame(&recognizer, [point()], at: reversedHost ? 11 : 9,
                  receivedAt: reversedHost ? 19 : 21)
            frame(&recognizer, [point()], at: 12, receivedAt: 22)
            XCTAssertEqual(click(&recognizer, at: 22.01), nil)
            frame(&recognizer, [], at: 13, receivedAt: 23)
            frame(&recognizer, [point()], at: 14, receivedAt: 24)
            XCTAssertEqual(click(&recognizer, at: 24.01), .mute)
        }
    }

    func testInvalidOrReversedClickClockRequiresLift() {
        for invalid in [Double.nan, .infinity, -1, 0.5] {
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 1)
            XCTAssertEqual(click(&recognizer, at: invalid), nil)
            frame(&recognizer, [point()], at: 1.01)
            XCTAssertEqual(click(&recognizer, at: 1.02), nil)
            frame(&recognizer, [], at: 1.03)
            frame(&recognizer, [point()], at: 1.04)
            XCTAssertEqual(click(&recognizer, at: 1.05), .mute)
        }
    }

    func testConfigurationChangeAtFrameOrClickRequiresLift() {
        for changeAtClick in [false, true] {
            var config = configured
            var recognizer = CornerClickRecognizer()
            frame(&recognizer, [point()], at: 0, config: config)
            config.bottomLeft = .lockScreen
            if !changeAtClick { frame(&recognizer, [point()], at: 0.01, config: config) }
            XCTAssertEqual(click(&recognizer, at: 0.02, config: config), nil)
            frame(&recognizer, [point()], at: 0.03, config: config)
            XCTAssertEqual(click(&recognizer, at: 0.04, config: config), nil)
            frame(&recognizer, [], at: 0.05, config: config)
            frame(&recognizer, [point()], at: 0.06, config: config)
            XCTAssertEqual(click(&recognizer, at: 0.07, config: config), .lockScreen)
        }
    }

    func testExplicitCancellationRequiresLiftButIdleCancellationDoesNotSwallowNextTouch() {
        var recognizer = CornerClickRecognizer()
        recognizer.cancelUntilLift()
        frame(&recognizer, [point()], at: 0)
        XCTAssertEqual(click(&recognizer, at: 0.01), .mute)
        frame(&recognizer, [], at: 0.02)
        frame(&recognizer, [point()], at: 0.03)
        recognizer.cancelUntilLift()
        frame(&recognizer, [point()], at: 0.04)
        XCTAssertEqual(click(&recognizer, at: 0.05), nil)
        frame(&recognizer, [], at: 0.06)
        frame(&recognizer, [point()], at: 0.07)
        XCTAssertEqual(click(&recognizer, at: 0.08), .mute)
    }

    func testResetStartsANewMonitoringSessionAndClockOrigin() {
        var recognizer = CornerClickRecognizer()
        frame(&recognizer, [point()], at: 100)
        XCTAssertEqual(click(&recognizer, at: 100.01), .mute)
        recognizer.reset()
        frame(&recognizer, [point()], at: 0)
        XCTAssertEqual(click(&recognizer, at: 0.01), .mute)
    }
}
