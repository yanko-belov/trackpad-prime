# Testing Trackpad Prime

Run the automated verification from the repository root on macOS with Apple's Command Line Tools or Xcode installed:

```sh
./scripts/verify-app.sh
```

The script builds one release app, runs the test suites, validates the bundle identity, app icon resources, property list, and local signature, checks the JSON diagnostic contract, and renders 17 native preview images using the solid material fallback. It stops at the first failure and names the failed check. Logs and images are written to `dist/validation`; `summary.txt` is created only after the current run succeeds.

To inspect an already-built bundle without rebuilding:

```sh
./scripts/verify-app.sh --skip-build
```

This verifies the existing `dist/Trackpad Prime.app`, which may differ from source edits made since its build. Signature verification checks local bundle integrity; it does not establish Developer ID signing or notarization.

## Automated coverage

| Check | Coverage | Limits |
| --- | --- | --- |
| `scripts/test-core.sh` | 104 test methods for gesture recognition, settings validation, gesture coordination with deterministic frames, update-release parsing and version comparison; old-setting migration, independent malformed visibility fallback, and all four visibility combinations | Does not send system actions, open a trackpad, or verify live Dock/menu-bar changes |
| `scripts/test-app-presence.sh` | 11 scenarios and 219 assertions against the production coordinator: all visibility transitions, popover-to-window transfer before menu removal or Dock changes, unchanged-state behavior, failed Dock changes/retries, duplicate menu prevention, and host lifetime | Uses a Foundation-only fake host; does not verify AppKit activation, native menu/Dock state, focus, or login launch |
| `scripts/test-bridge.sh` | Fake-framework C input/lifecycle tests under AddressSanitizer and UndefinedBehaviorSanitizer; 74 Swift frame-delivery, system-control, and injected pointer-lifecycle assertions | Does not verify Apple's live private touch ABI or hardware response |
| `scripts/test-input-capture.sh` | 17 scenarios and 194 assertions for production button/scroll routing with synthetic events: paired suppression after cancellation, stale forwarded clicks, modifier flags, existing drags, secondary clicks, and ordinary input | Never installs an event tap or posts events; cannot verify OS delivery ordering or physical click timing |
| `--diagnose --json` | Schema version, app/bundle version agreement, capability metadata, trackpad diagnostic shape, and declared privacy flags | Hardware availability and Accessibility permission are informational; this is not a network audit |
| Bundle checks | Stable name, display name, executable, and identifier; version 1.4.0/build 6; nonempty selected `AppIcon.icns` and bundled `AppIconArtwork.png`; valid `Info.plist` and intact local code signature | Does not verify Finder/Dock icon cache updates; a self-signed or ad-hoc signature is not notarization |
| Native previews | Successful solid-material rendering, system image decoding, PNG integrity, and exact 420 × 730 or 840 × 1460 dimensions | No Liquid Glass styling/refraction validation, pixel reference comparison, text-content assertions, scrolling, or focus checks |

`scripts/test-core.sh` runs the core XCTest methods through a small assertion shim when the machine has only Command Line Tools. The SwiftPM XCTest target can also be run with `swift test --build-system native` when the required XCTest environment is available. `scripts/test-app-presence.sh` compiles the production coordinator and its fake host in a temporary directory, with no AppKit dependency or shared build artifacts. If a separate `scripts/test-system-controls.sh` exists, verification runs it as well; the standard bridge script already includes the system-control safety checks.

Verification uses local tools and Python's standard library. It does not open a visible application window, request permissions, start real trackpad monitoring, post control events, modify sound/display settings, register login items, capture the desktop, or make network requests. Diagnostic and system-control checks may read current permission and hardware-capability information. The offscreen preview modes never save preferences; sample scenarios are labeled as previews in the UI.

## Preview matrix

All offscreen previews force solid surfaces and standard controls, regardless of macOS version. AppKit's offscreen view cache does not reliably capture native Liquid Glass backgrounds or buttons. This fallback keeps layout and state review visible; it does not change the live app's Liquid Glass presentation. The matrix checks rendering and image integrity, while visual inspection can assess layout, state, and contrast.

The generated images in `dist/validation` cover:

- Controls with ready sample values in light and dark appearance.
- Controls needing Accessibility setup, with unavailable hardware, and while paused.
- Status with current read-only diagnostics and a sample gesture-testing session.
- Privacy, Gestures, and General in light and dark appearance.
- Controls in both appearances with Increase Contrast enabled and the solid fallback retained.
- Gestures and General in dark appearance with Increase Contrast enabled and the solid fallback retained.

To render a specific state directly:

