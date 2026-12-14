import XCTest
@testable import TrackpadPrimeCore

final class GestureRecognizerTests: XCTestCase {
    private let defaults = Configuration()

    private func contact(_ x: Double, _ y: Double, id: Int = 1) -> Contact {
        Contact(id: id, x: x, y: y)
    }

    @discardableResult
    private func frame(_ recognizer: inout GestureRecognizer, _ contacts: [Contact], at time: Double,
                       config: Configuration = Configuration(), modifiers: Modifiers = Modifiers()) -> [GestureEvent] {
        recognizer.process(contacts: contacts, time: time, configuration: config, modifiers: modifiers)
    }

    private func tap(_ recognizer: inout GestureRecognizer, at point: Contact, time: Double,
                     config: Configuration = Configuration(), duration: Double = 0.05) -> [GestureEvent] {
        XCTAssertEqual(frame(&recognizer, [point], at: time, config: config), [])
        return frame(&recognizer, [], at: time + duration, config: config)
    }

    func testEachControlStartsAtItsEdgeAndUsesTheCorrectAxis() {
        let cases: [(Contact, Contact, Edge, ControlKind, Int)] = [
            (contact(0.02, 0.4), contact(0.02, 0.48), .left, .brightness, 1),
            (contact(0.98, 0.4), contact(0.98, 0.32), .right, .volume, -1),
            (contact(0.4, 0.98), contact(0.48, 0.98), .top, .keyboardLight, 1)
        ]
        for (start, end, edge, control, direction) in cases {
            var recognizer = GestureRecognizer()
            XCTAssertEqual(frame(&recognizer, [start], at: 0), [])
            XCTAssertEqual(frame(&recognizer, [end], at: 0.1), [
                .began(edge), .adjust(control, direction: direction, fine: false),
                .adjust(control, direction: direction, fine: false)
            ])
            XCTAssertEqual(frame(&recognizer, [], at: 0.2), [.ended])
        }
    }

    func testCenterToEdgeMovementNeverStartsAControl() {
        var recognizer = GestureRecognizer()
        for (index, point) in [contact(0.5, 0.5), contact(0.98, 0.5), contact(0.98, 0.8)].enumerated() {
            XCTAssertEqual(frame(&recognizer, [point], at: Double(index) * 0.1), [])
        }
        XCTAssertEqual(frame(&recognizer, [], at: 0.4), [])
    }

