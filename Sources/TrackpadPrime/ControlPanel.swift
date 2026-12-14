import AppKit
import SwiftUI
import TrackpadPrimeCore

// App-owned preview overrides exercise our accessibility fallbacks without
// changing the user's read-only macOS accessibility preferences.
struct PreviewAccessibilityOptions {
    var reduceTransparency = false
    var increasedContrast = false
}
private struct PreviewAccessibilityKey: EnvironmentKey {
    static let defaultValue = PreviewAccessibilityOptions()
}
extension EnvironmentValues {
    var previewAccessibilityOptions: PreviewAccessibilityOptions {
        get { self[PreviewAccessibilityKey.self] }
        set { self[PreviewAccessibilityKey.self] = newValue }
    }
}

enum PanelTab: String, CaseIterable {
    case controls = "Controls", gestures = "Gestures", general = "General", status = "Status", privacy = "Privacy"
    var shortcut: KeyEquivalent {
        switch self { case .controls: return "1"; case .gestures: return "2"; case .general: return "3"; case .status: return "4"; case .privacy: return "5" }
    }
}

struct ControlPanel: View {
    @ObservedObject var model: AppModel
    var openWindow: (() -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.previewAccessibilityOptions) private var previewAccessibility
    private var reduceTransparency: Bool { systemReduceTransparency || previewAccessibility.reduceTransparency }

    var body: some View {
        VStack(spacing: 0) {
            header
            navigation.padding(.horizontal, 20).padding(.bottom, 16)
            ScrollView {
                VStack(spacing: 14) {
                    switch model.selectedTab {
                    case .controls: controlsContent
                    case .gestures: gestureContent
                    case .general: generalContent
                    case .status: statusContent
                    case .privacy: privacyContent
                    }
                }.padding(.horizontal, 20).padding(.bottom, 18)
            }
            .id(model.selectedTab) // Each pane opens at its own top, never the previous scroll offset.
            .accessibilityIdentifier("panel-content")
            footer
        }
        .frame(minWidth: 400, idealWidth: 420, maxWidth: .infinity, minHeight: 600, idealHeight: 730, maxHeight: .infinity)
        .background(panelBackground)
        .preferredColorScheme(model.colorScheme)
        .onDisappear { model.setTesting(false) }
    }

    private var header: some View {
        HStack(spacing: 11) {
            appIcon
            VStack(alignment: .leading, spacing: 4) {
                Text("Trackpad Prime").font(.system(size: 21, weight: .semibold))
                Label {
                    Text(model.status).font(.system(size: 12))
                } icon: { Circle().fill(model.statusColor).frame(width: 6, height: 6) }
                .foregroundStyle(.secondary).accessibilityElement(children: .combine)
                .accessibilityIdentifier("monitoring-status")
            }
            Spacer(minLength: 8)
            Toggle("Enable edge gestures", isOn: $model.configuration.enabled)
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .help("Pause or resume edge gestures. Sliders still work while gestures are paused.")
                .disabled(model.testing)
                .accessibilityIdentifier("enable-gestures")
        }.padding(.horizontal, 20).padding(.top, openWindow == nil ? 34 : 20).padding(.bottom, 18)
    }

