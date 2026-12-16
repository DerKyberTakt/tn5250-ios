# TN5250 for iPhone and iPad

A 5250 terminal for IBM i, written for iOS and iPadOS: Swift screens on a Go engine.
Free, without ads, accounts or telemetry.

> **Status: in testing.** Builds go to testers through TestFlight. The app is not on the
> App Store yet, and its name may still change.

<p>
  <img src="docs/welcome.png" width="200" alt="The first start: a short walkthrough">
  <img src="docs/connections.png" width="200" alt="Saved connections; a tap folds out the actions">
  <img src="docs/hotspots.png" width="200" alt="A menu with tappable options and the app's own keyboard">
  <img src="docs/source.png" width="200" alt="Source code in SEU with colours">
  <img src="docs/enhanced.png" width="200" alt="The enhanced interface: a window with radio buttons and push buttons, a scroll bar">
</p>

## What it does

**Sessions**

- 5250 display sessions over Telnet, plain or TLS, 24 x 80 and 27 x 132.
- Several sessions at once, in tabs with a letter each (A, B, C); a tab can be renamed.
  On an iPad two sessions can stand side by side.
- The enhanced 5250 interface, as an option per connection: windows, radio buttons,
  check boxes, push buttons, menu bars and scroll bars of a program are drawn as
  controls and answer to a tap.
- Workstation names: assigned by the system, or your own, with a letter or number per
  session and the next name when one is in use.
- Western and Central European, Greek, Cyrillic and Turkish host code pages, with their
  euro variants.

**Made for touch**

- Hotspots: tap a menu option to enter it, tap `F3=Exit` to press the key.
- Pinch to enlarge the screen, drag to move it; the view follows the cursor.
- Long press to mark text, then Copy, Copy screen or Paste.
- Find on screen, searched again on every new screen.
- A key bar with the 5250 keys that stands on top of the keyboard: one row on an iPhone (its Fn switch changes the row between the 5250 keys and F1 to F24), on an iPad a panel with F1 to F24 in two rows of twelve, also with a keyboard attached.
- A choice of keyboards (Settings > Keyboard, each with a picture): the keyboard of iOS, or the app's own (English, US) with a number row and arrow keys, with or without an Fn key for the function keys. On an iPhone on its side the keyboard is low and kept to the middle; its Fn key stands in the margin beside the keys and turns the number row into F13 to F24 above F1 to F12.
- The app's keyboards stand in the session, flush with the key bar, and follow the device when it is turned.
- With a keyboard attached there is no keyboard on the screen, only a small strip with F13 to F24 above F1 to F12 that folds away (Settings > Keyboard).
- Retro desk: a session as an old display station, the screen in a beige monitor with light scan lines above, a 122-key keyboard with F13 to F24 over F1 to F12 below. On a foldable iPhone it comes up when the phone stands half open; Settings > Keyboard > Retro desk turns it on everywhere, or off.
- The foldable iPhone: closed, the column beside the clock takes the colour of the screen and the status line and the keys reach across under it; open, the app is built to use the whole inner display.
- Connections in the order you give them: hold a row and drag it to its place. A row turns over to show its actions.
- Settings in two columns: the pages in a list, the chosen page beside it (on an iPhone the list comes first).
- Fill the width: the characters are widened so the screen reaches from edge to edge (per connection, on by default on an iPhone).
- Haptic feedback where a 5250 terminal makes a sound.
- A short look at another app keeps the sessions; one that was lost in the background
  is connected again on return. The screen can stay on while a session is in front.

**Signing on**

- A first start that shows the app before it asks anything: a short introduction, then a
  look around a built-in demo system that needs no connection. The demo stays on the home
  screen.
- Saved connections with a first-start walkthrough and defaults for new connections.
- Bypass sign-on: the app fills in the sign-on screen and presses Enter. The password is
  kept in the keychain of the device and used after Face ID, Touch ID or the passcode.

**More than a screen**

- Barcode scanner with the camera: one code, or rapid scan for one after the other; a
  quick scan list on the home screen that can be copied, shared or typed into a session.
