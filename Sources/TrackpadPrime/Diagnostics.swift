import AppKit
import Foundation

/// Exported only by an explicit copy or CLI action. No automatic logging.
struct DiagnosticReport: Encodable {
    let schemaVersion = 2
    // A terminal can have different macOS permissions from the installed app.
    let accessibilityScope: String
    let inputCaptureActive: Bool?
    let appVersion: String
    let macOSVersion: String
    let accessibilityGranted: Bool
    let testing: Bool
    let capabilities: [SystemCapabilityStatus]
    let trackpad: TrackpadDiagnostics
    let trackpadProbe: String?
    let network = "Update checks and downloads from GitHub only"
    let persistentGestureLogs = false

    @MainActor init(controls: SystemControls, trackpad: TrackpadDiagnostics, probe: String?, testing: Bool,
                    inputCaptureActive: Bool? = nil) {
        accessibilityScope = inputCaptureActive == nil ? "diagnosticProcess" : "runningApp"
        self.inputCaptureActive = inputCaptureActive
        appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        macOSVersion = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        accessibilityGranted = controls.accessibilityGranted
        self.testing = testing
        capabilities = controls.capabilities
        self.trackpad = trackpad
        trackpadProbe = probe
    }
    var jsonString: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}