```sh
"dist/Trackpad Prime.app/Contents/MacOS/TrackpadPrime" \
  --render-preview dist/validation/example.png \
  --tab controls --scenario ready --appearance light \
  --reduce-transparency --increase-contrast
```

Tabs are `controls`, `gestures`, `general`, `status`, and `privacy`, matching the app's tab order. Scenarios are `current`, `ready`, `setup`, `unavailable`, `paused`, and `testing`. The `--reduce-transparency` flag remains accepted; offscreen renders already force that appearance. Preview files are app-owned offscreen renders, not screenshots of the user's desktop or examples of live glass styling. They capture the visible viewport; content below the scroll position still needs interactive review.

## Interactive acceptance

These checks require an unlocked desktop and, for gesture behavior, compatible physical hardware. They are separate from the automated pass and can change sound, brightness, media playback, or permissions when performed:

1. Launch the built app deliberately. Verify that its window appears in front, receives keyboard focus, and can be reopened after closing or minimizing. Check both the menu-bar popover and standalone window. Confirm the blue app icon and matching monochrome menu glyph are recognizable in light and dark menu bars.
2. Open **General** and confirm the tab order is Controls, Gestures, General, Status, Privacy. Check that Appearance and Launch at login are in General. For a fresh configuration, Show in Dock must be off and Show in menu bar on; upgrading an existing configuration must retain custom gestures.
3. Exercise all four Show in Dock/Show in menu bar combinations. Check that each transition changes only the requested icon and preserves the visible settings window and its focus. From an open popover, hide the menu-bar icon or change Dock visibility while keeping the menu visible; a standalone window must open before menu removal or the activation-policy change can dismiss the popover. Leaving visibility unchanged must leave the popover open. On compatible hardware, confirm enabled gestures still work when either or both icons are hidden.
4. With both icons hidden, close the settings window, then open Trackpad Prime from Applications and from Spotlight. Each deliberate reopen must restore and focus the window while keeping both visibility switches off. Repeat after minimizing. Quit and launch again for each visibility combination to confirm both settings persist and no duplicate windows or menu-bar items appear.
5. Inspect native Liquid Glass styling and refraction against real desktop/window backgrounds in light and dark appearance. Check Reduce Transparency and Increase Contrast, including General. The solid-material offscreen PNGs cannot validate glass controls, refraction, or backdrop behavior.
6. Use only the keyboard, then VoiceOver, to reach every tab, slider, toggle, picker, and footer control. Verify labels and changing values, scroll through all settings, and confirm readable focus indicators and status text.
7. Grant Accessibility through the explicit setup flow, return to Trackpad Prime, and verify status updates. Test revocation and reapproval.
8. Test **General → Launch at login** with the app installed in Applications. Check pending-approval status and updates after visiting System Settings. Log out and back in with representative visibility settings, including both icons hidden; confirm the saved presence choices apply and deliberate reopening still works. Turn Launch at login off afterward unless it is wanted, and confirm registration is removed. This manual check changes login registration and is not part of automated verification.
9. On a real trackpad, check each configured edge, physical corner clicks, required modifiers, and fine steps. Center-origin movement and multi-finger scrolling must not trigger controls. Check that gesture-testing mode reports input without sending actions.
10. Position the pointer over a harmless clickable control in another app. With **Require a key → Fn**, click each bottom corner once: each click must toggle mute once and leave the underlying control untouched. Release Fn before mouse-up and repeat; the up must still be consumed. Repeat with Option and None, with secondary click, and with a custom corner action. A missing required key must leave ordinary clicks unchanged.
11. Slide a volume edge slowly from initial contact: the pointer must stay at its initial position while levels change. Click during a slide; no underlying app control should activate. Begin a normal drag first, then touch an edge: the existing drag must continue without control actions.
12. During an active gesture, add a finger, release the required modifier, change configuration, pause, or stop testing. Verify the pointer is released and a fresh lift is required where appropriate.
13. Test sleep/wake, inactive/active user sessions, and external trackpad disconnect/reconnect. With multiple trackpads, disconnect the active device while moving on another; the pointer must still be released and controls must recover.
14. Leave the app running for several hours across sleep/wake, display sleep, and lid close. Edge gestures must keep working without **Reconnect**; after a disconnect, Status must recover within about 5 seconds of the trackpad returning.
15. Install a release build in Applications, grant Accessibility, then publish a newer signed release. Within a day, or after **Check now**, the app must install it, relaunch, and keep its Accessibility permission. Builds signed ad hoc must offer **Download** instead.

Record which macOS version, hardware, permission state, and checks were exercised. An automated pass must not be described as a completed Dock/menu-bar, login-launch, physical-hardware, or interactive accessibility pass.
