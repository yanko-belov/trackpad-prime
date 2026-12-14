<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Trackpad Prime icon">
</p>

<h1 align="center">Trackpad Prime</h1>

<p align="center">
  Slide along the edge of your Mac’s trackpad to change volume, brightness, and keyboard light.<br>
  Click a corner to mute. Your hand never leaves the trackpad.
</p>

<p align="center">
  <a href="https://github.com/yanko-belov/trackpad-prime/releases/latest/download/Trackpad-Prime.zip"><b>Download for macOS</b></a>
  &nbsp;&nbsp;
  <a href="https://yanko-belov.github.io/trackpad-prime/">Website &amp; interactive demo</a>
  &nbsp;&nbsp;
  <a href="https://github.com/yanko-belov/trackpad-prime/releases/latest">Release notes</a>
</p>

<p align="center">
  <img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-1f6feb">
  <img alt="Apple silicon" src="https://img.shields.io/badge/Apple%20silicon-native-1f6feb">
  <img alt="MIT license" src="https://img.shields.io/badge/license-MIT-1f6feb">
  <a href="https://github.com/yanko-belov/trackpad-prime/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/yanko-belov/trackpad-prime?color=1f6feb"></a>
</p>

<p align="center">
  <img src="docs/images/controls-light.png" width="300" alt="Controls tab in light appearance">
  &nbsp;
  <img src="docs/images/gestures-dark.png" width="300" alt="Gestures tab in dark appearance">
</p>

## Gestures

| Do this | To get this |
| --- | --- |
| Slide up or down the **right edge** | Volume |
| Slide up or down the **left edge** | Display brightness |
| Slide along the **top edge** | Keyboard backlight |
| Swipe along the **bottom edge** | Next or previous track |
| Click a **bottom corner** | Mute or unmute |
| Hold **Shift + Option** while sliding | Finer steps |

The pointer stays put while you slide, so nothing underneath gets clicked or scrolled. Every edge and corner can be turned off or reassigned. Corners can also trigger play/pause, Mission Control, Show Desktop, lock screen, or screenshots, and can require Fn or Option so you never click one by accident.

Works with built-in trackpads and Magic Trackpads. Magic Mouse is ignored on purpose.

## Install

1. [Download Trackpad-Prime.zip](https://github.com/yanko-belov/trackpad-prime/releases/latest/download/Trackpad-Prime.zip), unzip it, and drag **Trackpad Prime** into **Applications**.
2. Open it. The app isn’t notarized by Apple, so the first time macOS blocks it: open **System Settings → Privacy & Security** and choose **Open Anyway**.
3. In the app, choose **Allow Accessibility** and switch Trackpad Prime on. Accessibility lets it change system levels and hold the pointer during a slide.

Or install from Terminal. Quit Trackpad Prime first if it’s running:

```sh
d=$(mktemp -d) && curl -fsSL https://github.com/yanko-belov/trackpad-prime/releases/latest/download/Trackpad-Prime.zip -o "$d/app.zip" \
  && ditto -xk "$d/app.zip" "$d" && rm -rf "/Applications/Trackpad Prime.app" \
  && mv "$d/Trackpad Prime.app" /Applications/ && open "/Applications/Trackpad Prime.app"
```

Try it safely first: **Status → Test gestures** shows each gesture as it’s recognised, without changing anything.

## Updates

Once a day, Trackpad Prime asks GitHub for the latest release. When there is a newer one, it downloads it and waits until you’re not touching an edge. Then it swaps itself in and relaunches. Turn off either step in **General → Updates**, or choose **Check now**.

The app installs an update only if it is signed with the same certificate as the running copy. Anything else is discarded: a different signer, an ad-hoc build, a tampered file, or the wrong version. The same signature keeps your Accessibility permission valid across updates.

## Privacy

- No accounts, analytics, crash reporting, ads, or tracking.
- The only network traffic is the daily update check and the download from GitHub. Nothing about you or your trackpad is sent.
- Only your preferences are saved. Touch positions are processed in memory and discarded. There is no keystroke monitor.
- Diagnostics are copied to the clipboard only when you ask.

## How it works

Apple doesn’t offer a public API for raw trackpad touches, so a small C bridge loads the private MultitouchSupport framework at runtime. Every frame is validated before it reaches the gesture recogniser. Volume uses CoreAudio. Brightness and keyboard light use the same events as the media keys. While you slide, an event tap holds the pointer in place and returns it if macOS moves it anyway.

The app recovers on its own:
- If macOS pauses its event tap, the tap is re-armed at once.
- After sleep or display sleep, the trackpads are reopened.
- A trackpad that disconnects is picked up again within about 5 seconds of returning.

The project is native SwiftUI and AppKit with no third-party packages. On macOS 26 it uses Liquid Glass controls.

| Module | Role |
| --- | --- |
| `TrackpadPrimeCore` | Gesture recognition, settings, update-release parsing. No system access. |
| `TrackpadPrime` | Interface, app lifecycle, system controls, updater. |
| `MultitouchBridge` | Runtime-loaded touch interface with validated frames and safe teardown. |

## Build from source

You need Xcode or the Command Line Tools (`xcode-select --install`).

```sh
./scripts/setup-signing.sh   # once: creates a self-signed release certificate
./scripts/build-app.sh       # dist/Trackpad Prime.app and dist/Trackpad-Prime.zip
./scripts/verify-app.sh      # build, test the app and ZIP, render previews
./scripts/release.sh         # verify, then publish a GitHub release
```

Without `setup-signing.sh`, builds are signed ad hoc. They run, but macOS asks for Accessibility again after every rebuild, and the app can’t install updates itself. Keep a backup of `~/Library/Keychains/trackpad-prime-signing.keychain-db`: releases signed with any other certificate won’t install over existing copies.

`verify-app.sh` runs the following checks

- 104 core test methods
- 11 app-presence scenarios
- 7 fake-hardware bridge tests and 74 runtime assertions
- 17 synthetic mouse-input scenarios
- 10 package tests, plus checks of the app bundle, ZIP, signature and diagnostics
- 17 offscreen previews

The tests never move the real pointer or change sound, brightness, or permissions. See the [physical gesture checklist](Tests/README.md#interactive-acceptance) and the separate [website browser tests](Tests/README.md#website-tests).

## Limits

- The release is built for Apple silicon and needs macOS 13 or later. Intel Macs can build from source.
- MultitouchSupport and DisplayServices are undocumented. A future macOS release could change them.
- Brightness on external monitors depends on the display. Keyboard light has no percentage readout.
- Signed with a self-signed certificate, not an Apple Developer ID, so Gatekeeper asks once on first launch.

## Credits

Inspired by [Brink](https://zerowing.in/brink/). Trackpad Prime is an independent implementation and contains no Brink code or assets.

MIT licensed. See [LICENSE](LICENSE).
