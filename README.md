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
  <img src="docs/images/controls-light.png" width="336" alt="Controls tab in light appearance">
  &nbsp;
  <img src="docs/images/gestures-dark.png" width="336" alt="Gestures tab in dark appearance">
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
2. Open it. The app isn’t notarized by Apple. If macOS blocks the first launch, open **System Settings → Privacy & Security** and choose **Open Anyway**.
3. In the app, choose **Allow Accessibility** and switch Trackpad Prime on. Accessibility lets it change system levels and hold the pointer during a slide.

**Still seeing “Accessibility needed”?** macOS may remember an older build, especially after updating from 1.3.0 or a local build. Choose **Show in Finder** in Trackpad Prime. In **System Settings → Privacy & Security → Accessibility**, remove only the old Trackpad Prime entry with the minus button. Drag the selected app into the list and turn it on. With gestures enabled and a trackpad connected, **Status** should show **Accessibility · Allowed** and **Click capture · Active** within a few seconds.

For a first install from Terminal, the following commands check the release signature and leave any existing copy in place. To update an existing copy, use **General → Updates**.

```sh
d=$(mktemp -d) && curl -fsSL https://github.com/yanko-belov/trackpad-prime/releases/latest/download/Trackpad-Prime.zip -o "$d/app.zip" \
  && ditto -xk "$d/app.zip" "$d" \
  && codesign --verify --strict -R='identifier "local.trackline.app" and certificate leaf = H"09a8a683d38709a119c9b2073217e5612be5f3a0"' "$d/Trackpad Prime.app" \
  && test ! -e "/Applications/Trackpad Prime.app" \
  && mv "$d/Trackpad Prime.app" /Applications/ && open "/Applications/Trackpad Prime.app"
```

Try **Status → Test gestures** to see each gesture as it’s recognised, without changing anything. If the header says **Hold Fn** or **Hold Option**, hold that key while sliding.

## Updates

Once a day, Trackpad Prime asks GitHub for the latest release. When there is a newer one, it downloads it and waits until you’re not touching an edge. Then it swaps itself in and relaunches. Turn off either step in **General → Updates**, or choose **Check now**.

The app checks the signature, signing certificate, bundle ID and version before installing an update. Releases from 1.4.0 onward use the same signing identity so macOS can keep your Accessibility approval across updates.

## Privacy

- No accounts, analytics, crash reporting, ads, or tracking.
- The only network traffic is the daily update check and the download from GitHub. Nothing about you or your trackpad is sent.
- Only your preferences are saved. Touch positions are processed in memory and discarded. There is no keystroke monitor.
- Diagnostics are copied to the clipboard only when you ask.

## How it works

Apple doesn’t offer a public API for raw trackpad touches, so a small C bridge loads the private MultitouchSupport framework at runtime. Every frame is validated before it reaches the gesture recogniser. Volume uses CoreAudio. Brightness and keyboard light use the same events as the media keys. While you slide, an event tap holds the pointer in place and returns it if macOS moves it anyway.

The app checks its input connections automatically.
- When Accessibility is granted, Trackpad Prime starts listening again without a relaunch.
- If click capture stops, the app restores it independently of the trackpad connection.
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

- 110 core test methods
- 11 app-presence scenarios
- 7 fake-hardware bridge tests and 80 runtime assertions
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
