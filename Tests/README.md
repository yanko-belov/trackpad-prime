# Testing Trackpad Prime

Run the automated verification from the repository root on macOS with Apple's Command Line Tools or Xcode installed:

```sh
./scripts/verify-app.sh
```

The script builds one release app, runs the native and packaging tests, checks the app and distribution ZIP, validates the JSON diagnostic contract, and renders 17 native previews using the solid material fallback. It stops at the first failure and names the failed check. Logs and images go to `dist/validation`. A successful run creates `summary.txt`.

To inspect an already-built bundle without rebuilding:

```sh
./scripts/verify-app.sh --skip-build
```

This verifies the existing `dist/Trackpad Prime.app`. Its property list must match `Resources/Info.plist`, though the binary may predate other source edits. If `dist/Trackpad-Prime.zip` exists it must match the app. A missing ZIP is reported as skipped only with `--skip-build`. Signature verification checks local bundle integrity. Developer ID signing and notarization are separate.

## Automated coverage

| Check | Coverage | Limits |
| --- | --- | --- |
| `scripts/test-core.sh` | 110 test methods covering gesture recognition, deterministic frames, permission changes, click capture recovery, reconnect timing, settings migration, visibility combinations and update parsing | Does not send system actions, open a trackpad, or verify live Dock/menu-bar changes |
| `scripts/test-app-presence.sh` | 11 scenarios and 219 assertions against the production coordinator: all visibility transitions, popover-to-window transfer before menu removal or Dock changes, unchanged-state behavior, failed Dock changes/retries, duplicate menu prevention, and host lifetime | Uses a Foundation-only fake host; does not verify AppKit activation, native menu/Dock state, focus, or login launch |
| `scripts/test-bridge.sh` | 7 fake-framework C tests under AddressSanitizer and UndefinedBehaviorSanitizer, including 128 simulated reconnects with late input from the old device. 80 Swift assertions cover frame delivery, permission reporting, system controls and pointer holds | Physical sleep, wake and device response require hardware checks |
| `scripts/test-input-capture.sh` | 17 scenarios and 194 assertions for production button/scroll routing with synthetic events: paired suppression after cancellation, stale forwarded clicks, modifier flags, existing drags, secondary clicks, and ordinary input | Never installs an event tap or posts events; cannot verify OS delivery ordering or physical click timing |
| `--diagnose --json` | Schema version, app/bundle version agreement, permission scope, capability metadata, trackpad diagnostic shape and declared privacy flags | The diagnostic process can inherit a terminal’s permissions. Use **Status** in the running app to verify its own permission and click capture. |
| Bundle checks | Stable identity, numeric version and build from `Resources/Info.plist`, selected icon resources, valid property list and local signature | Finder and Dock icon caches need a visual check |
| `scripts/verify_package.py` | Compares every packaged app file and executable bit against the ZIP without extracting it. Run the 10 verifier tests alone with `python3 -B Tests/Packaging/test_package.py` | Ignores directory headers and the `__MACOSX` metadata added by `ditto` |
| Native previews | Successful solid-material rendering, system image decoding, PNG integrity, and exact 420 × 730 or 840 × 1460 dimensions | No Liquid Glass styling/refraction validation, pixel reference comparison, text-content assertions, scrolling, or focus checks |

`scripts/test-core.sh` runs the core XCTest methods through a small assertion shim when the machine has only Command Line Tools. The SwiftPM XCTest target can also be run with `swift test --build-system native` when the required XCTest environment is available. `scripts/test-app-presence.sh` compiles the production coordinator and its fake host in a temporary directory, with no AppKit dependency or shared build artifacts. If a separate `scripts/test-system-controls.sh` exists, verification runs it as well; the standard bridge script already includes the system-control safety checks.

Verification uses local tools and Python's standard library. It does not open a visible application window, request permissions, start real trackpad monitoring, post control events, modify sound/display settings, register login items, capture the desktop, or make network requests. Diagnostic and system-control checks may read current permission and hardware-capability information. The offscreen preview modes never save preferences; sample scenarios are labeled as previews in the UI.

## Website tests

The static site in `docs/` has a separate Playwright suite. Node.js 22.12 or later and npm are only needed for these tests. From the repository root, install the locked dependencies and browser engines once, then run the suite.

```sh
cd Tests/Website
npm ci
npm run browsers
npm test
```

By default, the browsers load local files under the GitHub Pages URL using intercepted requests. No web server or network connection is needed after setup.

Run `LIVE=1 npm test` from the same directory after GitHub Pages deploys. This checks the published files against the current Git commit, downloads the latest ZIP into memory, compares its SHA-256 digest with the published checksum, then runs the browser tests against the live site. It never extracts or installs the app.

Chromium, Firefox and WebKit exercise the gesture demo, interruption recovery, keyboard navigation, touch emulation, the screenshot viewer, themes, no-script access and responsive layouts. They check that the README and gallery screenshots retain Retina resolution and that the selected tab’s color stays within one segment. The suite also runs axe accessibility checks. It fails on page errors, unexpected external requests and missing resources. A failing test saves a trace in `dist/website-tests/`. Open it with `npx playwright show-trace <trace.zip>`.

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
7. With gestures enabled and a trackpad connected, grant Accessibility through the setup flow. Without restarting the app, verify **Status** shows **Allowed** and **Click capture** shows **Active**. Test revocation and reapproval on a test account. Check that the selected tab’s tint stays inside its edges in light and dark modes, including when Reduce Transparency is off.
8. Test **General → Launch at login** with the app installed in Applications. Check pending-approval status and updates after visiting System Settings. Log out and back in with representative visibility settings, including both icons hidden; confirm the saved presence choices apply and deliberate reopening still works. Turn Launch at login off afterward unless it is wanted, and confirm registration is removed. This manual check changes login registration and is not part of automated verification.
9. On a real trackpad, check each configured edge, physical corner clicks, required modifiers, and fine steps. Center-origin movement and multi-finger scrolling must not trigger controls. Check that gesture-testing mode reports input without sending actions.
10. Position the pointer over a harmless clickable control in another app. With **Require a key → Fn**, click each bottom corner once: each click must toggle mute once and leave the underlying control untouched. Release Fn before mouse-up and repeat; the up must still be consumed. Repeat with Option and None, with secondary click, and with a custom corner action. A missing required key must leave ordinary clicks unchanged.
11. Slide a volume edge slowly from initial contact: the pointer must stay at its initial position while levels change. Click during a slide; no underlying app control should activate. Begin a normal drag first, then touch an edge: the existing drag must continue without control actions.
12. During an active gesture, add a finger, release the required modifier, change configuration, pause, or stop testing. Verify the pointer is released and a fresh lift is required where appropriate.
13. Test sleep/wake, inactive/active user sessions, and external trackpad disconnect/reconnect. With multiple trackpads, disconnect the active device while moving on another; the pointer must still be released and controls must recover.
14. Leave the app running for several hours across sleep/wake, display sleep, and lid close. Edge gestures must keep working without **Reconnect**; after a disconnect, Status must recover within about 5 seconds of the trackpad returning.
15. Install a release build in Applications, grant Accessibility, then publish a newer signed release. Within a day, or after **Check now**, the app must install it, relaunch, and keep its Accessibility permission. Builds signed ad hoc must offer **Download** instead.

Record which macOS version, hardware, permission state, and checks were exercised. An automated pass must not be described as a completed Dock/menu-bar, login-launch, physical-hardware, or interactive accessibility pass.
