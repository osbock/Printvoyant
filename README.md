# Printvoyant
App for remote print monitoring: watch your 3D printers, their jobs and their
cameras from your phone, tablet or Mac. Flutter, for Android, iOS and macOS.

Building for iOS or macOS needs Xcode and CocoaPods (`brew install cocoapods`).
On a Mac: `flutter run -d macos`; `tool/macos_release.sh` makes a signed,
notarized `.dmg` for other Macs (needs the developer team, see the script).

Status: early (v0.0.2). Works with Klipper (Moonraker), Prusa (PrusaLink) and
Bambu Lab (LAN mode) printers: live status, cameras, job controls, browsing
the printer's files and starting prints. Not yet: background monitoring and
notifications. See the [spec](docs/SPEC.md).

## License

GPL-3.0. See [LICENSE](LICENSE).
