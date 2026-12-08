import '../../core/printer_driver.dart';
import 'bambu/bambu_driver.dart';
import 'moonraker/moonraker_driver.dart';
import 'prusalink/prusalink_driver.dart';

/// The printer types built into this release. Adding a type = a new driver
/// folder plus one line here (spec §10).
const List<PrinterDriver> printerDrivers = [
  MoonrakerDriver(),
  BambuDriver(),
  PrusaLinkDriver(),
];

PrinterDriver? driverById(String id) {
  for (final d in printerDrivers) {
    if (d.id == id) return d;
  }
  return null;
}