    @ViewBuilder private var appIcon: some View {
        if let image = NSImage(named: "AppIconArtwork") {
            Image(nsImage: image).resizable().interpolation(.high)
                .scaledToFit().frame(width: 40, height: 40).accessibilityHidden(true)
        } else {
            // A raw `swift run` executable has no app-bundle image resources.
            Image(systemName: "rectangle.and.hand.point.up.left")
                .font(.system(size: 24, weight: .medium)).foregroundStyle(.blue)
                .frame(width: 40, height: 40).background(.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
        }
    }

    private var navigation: some View {
        // A shared GlassEffectContainer blends the selected tint into its
        // neighbors. Each button paints only within its own rounded segment.
        HStack(spacing: 2) {
            ForEach(PanelTab.allCases, id: \.self) { tab in
                let selected = model.selectedTab == tab
                Button { model.selectedTab = tab } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PanelTabStyle(selected: selected))
                .keyboardShortcut(tab.shortcut, modifiers: .command)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("tab-\(tab.rawValue.lowercased())")
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel")
    }
    @ViewBuilder private var panelBackground: some View {
        if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
        else if #available(macOS 26.0, *), openWindow != nil {
            // NSPopover supplies its own system Liquid Glass. Do not cover it with another effect view.
            Color.clear
        } else if openWindow == nil { Color(nsColor: .windowBackgroundColor) }
        else { LegacyPanelMaterial() }
    }

    private var controlsContent: some View {
        Group {
            if let error = model.errorMessage { errorBanner(error) }
            if !model.accessibilityGranted { permissionCard }
            else if !model.isReady && model.configuration.enabled && (!model.isPreview || model.previewScenario == .unavailable) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "rectangle.slash").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.captureUnavailable ? "Restoring input capture" : "Connect a trackpad to use gestures")
                            .font(.system(size: 12, weight: .semibold))
                        Text(model.captureUnavailable ? "macOS paused click capture. Trackpad Prime retries automatically." : "The controls below still work when supported.")
                            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Reconnect") { model.reconnect() }.buttonStyle(.link)
                    }
                    Spacer(minLength: 0)
                }.card(padding: 13)
            }
            levelControl(.brightness, value: model.brightness, enabled: $model.configuration.brightnessEnabled,
                         edge: model.configuration.swapSides ? "Right edge" : "Left edge", writable: model.canSetBrightness, set: model.setBrightness)
            levelControl(.volume, value: model.volume, enabled: $model.configuration.volumeEnabled,
                         edge: model.configuration.swapSides ? "Left edge" : "Right edge", writable: model.canSetVolume, set: model.setVolume)
            HStack(spacing: 12) {
                controlIcon("light.max")
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keyboard light").font(.system(size: 13, weight: .semibold))
                    Text("Top edge · slide left or right").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Keyboard light edge gesture", isOn: $model.configuration.keyboardEnabled)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.card()
            VStack(spacing: 13) {
                HStack(spacing: 12) {
                    controlIcon("music.note")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Media").font(.system(size: 13, weight: .semibold))
                        Text("Bottom edge · swipe to skip").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Bottom edge media swipe", isOn: $model.configuration.mediaEnabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                HStack(spacing: 12) {
                    mediaButton("backward.end.fill", title: "Previous track", action: .previousTrack)
                    mediaButton("playpause.fill", title: "Play or pause", action: .playPause)
                    mediaButton("forward.end.fill", title: "Next track", action: .nextTrack)
                }.frame(maxWidth: .infinity)
            }.card()
            DisclosureGroup("Trackpad map", isExpanded: $model.gestureMapExpanded) {
                TrackpadDiagram(configuration: model.configuration, activeEdge: model.activeEdge, contact: nil, detail: model.lastAction)
                    .padding(.top, 12)
            }.font(.system(size: 12, weight: .medium)).card(padding: 13)
            HStack(alignment: .center) {
                Text("⇧⌥ for finer steps").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Try gestures safely") { model.selectedTab = .status; model.setTesting(true) }
                    .buttonStyle(.link).font(.system(size: 12)).accessibilityIdentifier("start-gesture-test")
            }
        }
    }
    private var permissionCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 7) {
                Text("Allow Accessibility for this copy").font(.system(size: 13, weight: .semibold))
                Text("Turn on Trackpad Prime in Accessibility to use gestures. If it’s already on, remove the old entry with the minus button, then drag this app from Finder into the list and turn it on again.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("Allow Accessibility") { model.requestAccessibility() }.nativeGlassButton(prominent: true)
                    Button("Show in Finder") { model.showAppInFinder() }.buttonStyle(.link)
                }.controlSize(.small)
            }
            Spacer(minLength: 0)
        }.card(padding: 13)
    }
    private func levelControl(_ kind: ControlKind, value: Double?, enabled: Binding<Bool>, edge: String, writable: Bool, set: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 13) {
            HStack(spacing: 12) {
                controlIcon(kind == .volume && model.isMuted ? "speaker.slash.fill" : kind.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title).font(.system(size: 13, weight: .semibold))
                    Text(edge + (kind == .volume && model.isMuted ? " · muted" : " · slide up or down"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(value.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
                Toggle("\(kind.title) edge gesture", isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            if let value {
                Slider(value: Binding(get: { value }, set: set), in: 0...1)
                    .disabled(!writable).accessibilityLabel("\(kind.title) level")
                    .accessibilityValue("\(Int(value * 100)) percent")
                    .accessibilityIdentifier("\(kind.rawValue)-slider")
                if !writable && !model.testing { Text("This device reports its level but does not allow changes.").font(.system(size: 11)).foregroundStyle(.secondary) }
            } else {
                Text(kind == .volume ? "This output has no software volume control." : "This display does not report brightness. Edge gestures use your Mac’s brightness keys.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.card()
    }
    private func controlIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .medium)).frame(width: 28, height: 28).accessibilityHidden(true)
    }
    private func mediaButton(_ symbol: String, title: String, action: ShortcutAction) -> some View {
        Button { model.perform(action) } label: { Image(systemName: symbol).font(.system(size: 14)).frame(width: 48, height: 25) }
            .nativeGlassButton().help(title).accessibilityLabel(title)
            .disabled(!model.accessibilityGranted || model.testing)
    }
    private func errorBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            Text(error).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { model.dismissError() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel("Dismiss message")
        }.card(padding: 12)
    }

    private var gestureContent: some View {
        Group {
            settingsGroup("Edges") {
                settingsToggle("Swap brightness and sound", binding: $model.configuration.swapSides)
                Divider()
                settingsToggle("Double-tap bottom to play / pause", binding: $model.configuration.bottomDoubleTap)
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    HStack { Text("Edge width"); Spacer(); Text(String(format: "%.1f%%", model.configuration.edgeWidth * 100)).foregroundStyle(.secondary).monospacedDigit() }
                    Slider(value: $model.configuration.edgeWidth, in: 0.025...0.14).accessibilityLabel("Edge width")
                    Text("Narrower edges reduce accidental gestures.").font(.system(size: 11)).foregroundStyle(.secondary)
                }.padding(.vertical, 7)
                Divider()
                VStack(alignment: .leading, spacing: 9) {
                    HStack { Text("Sensitivity"); Spacer(); Text(String(format: "%.1f×", model.configuration.sensitivity)).foregroundStyle(.secondary).monospacedDigit() }
                    Slider(value: $model.configuration.sensitivity, in: 0.5...2).accessibilityLabel("Gesture sensitivity")
                }.padding(.vertical, 7)
                Divider()
                Picker("Vertical start area", selection: $model.configuration.activeArea) {
                    Text("Whole edge").tag(1.0); Text("Bottom ¾").tag(0.75); Text("Bottom ½").tag(0.5); Text("Bottom ¼").tag(0.25)
                }.padding(.vertical, 6)
            }
            settingsGroup("Feel") {
                settingsToggle("Hold pointer while sliding", binding: $model.configuration.holdPointer)
                Divider()
                settingsToggle("Always use fine steps", binding: $model.configuration.preciseSliding)
                Divider()
                Picker("Require a key", selection: $model.configuration.requiredModifier) {
                    ForEach(RequiredModifier.allCases, id: \.self) { Text($0.title).tag($0) }
                }.padding(.vertical, 6)
                Divider()
                Picker("Haptic feedback", selection: $model.configuration.haptics) {
                    ForEach(HapticStrength.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }.padding(.vertical, 6)
                Text("Uses the trackpad’s system feedback patterns.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            settingsGroup("Click corners") {
                settingsToggle("Corner shortcuts", binding: $model.configuration.cornersEnabled)
                Divider()
                cornerPicker(.topLeft, binding: $model.configuration.topLeft)
                cornerPicker(.topRight, binding: $model.configuration.topRight)
                cornerPicker(.bottomLeft, binding: $model.configuration.bottomLeft)
                cornerPicker(.bottomRight, binding: $model.configuration.bottomRight)
                Text("Click a selected corner once. Hold the required key when enabled. Shortcut clicks stay inside Trackpad Prime.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Button("Restore gesture defaults") { model.restoreGestureDefaults() }.buttonStyle(.link).font(.system(size: 12))
        }
    }

    private var generalContent: some View {
        Group {
            if let error = model.errorMessage { errorBanner(error) }
            settingsGroup("App preferences") {
                settingsToggle("Show in Dock", binding: $model.configuration.showInDock)
                    .accessibilityIdentifier("show-in-dock")
                Divider()
                settingsToggle("Show in menu bar", binding: $model.configuration.showInMenuBar)
                    .accessibilityIdentifier("show-in-menu-bar")
                Text("Hiding both icons keeps enabled gestures running. Reopen Trackpad Prime from Applications or Spotlight.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                Divider()
                settingsToggle("Launch at login", binding: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
                    .accessibilityIdentifier("launch-at-login")
                Text("Start Trackpad Prime automatically when you sign in.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                if let message = model.loginMessage {
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Login Items") { model.openLoginSettings() }.buttonStyle(.link).padding(.bottom, 8)
                }
                Divider()
                HStack {
                    Text("Appearance").accessibilityHidden(true)
                    Spacer()
                    Picker("Appearance", selection: $model.configuration.appearance) {
                        ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.labelsHidden().frame(width: 132)
                }.padding(.vertical, 6)
            }
            settingsGroup("Updates") {
                settingsToggle("Check for updates automatically", binding: $model.configuration.checkForUpdates)
                    .accessibilityIdentifier("check-for-updates")
                Divider()
                settingsToggle("Install updates automatically", binding: $model.configuration.installUpdatesAutomatically)
                    .disabled(!model.configuration.checkForUpdates)
                    .accessibilityIdentifier("install-updates")
                Text("Trackpad Prime asks GitHub for the latest release once a day and installs it when you’re not using a gesture.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                Divider()
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(model.updater.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    updateButton
                }.padding(.vertical, 6)
            }
        }
    }
    @ViewBuilder private var updateButton: some View {
        if model.updater.isBusy {
            ProgressView().controlSize(.small)
        } else if case .available = model.updater.state {
            Button(model.updater.canInstall ? "Install and relaunch" : "Download") { model.installUpdate() }
                .nativeGlassButton().controlSize(.small)
        } else {
            Button("Check now") { model.checkForUpdates() }
                .nativeGlassButton().controlSize(.small).disabled(model.isPreview)
        }
    }
    private func cornerPicker(_ corner: Corner, binding: Binding<ShortcutAction>) -> some View {
        Picker(corner.title, selection: binding) { ForEach(ShortcutAction.allCases, id: \.self) { Text($0.title).tag($0) } }
            .disabled(!model.configuration.cornersEnabled).padding(.vertical, 5)
    }
    private func settingsToggle(_ title: String, binding: Binding<Bool>) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 12)
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.padding(.vertical, 6)
    }
    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 3)
            VStack(alignment: .leading, spacing: 3, content: content).font(.system(size: 12)).card()
        }
    }

    private var statusContent: some View {
        Group {
            if let error = model.errorMessage { errorBanner(error) }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(model.status, systemImage: model.isReady ? "checkmark.circle.fill" : "info.circle").foregroundStyle(model.statusColor).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button("Reconnect") { model.reconnect() }.nativeGlassButton().controlSize(.small)
                }
                statusRow("Trackpads connected", value: "\(model.connectedTrackpads)")
                statusRow("Accessibility", value: model.accessibilityGranted ? "Allowed" : "Not granted")
                if !model.isPreview {
                    statusRow("Click capture", value: model.clickCaptureActive ? "Active" : "Off")
                }
                if !model.isPreview { Text(model.deviceStatus).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }.card()
            if !model.accessibilityGranted { permissionCard }
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Test gestures", isOn: Binding(get: { model.testing }, set: model.setTesting))
                    .font(.system(size: 13, weight: .semibold)).toggleStyle(.switch).controlSize(.small).accessibilityIdentifier("test-gestures")
                Text("See each gesture as it’s recognised. Sound, brightness, playback, pointer position, and haptics stay unchanged.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if model.testing {
                    TrackpadDiagram(configuration: model.configuration, activeEdge: model.activeEdge, contact: model.testContact, detail: model.lastAction)
                    HStack {
                        Text("\(model.recognisedCount) recognised").monospacedDigit()
                        Spacer()
                        Button("Reset") { model.resetTest() }.buttonStyle(.link)
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                    Text("Testing stops when you leave this pane or close the panel.").font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text(model.lastAction).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }.card()
            settingsGroup("System controls") {
                ForEach(model.capabilities) { capability in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(capability.title).fontWeight(.medium)
                            Spacer()
                            Text(capabilityLabel(capability.state)).foregroundStyle(capabilityColor(capability.state)).font(.system(size: 11))
                        }
                        Text(capability.detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 6)
                    if capability.id != model.capabilities.last?.id { Divider() }
                }
            }
            settingsGroup("Local diagnostics") {
                statusRow("Input stream", value: model.inputSummary)
                statusRow("Invalid frames", value: "\(model.diagnostics.invalidFrames)")
                statusRow("Discarded frames", value: "\(model.diagnostics.discardedFrames)")
                Text("Counts and the last action live in memory only. The report contains no touch positions, keystrokes, device IDs, or account details.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.vertical, 7)
                Button(model.diagnosticsCopied ? "Copied to clipboard" : "Copy diagnostics") { model.copyDiagnostics() }.nativeGlassButton().controlSize(.small)
            }
        }
    }
    private func statusRow(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).multilineTextAlignment(.trailing) }.font(.system(size: 12)).padding(.vertical, 2)
    }
    private func capabilityLabel(_ state: SystemCapabilityState) -> String {
        switch state { case .available: return "Available"; case .unavailable: return "Unavailable"; case .permissionRequired: return "Permission needed"; case .unverified: return "System dependent" }
    }
    private func capabilityColor(_ state: SystemCapabilityState) -> Color {
        switch state { case .available: return .green; case .permissionRequired: return .orange; default: return .secondary }
    }
    private var privacyContent: some View {
        Group {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.shield.fill").font(.system(size: 38, weight: .light)).foregroundStyle(.green).accessibilityHidden(true)
                Text("Stays on your Mac.").font(.system(size: 23, weight: .semibold))
                Text("No account. No analytics. No tracking.").font(.system(size: 12)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 15)
            VStack(alignment: .leading, spacing: 19) {
                privacyRow("arrow.down.circle", "Goes online only to update", "Once a day it asks GitHub for the latest release. It sends nothing about you or your trackpad. Turn this off in General.")
                privacyRow("internaldrive", "Only preferences are saved", "Touch positions are processed in memory and discarded. Gesture testing and diagnostic counters are never saved automatically.")
                privacyRow("hand.raised", "Permission with a purpose", "Accessibility permits controls and captures their clicks and pointer movement. Trackpad Prime does not record keystrokes or read other apps’ content.")
            }.card(padding: 17)
            settingsGroup("Built for Mac") {
                Text("SwiftUI + AppKit, with native Liquid Glass controls on macOS 26 and later. Reduced Transparency uses a solid appearance.")
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 9)
                Text("Edge detection uses Apple’s undocumented MultitouchSupport interface. macOS updates can affect it. Built-in trackpads and Magic Trackpads are intended targets; Magic Mouse is not enabled.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Trackpad Prime \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.4.0")")
                Spacer(); Text("Source included · MIT")
            }.font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
    private func privacyRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Label(model.isPreview ? (model.previewScenario == .current ? "Preview · monitoring off" : "Preview · sample values") : "On this Mac only", systemImage: model.isPreview ? "eye" : "lock.shield")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if let openWindow {
                    Button(action: openWindow) { Image(systemName: "macwindow") }.buttonStyle(.borderless).help("Open Trackpad Prime window").accessibilityLabel("Open Trackpad Prime window")
                }
                Button("Quit") { if !model.isPreview { NSApplication.shared.terminate(nil) } }.buttonStyle(.borderless).font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
    }
}

private struct TrackpadDiagram: View {
    let configuration: Configuration
    var activeEdge: TrackpadPrimeCore.Edge?
    var contact: Contact?
    var detail: String
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) { Image(systemName: "light.max"); Text("Keyboard light") }.font(.system(size: 11)).foregroundStyle(.secondary)
            GeometryReader { geometry in
                ZStack {
                    RoundedRectangle(cornerRadius: 17).fill(.primary.opacity(0.035))
                    RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.18), lineWidth: 1)
                    HStack {
                        strip(.left).frame(width: 4, height: 64)
                        Image(systemName: configuration.swapSides ? "speaker.wave.2" : "sun.max").font(.system(size: 15)).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: configuration.swapSides ? "sun.max" : "speaker.wave.2").font(.system(size: 15)).foregroundStyle(.secondary)
                        strip(.right).frame(width: 4, height: 64)
                    }.padding(.horizontal, 10)
                    VStack { strip(.top).frame(width: 100, height: 3); Spacer(); strip(.bottom).frame(width: 100, height: 3) }.padding(.vertical, 9)
                    if let contact {
                        Circle().fill(.blue).frame(width: 12, height: 12)
                            .position(x: max(8, min(geometry.size.width - 8, geometry.size.width * contact.x)), y: max(8, min(geometry.size.height - 8, geometry.size.height * (1-contact.y))))
                    } else {
                        Text(activeEdge.map { "\($0.rawValue.capitalized) edge active" } ?? "Slide one finger along an edge")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }.frame(height: 110)
            Text(detail).font(.system(size: 11)).foregroundStyle(activeEdge == nil ? Color.secondary : Color.accentColor)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("Trackpad: \(configuration.swapSides ? "sound left, brightness right" : "brightness left, sound right"), keyboard light top, media bottom")
            .accessibilityValue(detail)
    }
    private func strip(_ edge: TrackpadPrimeCore.Edge) -> some View {
        Capsule().fill(activeEdge == edge ? Color.accentColor : Color.primary.opacity(configuration.isEnabled(edge) ? 0.24 : 0.06))
    }
}

