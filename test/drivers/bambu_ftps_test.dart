import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_ftps.dart';

void main() {
  final now = DateTime(2026, 12, 11, 18);

  test('LIST lines from the A1 mini', () {
    final f = FtpEntry.parse('-rw-rw-rw-   1 root  root   120260 Dec 11 17:37 ornament_striped.gcode.3mf', now: now)!;
    expect((f.name, f.isDir, f.size, f.modified), ('ornament_striped.gcode.3mf', false, 120260, DateTime(2026, 12, 11, 17, 37)));
    final d = FtpEntry.parse('drw-rw-rw-   1 root  root         0 Jul 20 2024 System Volume Information', now: now)!;
    expect((d.name, d.isDir, d.modified), ('System Volume Information', true, DateTime(2024, 7, 20)));
  });

  test('names with spaces, and a date without a year from last year', () {
    final f = FtpEntry.parse('-rw-rw-rw-   1 root  root   183455 Dec 23 00:24 1x5slot .3mf', now: now)!;
    expect(f.name, '1x5slot .3mf');
    expect(f.modified, DateTime(2025, 12, 23, 0, 24));
  });

  test('not a listing line', () {
    expect(FtpEntry.parse('total 12'), isNull);
  });
}
