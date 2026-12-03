# Deskport

Use an Android phone as a 16:9 desktop on your Mac. Apps open in resizable windows with a taskbar.
Or open single Android apps in their own Mac windows, next to your Mac apps.
It works over USB or Wi-Fi, needs nothing installed on the phone, and runs fully offline.

Deskport is a native SwiftUI front end for two open-source tools:
[scrcpy](https://github.com/Genymobile/scrcpy) (Apache 2.0) and Android's `adb`.

## Requirements

- macOS 14 or later on Apple silicon. adb and scrcpy are bundled inside the app, so you don't need to install anything.
- An Android phone with **USB debugging** on. Use **Wireless debugging** for Wi-Fi: in Deskport choose
  **Add phone over Wi-Fi…**, then on the phone tap **Pair device with QR code** and scan the code Deskport shows.
  The full desktop (window title bars, taskbar) needs Android 16 QPR1 or later, which manages content on
  external displays. This was tested on a Pixel 8 Pro running Android 17.

## Download

A preview build is in [`dist/Deskport-0.5.0.dmg`](dist/Deskport-0.5.0.dmg). Its checksum is in
[`dist/SHA256SUMS.txt`](dist/SHA256SUMS.txt). Open the DMG and drag Deskport onto Applications.
GitHub Releases will follow once a few fixes are in.

The preview build isn't notarized yet. The first time you open it, macOS says it can't verify the developer.
Go to **System Settings › Privacy & Security** and click **Open Anyway**.

## Build

You need the Xcode Command Line Tools (`xcode-select --install`) on Apple silicon. To build the patched
scrcpy-server you also need a JDK (17 or later) and the Android SDK with `platforms/android-36` and
`build-tools/36.0.0` (`ANDROID_HOME`, or `~/Library/Android/sdk`).

```bash
tools/fetch-vendor.sh   # download the pinned scrcpy release (includes adb) into vendor/, checksum verified,
                        # then build the patched scrcpy-server (tools/build-scrcpy-server.sh)
./build-app.sh          # builds build/Deskport.app (release, signed ad-hoc)
./build-app.sh --open   # build and launch
```

If you skip `fetch-vendor.sh`, the app still builds but uses adb and scrcpy from Homebrew or the Android SDK.

### Installer (DMG)

```bash
./make-dmg.sh           # builds the app, then build/Deskport-<version>.dmg
```

The DMG holds `Deskport.app` and an **Applications** shortcut, so installing is a drag. Its window has a custom
background (`assets/dmg-background*.png`, drawn by `tools/make-dmg-background.swift`) and a fixed icon layout.
The disk uses the app's icon (`assets/Deskport.icns`, drawn by `tools/make-icon.swift`).

Finder sets up the window layout. The first time you run `make-dmg.sh`, macOS asks you to let your terminal
control Finder. If a disk named "Deskport" is already mounted, eject it first.

The default build is signed ad-hoc, so other Macs will block it with "Apple could not verify…". To open it
anyway, go to **System Settings › Privacy & Security** and click **Open Anyway**. For public releases, sign
and notarize it:

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./make-dmg.sh
xcrun notarytool submit build/Deskport-0.5.0.dmg --keychain-profile <profile> --wait
xcrun stapler staple build/Deskport-0.5.0.dmg
```

This builds with the Command Line Tools alone; full Xcode isn't needed. Views use `@ViewState`, a type
alias for SwiftUI's `State` struct, because recent SDKs make `@State` a macro whose plugin only ships with Xcode.

## How it works

| Step | What Deskport runs |
|---|---|
| Turn on desktop mode | Sets 4 global settings with `adb shell settings put global …`. The originals are saved so **Restore original** can undo it |
| Create the desktop display | Sets `overlay_display_devices` to `WxH/dpi,external`, then runs `cmd display enable-display <id>`. Android treats this display as an external monitor, so it gets the real desktop: windows with title bars (drag, snap, minimize, maximize, close), desks and the desktop taskbar |
| Show it on the Mac | Runs `scrcpy --display-id=<id> …` with a patched scrcpy-server that sends input to that display (see below) |
| Open an app on the desktop | Runs `am start --display <id> --windowingMode 5 -n <component>` |
| Open an app as a Mac window | Runs `scrcpy --new-display=<shape> --start-app=<package> --no-vd-system-decorations --no-vd-destroy-content …`: the app gets a display of its own and a Mac window of its own. Closing the window moves the app back to the phone |
| Mouse | `--mouse-bind=+hbs:bhsn`: right-click goes to Android (context menus), middle-click is Home, the side buttons are Back and Recents. Shift-right-click or ⌘B is Back |
| App names | Reads `scrcpy --list-apps`, because adb alone can't read app labels |
| App icons | Runs `DeskportIcons` from Deskport's scrcpy-server on the phone (`app_process`), which has Android draw each app's icon in the phone's icon shape, then copies the PNGs to `~/Library/Caches/app.deskport.mac`. They show in the app list and as each app window's window and Dock icon |
| Keep the phone awake | Raises `screen_off_timeout` for the session and restores it afterwards, or on the next launch if the app quit unexpectedly |
| Wi-Fi pairing by QR code | Shows `WIFI:T:ADB;S:<service>;P:<password>;;` with one-time random values. After the phone scans it, the phone announces `<service>` over mDNS; Deskport finds it with `adb mdns services` and runs `adb pair <ip:port> <password>` |
| Wi-Fi (other) | Uses `adb pair` with a 6-digit code, `adb connect`, or `adb tcpip 5555` from a USB connection |

Closing the desktop (or quitting Deskport) puts `overlay_display_devices` back as it was, which moves the
open apps back to the phone screen. If Deskport quits unexpectedly, it cleans up the next time it sees the phone.

### Why not `scrcpy --new-display`?

Android only gives a secondary display its desktop when the display may switch between mirroring and
desktop content (`DisplayContent.isEligibleForDesktopMode()` → `allowContentModeSwitch()`). That needs
`FLAG_ALLOWS_CONTENT_MODE_SWITCH` and no `FLAG_SHOULD_SHOW_SYSTEM_DECORATIONS`. scrcpy's virtual displays
are the opposite, so apps there open as floating windows with no title bar: they can't be moved,
minimized or closed. An overlay display created without flags has the right flags, and the `external` type
makes the launcher add its taskbar.

### Why a patched scrcpy-server?

To show an existing secondary display, scrcpy creates its own private mirror display and injects your
clicks into it. Android forwards them to the real windows, but the events still carry the mirror's display
id. SystemUI doesn't know that display, so dragging a window by its title bar crashed SystemUI on Android 17
(`DesktopTasksController.getOrCreateVisualIndicator` got a null context), and the phone hung until it
restarted. `patches/scrcpy-server-inject-into-display.patch` makes the server inject into the desktop
display itself, the way scrcpy already does for the phone's main screen.

## Known limits

- **App windows have a fixed shape.** Each one is a display of the size you pick (phone, tablet or wide);
  resizing the Mac window scales the picture. Every window is its own video stream, so keep to about 3–4 at
  once. Only one window (or the desktop) plays the phone's sound.

- **If the phone locks, the desktop shows the lock screen.** Keep it unlocked. Deskport stops it locking by
  timeout.
- **The phone shows a small live preview of the desktop.** Android draws one for every overlay display.
  Turn on **Turn off the phone's own screen** to hide it.
- The first time, the phone may ask **Connect to external display**. Choose **Desktop**.
- Reopening the desktop at a different resolution removes the old display first, so open apps move to the
  phone in between. Swapping the display out from under open windows can crash Android's SystemUI.
- Apps launched from the phone's own launcher open full screen. Use the Deskport taskbar or the app list
  to get resizable windows.
- Apple silicon only. The bundled scrcpy is the arm64 release.
- To distribute it, build with `SIGN_IDENTITY="Developer ID Application: …" ./build-app.sh`, then notarize it with
  `xcrun notarytool` (which needs full Xcode or a notarytool install).

## Bundled tools

`vendor/` holds files from the official scrcpy v5.0.1 macOS release. Its SHA-256 is recorded in
`vendor/VERSION`, and `THIRD_PARTY_NOTICES.md` lists the licenses. Only `scrcpy-server` is changed: it is
built from the scrcpy source (pinned in `vendor/SERVER_SOURCE`) with the patches in `patches/`: one sends
input to the mirrored display itself, the other adds the `DeskportIcons` icon exporter.

| In the app | From |
|---|---|
| `Contents/Helpers/scrcpy`, `Contents/Helpers/adb` | `vendor/helpers/`: the executables, each signed by `build-app.sh` |
| `Contents/Resources/scrcpy/` | `vendor/scrcpy/`: `scrcpy-server` plus window icons |
| `Contents/Resources/licenses/` | `vendor/licenses/` |

Deskport points scrcpy at these files with the `ADB`, `SCRCPY_SERVER_PATH` and `SCRCPY_ICON_DIR` environment variables.
If the app has no bundled tools, it looks for system copies in Homebrew and the Android SDK.

The binaries aren't committed to git. `tools/fetch-vendor.sh` downloads the release named in `vendor/VERSION` and
checks its SHA-256. To update scrcpy, edit the tag, checksum (from the release's `SHA256SUMS.txt`) and file name
in `vendor/VERSION`, then run the script again.

The bundled adb shares the standard adb server (port 5037) and `~/.android` keys with Android Studio. That works
because both use adb protocol 1.0.41. If a future update changes that number, the two copies will restart each
other's server.

## License

Deskport's own code is under the [MIT License](LICENSE). The bundled scrcpy and adb binaries keep their own
licenses (Apache 2.0). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
