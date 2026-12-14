import Foundation

public enum ControlKind: String, Codable, CaseIterable, Sendable {
    case volume, brightness, keyboardLight
    public var title: String {
        switch self { case .volume: return "Sound"; case .brightness: return "Display"; case .keyboardLight: return "Keyboard" }
    }
    public var symbol: String {
        switch self { case .volume: return "speaker.wave.2.fill"; case .brightness: return "sun.max.fill"; case .keyboardLight: return "light.max" }
    }
}
public enum Edge: String, Codable, CaseIterable, Sendable { case left, right, top, bottom }
public enum Corner: String, Codable, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
    public var title: String {
        switch self { case .topLeft: return "Top left"; case .topRight: return "Top right"; case .bottomLeft: return "Bottom left"; case .bottomRight: return "Bottom right" }
    }
}
public enum ShortcutAction: String, Codable, CaseIterable, Sendable {
    case none, mute, playPause, nextTrack, previousTrack, missionControl, showDesktop, launchpad, lockScreen, screenshot
    public var title: String {
        switch self {
        case .none: return "No action"
        case .mute: return "Mute / unmute"
        case .playPause: return "Play / pause"
        case .nextTrack: return "Next track"
        case .previousTrack: return "Previous track"
        case .missionControl: return "Mission Control"
        case .showDesktop: return "Show desktop"
        case .launchpad: return "Applications"
        case .lockScreen: return "Lock screen"
        case .screenshot: return "Screenshot controls"
        }
    }
}
public enum HapticStrength: String, Codable, CaseIterable, Sendable { case off, light, medium, strong }
public enum RequiredModifier: String, Codable, CaseIterable, Sendable {
    case none, option, fn
    public var title: String { switch self { case .none: return "None"; case .option: return "Option ⌥"; case .fn: return "Fn / 🌐" } }
}
public enum Appearance: String, Codable, CaseIterable, Sendable { case system, light, dark }

