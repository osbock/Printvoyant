# Printvoyant
App for remote print monitoring: watch your 3D printers, their jobs and their
cameras from your phone, tablet or Mac. Flutter, for Android, iOS and macOS.

Building for iOS or macOS needs Xcode and CocoaPods (`brew install cocoapods`).
On a Mac: `flutter run -d macos`; `tool/macos_release.sh` makes a signed,
notarized `.dmg` for other Macs (needs the developer team, see the script).

Android has three flavors: `flutter run --flavor phone` for phones and
tablets, `flutter run --flavor tv` for the Android TV wall (watch-only;
printers are sent to it from the phone or Mac app with Send to TV), and
`flutter run --flavor panel` for a control panel mounted at one printer
(see [docs/PANEL_SPEC.md](docs/PANEL_SPEC.md)). On macOS,
`flutter run -d macos --dart-define=PANEL=true` shows the panel too.
`tool/android_release.sh` builds the signed APKs of all three for a release.

Status: early (v0.0.7). Works with Klipper (Moonraker), Prusa (PrusaLink) and
Bambu Lab (LAN mode) printers: live status, cameras, job controls, browsing
the printer's files and starting prints. Not yet: background monitoring and
notifications. See the [spec](docs/SPEC.md).

## Screenshots

| Overview | Printer | Files | File details |
| --- | --- | --- | --- |
| <img src="docs/screenshots/01-overview.png" width="200" alt="Overview of all printers with live cameras"> | <img src="docs/screenshots/03-printer-x1c.png" width="200" alt="A Bambu Lab X1C: camera, filament slots and temperatures"> | <img src="docs/screenshots/04-files.png" width="200" alt="Files on the printer, with thumbnails"> | <img src="docs/screenshots/05-file-details.png" width="200" alt="A file's details and the Print button"> |

| More printers | Add printer | Printer types | About |
| --- | --- | --- | --- |
| <img src="docs/screenshots/02-overview-more.png" width="200" alt="Overview, scrolled to more printers"> | <img src="docs/screenshots/06-add-printer.png" width="200" alt="The add printer form"> | <img src="docs/screenshots/07-add-printer-types.png" width="200" alt="Printer types: Klipper, Bambu Lab, Prusa"> | <img src="docs/screenshots/08-about.png" width="200" alt="About: version, Ko-fi, source code and licences"> |

## License

GPL-3.0. See [LICENSE](LICENSE).