private struct PanelTabStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
            .background(selected ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
            .overlay(configuration.isPressed ? Color.primary.opacity(0.1) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private struct LegacyPanelMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView(); view.material = .popover; view.blendingMode = .behindWindow; view.state = .active; return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
private struct NativeActionStyle: ViewModifier {
    var prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.previewAccessibilityOptions) private var previewAccessibility
    private var reduceTransparency: Bool { systemReduceTransparency || previewAccessibility.reduceTransparency }
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !reduceTransparency {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        }
        #else
        if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        #endif
    }
}
private struct CardSurface: ViewModifier {
    let padding: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.previewAccessibilityOptions) private var previewAccessibility
    @Environment(\.colorSchemeContrast) private var contrast
    private var reduceTransparency: Bool { systemReduceTransparency || previewAccessibility.reduceTransparency }
    private var increasedContrast: Bool { contrast == .increased || previewAccessibility.increasedContrast }
    func body(content: Content) -> some View {
        content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor).opacity(reduceTransparency ? 1 : 0.65), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(increasedContrast ? 0.4 : 0.08), lineWidth: increasedContrast ? 1 : 0.5))
    }
}
private extension View {
    func card(padding: CGFloat = 15) -> some View { modifier(CardSurface(padding: padding)) }
    func nativeGlassButton(prominent: Bool = false) -> some View { modifier(NativeActionStyle(prominent: prominent)) }
}