public struct Configuration: Codable, Equatable, Sendable {
    public var enabled = true
    public var volumeEnabled = true
    public var brightnessEnabled = true
    public var keyboardEnabled = true
    public var mediaEnabled = true
    public var bottomDoubleTap = false
    public var cornersEnabled = true
    public var swapSides = false
    public var holdPointer = true
    public var preciseSliding = false
    public var edgeWidth = 0.065
    public var sensitivity = 1.0
    public var activeArea = 1.0
    public var requiredModifier: RequiredModifier = .none
    public var haptics: HapticStrength = .light
    public var appearance: Appearance = .system
    public var showInDock = false
    public var showInMenuBar = true
    public var topLeft: ShortcutAction = .none
    public var topRight: ShortcutAction = .none
    public var bottomLeft: ShortcutAction = .mute
    public var bottomRight: ShortcutAction = .mute
    public var checkForUpdates = true
    public var installUpdatesAutomatically = true
    private var cornerClickVersion = 1
    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, volumeEnabled, brightnessEnabled, keyboardEnabled, mediaEnabled, bottomDoubleTap
        case cornersEnabled, swapSides, holdPointer, preciseSliding, edgeWidth, sensitivity, activeArea
        case requiredModifier, haptics, appearance, showInDock, showInMenuBar
        case topLeft, topRight, bottomLeft, bottomRight, cornerClickVersion
        case checkForUpdates, installUpdatesAutomatically
    }

    /// Keep valid preferences when an older version omitted a key or one value is corrupt.
    public init(from decoder: Decoder) throws {
        self.init()
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? values.decode(Bool.self, forKey: .enabled)) ?? enabled
        volumeEnabled = (try? values.decode(Bool.self, forKey: .volumeEnabled)) ?? volumeEnabled
        brightnessEnabled = (try? values.decode(Bool.self, forKey: .brightnessEnabled)) ?? brightnessEnabled
        keyboardEnabled = (try? values.decode(Bool.self, forKey: .keyboardEnabled)) ?? keyboardEnabled
        mediaEnabled = (try? values.decode(Bool.self, forKey: .mediaEnabled)) ?? mediaEnabled
        bottomDoubleTap = (try? values.decode(Bool.self, forKey: .bottomDoubleTap)) ?? bottomDoubleTap
        cornersEnabled = (try? values.decode(Bool.self, forKey: .cornersEnabled)) ?? cornersEnabled
        swapSides = (try? values.decode(Bool.self, forKey: .swapSides)) ?? swapSides
        holdPointer = (try? values.decode(Bool.self, forKey: .holdPointer)) ?? holdPointer
        preciseSliding = (try? values.decode(Bool.self, forKey: .preciseSliding)) ?? preciseSliding
        edgeWidth = (try? values.decode(Double.self, forKey: .edgeWidth)) ?? edgeWidth
        sensitivity = (try? values.decode(Double.self, forKey: .sensitivity)) ?? sensitivity
        activeArea = (try? values.decode(Double.self, forKey: .activeArea)) ?? activeArea
        requiredModifier = (try? values.decode(RequiredModifier.self, forKey: .requiredModifier)) ?? requiredModifier
        haptics = (try? values.decode(HapticStrength.self, forKey: .haptics)) ?? haptics
        appearance = (try? values.decode(Appearance.self, forKey: .appearance)) ?? appearance
        showInDock = (try? values.decode(Bool.self, forKey: .showInDock)) ?? showInDock
        showInMenuBar = (try? values.decode(Bool.self, forKey: .showInMenuBar)) ?? showInMenuBar
        topLeft = (try? values.decode(ShortcutAction.self, forKey: .topLeft)) ?? topLeft
        topRight = (try? values.decode(ShortcutAction.self, forKey: .topRight)) ?? topRight
        bottomLeft = (try? values.decode(ShortcutAction.self, forKey: .bottomLeft)) ?? bottomLeft
        bottomRight = (try? values.decode(ShortcutAction.self, forKey: .bottomRight)) ?? bottomRight
        checkForUpdates = (try? values.decode(Bool.self, forKey: .checkForUpdates)) ?? checkForUpdates
        installUpdatesAutomatically = (try? values.decode(Bool.self, forKey: .installUpdatesAutomatically)) ?? installUpdatesAutomatically
        // Move only the untouched legacy preset. Keep every custom assignment.
        if !values.contains(.cornerClickVersion), topLeft == .none, topRight == .mute,
           bottomLeft == .none, bottomRight == .none {
            topRight = .none; bottomLeft = .mute; bottomRight = .mute
        }
        sanitize()
    }

    public func allows(_ modifiers: Modifiers) -> Bool {
        requiredModifier == .none || (requiredModifier == .option && modifiers.option)
            || (requiredModifier == .fn && modifiers.fn)
    }

    public func action(for corner: Corner) -> ShortcutAction {
        switch corner { case .topLeft: return topLeft; case .topRight: return topRight; case .bottomLeft: return bottomLeft; case .bottomRight: return bottomRight }
    }
    public func control(for edge: Edge) -> ControlKind? {
        switch edge { case .left: return swapSides ? .volume : .brightness; case .right: return swapSides ? .brightness : .volume; case .top: return .keyboardLight; case .bottom: return nil }
    }
    public func isEnabled(_ edge: Edge) -> Bool {
        guard let control = control(for: edge) else { return mediaEnabled }
        switch control { case .volume: return volumeEnabled; case .brightness: return brightnessEnabled; case .keyboardLight: return keyboardEnabled }
    }
    public mutating func sanitize() {
        edgeWidth = edgeWidth.isFinite ? min(0.14, max(0.025, edgeWidth)) : 0.065
        sensitivity = sensitivity.isFinite ? min(2, max(0.5, sensitivity)) : 1
        activeArea = activeArea.isFinite ? min(1, max(0.25, activeArea)) : 1
    }
}
