import Foundation
import XCTest
@testable import TrackpadPrimeCore

final class ConfigurationTests: XCTestCase {
    func testFreshAndLegacyDefaultCornersUsePhysicalMuteClicksAtBothBottomCorners() throws {
        let fresh = Configuration()
        XCTAssertEqual(fresh.bottomLeft, .mute)
        XCTAssertEqual(fresh.bottomRight, .mute)
        XCTAssertEqual(fresh.topRight, .none)
        let legacy = Data(#"{"topLeft":"none","topRight":"mute","bottomLeft":"none","bottomRight":"none","requiredModifier":"fn"}"#.utf8)
        let upgraded = try JSONDecoder().decode(Configuration.self, from: legacy)
        XCTAssertEqual(upgraded.bottomLeft, .mute)
        XCTAssertEqual(upgraded.bottomRight, .mute)
        XCTAssertEqual(upgraded.topRight, .none)
        XCTAssertEqual(upgraded.requiredModifier, .fn)
    }

    func testCurrentExplicitCornerAssignmentsAreNeverRemigrated() throws {
        var selected = Configuration()
        selected.topRight = .mute
        selected.bottomLeft = .none
        selected.bottomRight = .none
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: JSONEncoder().encode(selected)), selected)
    }

    func testMissingKeysUseDefaultsWithoutLosingExistingPreferences() throws {
        let config = try JSONDecoder().decode(Configuration.self, from: Data(#"{"enabled":false,"sensitivity":1.5,"topRight":"lockScreen"}"#.utf8))
        XCTAssertEqual(config.enabled, false)
        XCTAssertEqual(config.sensitivity, 1.5)
        XCTAssertEqual(config.topRight, .lockScreen)
        XCTAssertEqual(config.volumeEnabled, true)
        XCTAssertEqual(config.edgeWidth, Configuration().edgeWidth)
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: Data("{}".utf8)), Configuration())
    }

    func testMalformedFieldsFallBackIndividually() throws {
        let source = #"{"enabled":false,"volumeEnabled":"no","brightnessEnabled":null,"edgeWidth":"wide","requiredModifier":"futureKey","haptics":17,"topRight":"unknown","bottomLeft":"showDesktop","unexpected":true}"#
        let config = try JSONDecoder().decode(Configuration.self, from: Data(source.utf8))
        var expected = Configuration()
        expected.enabled = false
        expected.bottomLeft = .showDesktop
        XCTAssertEqual(config, expected)
    }

    func testLegacySavedConfigurationPreservesGesturesAndDefaultsAppPresence() throws {
        // A saved pre-1.2 configuration has no app-presence keys. Upgrading must
        // retain custom gestures instead of replacing the complete document.
        let source = #"{"enabled":false,"volumeEnabled":false,"bottomDoubleTap":true,"swapSides":true,"holdPointer":false,"preciseSliding":true,"edgeWidth":0.1,"sensitivity":1.5,"activeArea":0.5,"requiredModifier":"fn","haptics":"strong","appearance":"dark","topLeft":"previousTrack","topRight":"nextTrack","bottomLeft":"lockScreen","bottomRight":"screenshot"}"#
        let config = try JSONDecoder().decode(Configuration.self, from: Data(source.utf8))
        var expected = Configuration()
        expected.enabled = false
        expected.volumeEnabled = false
        expected.bottomDoubleTap = true
        expected.swapSides = true
        expected.holdPointer = false
        expected.preciseSliding = true
        expected.edgeWidth = 0.1
        expected.sensitivity = 1.5
        expected.activeArea = 0.5
        expected.requiredModifier = .fn
        expected.haptics = .strong
        expected.appearance = .dark
        expected.topLeft = .previousTrack
        expected.topRight = .nextTrack
        expected.bottomLeft = .lockScreen
        expected.bottomRight = .screenshot
        XCTAssertEqual(config, expected)
        XCTAssertEqual(config.showInDock, false)
        XCTAssertEqual(config.showInMenuBar, true)
    }

    func testMalformedAppPresenceFieldsFallBackIndependently() throws {
        for malformed in [#""hidden""#, "1", "null", "[]", "{}"] {
            let invalidDock = "{\"showInDock\":\(malformed),\"showInMenuBar\":false,\"sensitivity\":1.5,\"topRight\":\"lockScreen\"}"
            let invalidMenuBar = "{\"showInDock\":true,\"showInMenuBar\":\(malformed),\"sensitivity\":1.5,\"topRight\":\"lockScreen\"}"
            var expected = Configuration()
            expected.showInMenuBar = false
            expected.sensitivity = 1.5
            expected.topRight = .lockScreen
            XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: Data(invalidDock.utf8)), expected,
                           "Invalid Dock value must preserve a valid hidden menu bar: \(malformed)")
            expected.showInDock = true
            expected.showInMenuBar = true
            XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: Data(invalidMenuBar.utf8)), expected,
                           "Invalid menu-bar value must preserve a valid visible Dock: \(malformed)")
        }
    }

    func testAppPresenceRoundTripsEveryVisibilityCombination() throws {
        for showInDock in [false, true] {
            for showInMenuBar in [false, true] {
                var config = Configuration()
                config.showInDock = showInDock
                config.showInMenuBar = showInMenuBar
                config.requiredModifier = .option
                config.sanitize()
                // Both hidden is supported; sanitation must not turn either
                // setting back on to impose a permanent visible entry point.
                XCTAssertEqual(config.showInDock, showInDock)
                XCTAssertEqual(config.showInMenuBar, showInMenuBar)
                let data = try JSONEncoder().encode(config)
                let encoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                XCTAssertEqual(encoded?["showInDock"] as? Bool, showInDock)
                XCTAssertEqual(encoded?["showInMenuBar"] as? Bool, showInMenuBar)
                XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: data), config)
            }
        }
    }

    func testDecodedNumericSettingsAreClamped() throws {
        let config = try JSONDecoder().decode(Configuration.self, from: Data(#"{"edgeWidth":500,"sensitivity":-10,"activeArea":0}"#.utf8))
        XCTAssertEqual(config.edgeWidth, 0.14)
        XCTAssertEqual(config.sensitivity, 0.5)
        XCTAssertEqual(config.activeArea, 0.25)
    }

    func testDecoderNonfiniteNumbersAreSanitized() throws {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        let config = try decoder.decode(Configuration.self, from: Data(#"{"edgeWidth":"NaN","sensitivity":"Infinity","activeArea":"-Infinity"}"#.utf8))
        XCTAssertEqual(config, Configuration())
    }

    func testMalformedDocumentsDoNotMasqueradeAsValidSettings() {
        for text in ["null", "[]", "true", "{broken", ""] {
            XCTAssertThrowsError(try JSONDecoder().decode(Configuration.self, from: Data(text.utf8)))
        }
    }

    func testAllPreferencesSurviveEncodingRoundTrip() throws {
        var config = Configuration()
        config.enabled = false
        config.volumeEnabled = false
        config.brightnessEnabled = false
        config.keyboardEnabled = false
        config.mediaEnabled = false
        config.bottomDoubleTap = true
        config.cornersEnabled = false
        config.swapSides = true
        config.holdPointer = false
        config.preciseSliding = true
        config.edgeWidth = 0.1
        config.sensitivity = 1.5
        config.activeArea = 0.5
        config.requiredModifier = .fn
        config.haptics = .strong
        config.appearance = .dark
        config.showInDock = true
        config.showInMenuBar = false
        config.topLeft = .previousTrack
        config.topRight = .nextTrack
        config.bottomLeft = .lockScreen
        config.bottomRight = .screenshot
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self, from: data), config)
    }
}