- Source code colours in SEU for RPG (fixed and free form, embedded SQL), CL, DDS, SQL
  and C.
- Run SQL Scripts: SQL statements, `CL:` commands and `QSH:` lines in a coloured editor;
  a console that lists what ran and a tab for each result, its rows in a grid to copy by
  cell, row, column or as a whole, or to export as CSV; a history of every statement by
  day, week and month.
- Files: browse the integrated file system; read any text file and change it in place
  (in its own code page and line ends), source in the colours of its language, delimited
  text and Excel sheets as a grid, a byte dump for what is not text; PDFs, Word documents
  and pictures open as documents; download, upload, rename, delete.
- A home screen that shows where you are: a ring around a connection with an open
  session, and the open sessions as a deck of cards, each with the screen it stands on.
  A photo of your own can stand blurred behind it.
- Themes (Classic, Midnight, Amber, Paper, or your own colours), cursor styles.

## What it does not do yet

- Sessions that live on in the background: iOS suspends an app about half a minute
  after you leave it, and the host may end a session that stays silent.
- Double-byte languages (Japanese, Chinese, Korean).
- Printer sessions.

## Privacy

The app talks to the hosts you enter and to nothing else: no analytics, no crash
reporting service, no account. Passwords are stored in the keychain of the device
(not in iCloud) and are never written to the settings. The camera is used for scanning
only; nothing is recorded or sent anywhere but into the 5250 field.

## How it is built

| Folder | What |
|---|---|
| `core/` | Go. The 5250 engine (`internal/tn5250`), the Telnet client, EBCDIC tables, the host-server clients for SQL, commands and files (`internal/hostserver`), the script runner, and `mobile/`: the surface the app sees, bound with [gomobile](https://pkg.go.dev/golang.org/x/mobile/cmd/gomobile) into `Mobile.xcframework`. |
| `app/` | Swift: SwiftUI, plus UIKit for the 5250 screen and the keyboard. `project.yml` is the [XcodeGen](https://github.com/yonaskolb/XcodeGen) definition; the Xcode project is generated, not committed. |
| `test-host/` | Small IBM i programs to test against: a barcode scan test, screens of the enhanced interface. |
| `.github/workflows/` | The build: a simulator job that also takes a picture of every screen, and a job that signs and uploads to TestFlight on a `swift-v*` tag. |

The engine is tested without a host: recorded 5250 data streams and fake host servers.

```
cd core
go test ./...
```

To build the app on a Mac with Xcode, Go and XcodeGen:

```
cd core
go install golang.org/x/mobile/cmd/gomobile@latest golang.org/x/mobile/cmd/gobind@latest
gomobile bind -target ios,iossimulator -iosversion 16.0 -o ../app/Frameworks/Mobile.xcframework ./mobile
cd ../app
xcodegen generate
open TN5250.xcodeproj
```

Tests against a real system use [PUB400.COM](https://pub400.com), a public IBM i.

## Related projects

- [tn5250-terminal](https://github.com/DerKyberTakt/tn5250-terminal): the terminal as a VS Code extension.
- [tn5250-desktop](https://github.com/DerKyberTakt/tn5250-desktop): the desktop app for Windows, macOS and Linux.
- [tn5250-tui](https://github.com/DerKyberTakt/tn5250-tui): the terminal for the console, where the Go engine comes from.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Copyright (c) 2026 DerKyberTakt.

The source of this app is published under the GNU Affero General Public License,
version 3 or later (see [LICENSE](LICENSE)): you may read it, build it, change it and
pass it on, and what you pass on stays under the same license with its source.

Two things the license does not give away:

- The name and the icon of the app. A changed version needs its own.
- The App Store. The terms of the App Store do not fit this license, so only the
  copyright holder can publish the app there. Contributions are welcome under the
  condition that they may be published that way too; a pull request says so.

The 5250 engine is also available under the MIT license in
[tn5250-tui](https://github.com/DerKyberTakt/tn5250-tui).