    func testPerpendicularMovementPermanentlyCancelsThatTouch() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.02, 0.4)], at: 0)
        XCTAssertEqual(frame(&recognizer, [contact(0.1, 0.4)], at: 0.1), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.7)], at: 0.2), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.3), [])
    }

    func testSmallMovementWaitsForActivationAndAccumulatesSteps() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.319)], at: 0.1), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.2), [
            .began(.right), .adjust(.volume, direction: 1, fine: false)
        ])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.349)], at: 0.3), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.38)], at: 0.4), [
            .adjust(.volume, direction: 1, fine: false)
        ])
    }

    func testSecondFingerEndsControlAndBlocksUntilEveryFingerLifts() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.1).first, .began(.right))
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34), contact(0.5, 0.5, id: 2)], at: 0.2), [.ended])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.3), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.6)], at: 0.4), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.5), [])
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.6)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.7).first, .began(.right))
    }

    func testStartingWithMultipleFingersCannotBecomeAnEdgeGestureWithoutLift() {
        var recognizer = GestureRecognizer()
        XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.4), contact(0.3, 0.4, id: 2)], at: 0), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.4)], at: 0.1), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.6)], at: 0.2), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.3), [])
    }

    func testRequiredModifiersMustBeHeldAtStartAndThroughoutGesture() {
        for (required, held) in [(RequiredModifier.option, Modifiers(option: true)), (.fn, Modifiers(fn: true))] {
            var config = defaults
            config.requiredModifier = required
            var recognizer = GestureRecognizer()
            XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.3)], at: 0, config: config), [])
            XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.4)], at: 0.1, config: config, modifiers: held), [])
            frame(&recognizer, [], at: 0.2, config: config, modifiers: held)
            frame(&recognizer, [contact(0.02, 0.3)], at: 0.3, config: config, modifiers: held)
            XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.34)], at: 0.4, config: config, modifiers: held).first, .began(.left))
            XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.4)], at: 0.5, config: config), [.ended])
            XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.6)], at: 0.6, config: config, modifiers: held), [])
            XCTAssertEqual(frame(&recognizer, [], at: 0.7, config: config, modifiers: held), [])
        }
    }

    func testDisablingRecognitionEndsActiveGestureAndRequiresLift() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        frame(&recognizer, [contact(0.98, 0.4)], at: 0.1)
        var disabled = defaults
        disabled.enabled = false
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5)], at: 0.2, config: disabled), [.ended])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.6)], at: 0.3), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.4), [])
    }

    func testDisabledControlsDoNotActivate() {
        var config = defaults
        config.volumeEnabled = false
        config.brightnessEnabled = false
        config.keyboardEnabled = false
        config.mediaEnabled = false
        for (start, end) in [
            (contact(0.02, 0.4), contact(0.02, 0.6)),
            (contact(0.98, 0.4), contact(0.98, 0.6)),
            (contact(0.4, 0.98), contact(0.6, 0.98)),
            (contact(0.4, 0.02), contact(0.6, 0.02))
        ] {
            var recognizer = GestureRecognizer()
            frame(&recognizer, [start], at: 0, config: config)
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            XCTAssertEqual(frame(&recognizer, [end], at: 0.1, config: config), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            XCTAssertEqual(frame(&recognizer, [], at: 0.2, config: config), [])
        }
    }

    func testActiveAreaRestrictsSideStartsButNotTheTopEdge() {
        var config = defaults
        config.activeArea = 0.5
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.7)], at: 0, config: config)
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.1, config: config), [])
        frame(&recognizer, [], at: 0.2, config: config)
        frame(&recognizer, [contact(0.98, 0.4)], at: 0.3, config: config)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.48)], at: 0.4, config: config).first, .began(.right))
        frame(&recognizer, [], at: 0.5, config: config)
        frame(&recognizer, [contact(0.4, 0.98)], at: 0.6, config: config)
        XCTAssertEqual(frame(&recognizer, [contact(0.48, 0.98)], at: 0.7, config: config).first, .began(.top))
    }

    func testRawCornerTapsNeverPerformPhysicalClickShortcuts() {
        var config = defaults
        config.topLeft = .missionControl
        config.topRight = .mute
        config.bottomLeft = .showDesktop
        config.bottomRight = .lockScreen
        for point in [contact(0.02, 0.98), contact(0.98, 0.98), contact(0.02, 0.02), contact(0.98, 0.02)] {
            var recognizer = GestureRecognizer()
            XCTAssertEqual(tap(&recognizer, at: point, time: 0, config: config), [])
            XCTAssertEqual(tap(&recognizer, at: point, time: 0.15, config: config), [])
            XCTAssertEqual(tap(&recognizer, at: point, time: 0.3, config: config), [])
        }
    }

    func testExpiredBottomTapDoesNotFormDoubleTap() {
        var config = defaults
        config.bottomDoubleTap = true
        var recognizer = GestureRecognizer()
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0, config: config), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.7, config: config), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 1.3, config: config), [])
    }

    func testLongPressAndMovingContactDoNotCountAsBottomTaps() {
        var config = defaults
        config.bottomDoubleTap = true
        var recognizer = GestureRecognizer()
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0, config: config, duration: 0.3), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.35, config: config), [])
        frame(&recognizer, [contact(0.5, 0.02)], at: 0.45, config: config)
        XCTAssertEqual(frame(&recognizer, [contact(0.52, 0.04)], at: 0.5, config: config), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.55, config: config), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.6, config: config), [])
    }

    func testBottomCornerTapsNeverTriggerOptionalBottomAction() {
        var config = defaults
        config.bottomDoubleTap = true
        for point in [contact(0.05, 0.02), contact(0.95, 0.02)] {
            var recognizer = GestureRecognizer()
            XCTAssertEqual(tap(&recognizer, at: point, time: 0, config: config), [])
            XCTAssertEqual(tap(&recognizer, at: point, time: 0.15, config: config), [])
        }
    }

    func testBottomDoubleTapIsOptIn() {
        for enabled in [false, true] {
            var config = defaults
            config.bottomDoubleTap = enabled
            var recognizer = GestureRecognizer()
            XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0, config: config), [])
            XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.15, config: config), enabled ? [.shortcut(.playPause)] : [])
        }
    }

    func testBottomDoubleTapCanBeEnabledIndependentlyOfMediaSwipes() {
        var config = defaults
        config.mediaEnabled = false
        config.bottomDoubleTap = true
        var recognizer = GestureRecognizer()
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0, config: config), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.15, config: config), [.shortcut(.playPause)])
    }

    func testMediaSwipesRequireDeliberateMovementAndFireOnlyOnce() {
        for (direction, action) in [(1.0, ShortcutAction.nextTrack), (-1.0, .previousTrack)] {
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.5, 0.02)], at: 0)
            XCTAssertEqual(frame(&recognizer, [contact(0.5 + 0.08 * direction, 0.02)], at: 0.1), [])
            XCTAssertEqual(frame(&recognizer, [contact(0.5 + 0.15 * direction, 0.02)], at: 0.2), [.began(.bottom), .shortcut(action)])
            XCTAssertEqual(frame(&recognizer, [contact(0.5 + 0.35 * direction, 0.02)], at: 0.3), [])
            XCTAssertEqual(frame(&recognizer, [contact(0.5, 0.02)], at: 0.4), [])
            XCTAssertEqual(frame(&recognizer, [], at: 0.5), [.ended])
        }
    }

    func testFineAdjustmentUsesPreferenceOrBothShiftAndOption() {
        let cases: [(Bool, Modifiers, Bool)] = [
            (false, Modifiers(), false), (true, Modifiers(), true),
            (false, Modifiers(option: true, shift: true), true),
            (false, Modifiers(option: true), false), (false, Modifiers(shift: true), false)
        ]
        for (precise, modifiers, expectedFine) in cases {
            var config = defaults
            config.preciseSliding = precise
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0, config: config, modifiers: modifiers)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.1, config: config, modifiers: modifiers), [
                .began(.right), .adjust(.volume, direction: 1, fine: expectedFine)
            ])
        }
    }

    func testSwappingSidesMovesControlsAndTheirEnabledSettings() {
        var config = defaults
        config.swapSides = true
        config.brightnessEnabled = false
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.02, 0.3)], at: 0, config: config)
        XCTAssertEqual(frame(&recognizer, [contact(0.02, 0.34)], at: 0.1, config: config), [
            .began(.left), .adjust(.volume, direction: 1, fine: false)
        ])
        frame(&recognizer, [], at: 0.2, config: config)
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.3, config: config)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.4, config: config), [])
    }

    func testSensitivityChangesStepCountAndCapsOneFrame() {
        for (sensitivity, count) in [(0.5, 2), (1.0, 4), (2.0, 8), (Double.nan, 4), (20.0, 8)] {
            var config = defaults
            config.sensitivity = sensitivity
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0, config: config)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.441)], at: 0.1, config: config),
                           [.began(.right)] + Array(repeating: .adjust(.volume, direction: 1, fine: false), count: count))
        }
    }

    func testResetEmitsOneEndOnlyForAnActiveGesture() {
        var recognizer = GestureRecognizer()
        XCTAssertEqual(recognizer.reset(), [])
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        XCTAssertEqual(recognizer.reset(), [])
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.1)
        frame(&recognizer, [contact(0.98, 0.34)], at: 0.2)
        XCTAssertEqual(recognizer.reset(), [.ended])
        XCTAssertEqual(recognizer.reset(), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.3), [])
    }

    func testMalformedContactsReleasePointerAndBlockUntilLift() {
        for malformed in [contact(.nan, 0.4), contact(0.98, .infinity), contact(-0.1, 0.4), contact(0.98, 1.1),
                          contact(.greatestFiniteMagnitude, -.greatestFiniteMagnitude)] {
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0)
            frame(&recognizer, [contact(0.98, 0.34)], at: 0.1)
            XCTAssertEqual(frame(&recognizer, [malformed], at: 0.2), [.ended])
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.3), [])
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.6)], at: 0.4), [])
            XCTAssertEqual(frame(&recognizer, [], at: 0.5), [])
            frame(&recognizer, [contact(0.98, 0.3)], at: 0.6)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.7).first, .began(.right))
        }
    }

    func testChangedContactIdentityCannotContinueOrRestartGesture() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        frame(&recognizer, [contact(0.98, 0.34)], at: 0.1)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4, id: 2)], at: 0.2), [.ended])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5, id: 2)], at: 0.3), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.4), [])
    }

    func testInvalidTimestampsReleaseAnActiveGestureAndBlockUntilLift() {
        for invalidTime in [Double.nan, Double.infinity, -1] {
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0)
            frame(&recognizer, [contact(0.98, 0.34)], at: 0.1)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: invalidTime), [.ended])
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5)], at: 0.3), [])
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.6)], at: 0.4), [])
            XCTAssertEqual(frame(&recognizer, [], at: 0.5), [])
            frame(&recognizer, [contact(0.98, 0.3)], at: 0.6)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.7).first, .began(.right))
        }
    }

    func testTimeGoingBackwardsSinceLastFrameCancelsUntilLift() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 1).first, .began(.right))
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.5), [.ended])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5)], at: 0.6), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.6)], at: 0.7), [])
        XCTAssertEqual(frame(&recognizer, [], at: 0.8), [])
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.9)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 1).first, .began(.right))
    }

    func testEmptyFrameWithEarlierTimestampReleasesAndRearmsGesture() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        frame(&recognizer, [contact(0.98, 0.34)], at: 1)
        XCTAssertEqual(frame(&recognizer, [], at: 0.5), [.ended])
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.6)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.7).first, .began(.right))
    }

    func testResetAllowsANewTimestampOrigin() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 100)
        frame(&recognizer, [contact(0.98, 0.34)], at: 101)
        XCTAssertEqual(recognizer.reset(), [.ended])
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.1).first, .began(.right))
    }

    func testConfigurationSanitizesNonfiniteAndOutOfRangeValues() {
        var config = defaults
        config.edgeWidth = .nan
        config.sensitivity = .infinity
        config.activeArea = -.infinity
        config.sanitize()
        XCTAssertEqual(config.edgeWidth, 0.065)
        XCTAssertEqual(config.sensitivity, 1)
        XCTAssertEqual(config.activeArea, 1)
        config.edgeWidth = 0
        config.sensitivity = 10
        config.activeArea = -1
        config.sanitize()
        XCTAssertEqual(config.edgeWidth, 0.025)
        XCTAssertEqual(config.sensitivity, 2)
        XCTAssertEqual(config.activeArea, 0.25)
    }

    func testChangingSettingsDuringGestureReleasesAndRequiresLift() {
        let mutations: [(inout Configuration) -> Void] = [
            { $0.swapSides = true }, { $0.volumeEnabled = false }, { $0.edgeWidth = 0.1 },
            { $0.sensitivity = 2 }, { $0.activeArea = 0.25 }, { $0.preciseSliding = true }
        ]
        for mutate in mutations {
            var recognizer = GestureRecognizer()
            var config = defaults
            frame(&recognizer, [contact(0.98, 0.3)], at: 0, config: config)
            frame(&recognizer, [contact(0.98, 0.34)], at: 0.1, config: config)
            mutate(&config)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.2, config: config), [.ended])
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5)], at: 0.3, config: config), [])
            XCTAssertEqual(frame(&recognizer, [], at: 0.4, config: config), [])
        }
    }

    func testSettingsChangesCannotConvertAnExistingTouchOrOldTap() {
        var recognizer = GestureRecognizer()
        var config = defaults
        config.edgeWidth = 0.025
        config.bottomDoubleTap = true
        frame(&recognizer, [contact(0.95, 0.3)], at: 0, config: config)
        config.edgeWidth = 0.14
        XCTAssertEqual(frame(&recognizer, [contact(0.95, 0.4)], at: 0.1, config: config), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.95, 0.5)], at: 0.2, config: config), [])
        frame(&recognizer, [], at: 0.3, config: config)
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.4, config: config), [])
        config.sensitivity = 2
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.55, config: config), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.7, config: config), [.shortcut(.playPause)])
    }

    func testUntrustedConfigurationIsSanitizedBeforeRecognition() {
        for width in [Double.nan, Double.infinity, 200] {
            var recognizer = GestureRecognizer()
            var config = defaults
            config.edgeWidth = width
            config.activeArea = .nan
            config.sensitivity = .nan
            frame(&recognizer, [contact(0.5, 0.5)], at: 0, config: config)
            XCTAssertEqual(frame(&recognizer, [contact(0.5, 0.7)], at: 0.1, config: config), [])
            frame(&recognizer, [], at: 0.2, config: config)
            frame(&recognizer, [contact(0.98, 0.3)], at: 0.3, config: config)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.4, config: config), [
                .began(.right), .adjust(.volume, direction: 1, fine: false)
            ])
        }
    }

    func testLargeMovementDoesNotQueueChangesWhileStationaryOrAfterReversal() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.1)], at: 0)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.81)], at: 0.1),
                       [.began(.right)] + Array(repeating: .adjust(.volume, direction: 1, fine: false), count: 8))
        for time in [0.2, 0.3, 0.4] {
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.81)], at: time), [])
        }
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.76)], at: 0.5), [.adjust(.volume, direction: -1, fine: false)])
    }

    func testExplicitCancellationPreservesLiftRequirementAndClearsPendingTap() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0)
        frame(&recognizer, [contact(0.98, 0.34)], at: 0.1)
        XCTAssertEqual(recognizer.cancelUntilLift(), [.ended])
        XCTAssertEqual(recognizer.cancelUntilLift(), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0.2), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5)], at: 0.3), [])
        frame(&recognizer, [], at: 0.4)
        var config = defaults
        config.bottomDoubleTap = true
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.5, config: config), [])
        XCTAssertEqual(recognizer.cancelUntilLift(), [])
        XCTAssertEqual(tap(&recognizer, at: contact(0.5, 0.02), time: 0.65, config: config), [])
    }

    func testNegativeInitialTimestampCannotStartATouch() {
        var recognizer = GestureRecognizer()
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.3)], at: -1), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.4)], at: 0), [])
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.5)], at: 0.1), [])
        frame(&recognizer, [], at: 0.2)
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.3)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.4).first, .began(.right))
    }

    func testEligibleFirstContactRequestsHoldBeforeAnyControlAction() {
        for start in [contact(0.02, 0.4), contact(0.98, 0.4), contact(0.4, 0.98), contact(0.4, 0.02)] {
            var recognizer = GestureRecognizer()
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            XCTAssertEqual(frame(&recognizer, [start], at: 0), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, true)
            XCTAssertEqual(frame(&recognizer, [start], at: 0.1), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, true)
            XCTAssertEqual(frame(&recognizer, [], at: 0.2), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
        }
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.5, 0.5)], at: 0)
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
    }

    func testSmallVolumeMovementStaysHeldUntilActivation() {
        var recognizer = GestureRecognizer()
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.3)], at: 0), [])
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.319)], at: 0.1), [])
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.34)], at: 0.2), [
            .began(.right), .adjust(.volume, direction: 1, fine: false)
        ])
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
    }

    func testPerpendicularRejectionReleasesCandidateAndCannotReacquireWithoutLift() {
        var recognizer = GestureRecognizer()
        frame(&recognizer, [contact(0.98, 0.4)], at: 0)
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
        XCTAssertEqual(frame(&recognizer, [contact(0.90, 0.4)], at: 0.1), [])
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.6)], at: 0.2), [])
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
        frame(&recognizer, [], at: 0.3)
        frame(&recognizer, [contact(0.98, 0.4)], at: 0.4)
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
    }

    func testCandidateRequiresModifierFromStartAndReleasesWhenKeyIsReleased() {
        for (required, held) in [(RequiredModifier.option, Modifiers(option: true)), (.fn, Modifiers(fn: true))] {
            var config = defaults
            config.requiredModifier = required
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0, config: config)
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            frame(&recognizer, [contact(0.98, 0.31)], at: 0.1, config: config, modifiers: held)
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            frame(&recognizer, [], at: 0.2, config: config, modifiers: held)
            frame(&recognizer, [contact(0.98, 0.3)], at: 0.3, config: config, modifiers: held)
            XCTAssertEqual(recognizer.pointerHoldRequested, true)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.31)], at: 0.4, config: config), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            frame(&recognizer, [contact(0.98, 0.32)], at: 0.5, config: config, modifiers: held)
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
        }
    }

    func testMalformedOrChangedCandidateReleasesBeforeActivation() {
        for invalid in [
            [contact(0.98, 0.3), contact(0.5, 0.5, id: 2)],
            [contact(.nan, 0.3)], [contact(0.98, 0.31, id: 2)]
        ] {
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0)
            XCTAssertEqual(recognizer.pointerHoldRequested, true)
            XCTAssertEqual(frame(&recognizer, invalid, at: 0.1), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
            frame(&recognizer, [contact(0.98, 0.31)], at: 0.2)
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
        }
        for invalidTime in [Double.nan, Double.infinity, -1, 0.05] {
            var recognizer = GestureRecognizer()
            frame(&recognizer, [contact(0.98, 0.3)], at: 0.1)
            XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.31)], at: invalidTime), [])
            XCTAssertEqual(recognizer.pointerHoldRequested, false)
        }
    }

    func testCandidateCancellationSettingsAndResetReleaseHold() {
        var recognizer = GestureRecognizer()
        var config = defaults
        frame(&recognizer, [contact(0.98, 0.3)], at: 0, config: config)
        config.holdPointer = false
        XCTAssertEqual(frame(&recognizer, [contact(0.98, 0.31)], at: 0.1, config: config), [])
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
        frame(&recognizer, [], at: 0.2, config: config)
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.3, config: config)
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
        XCTAssertEqual(recognizer.cancelUntilLift(), [])
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
        frame(&recognizer, [contact(0.98, 0.31)], at: 0.4, config: config)
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
        _ = recognizer.reset()
        frame(&recognizer, [contact(0.98, 0.3)], at: 0.5, config: config)
        XCTAssertEqual(recognizer.pointerHoldRequested, true)
        _ = recognizer.reset()
        XCTAssertEqual(recognizer.pointerHoldRequested, false)
    }
}
