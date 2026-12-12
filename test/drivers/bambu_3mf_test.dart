import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_3mf.dart';

void main() {
  // Synthetic project in Bambu Studio's layout, with data descriptors.
  final whole = File('test/fixtures/bambu/synthetic_plate.gcode.3mf').readAsBytesSync();

  void expectAll(Bambu3mfFront f) {
    expect(f.image!.sublist(0, 4), [0x89, 0x50, 0x4e, 0x47]);
    expect(f.image!.length, 208);
    expect(f.filamentIds, [0, 2]);
    expect(f.filamentColors, ['#5A657B', '#D81B60']);
    expect(f.filamentTypes, ['PLA', 'PETG', 'PLA']);
    expect(f.estimate, const Duration(hours: 1, minutes: 10, seconds: 54));
    expect(f.grams, 12.5);
    expect(f.layers, 129);
    expect(f.height, 25.8);
    expect(f.headerRead, isTrue);
  }

  test('the whole file', () => expectAll(parse3mfFront(whole)));

  test('only the front, cut inside the G-code', () {
    // Find the smallest front that is enough, as BambuFtps.read would.
    var n = 1024;
    while (!enoughOf3mf(Uint8List.sublistView(whole, 0, n))) {
      n += 1024;
    }
    expect(n, lessThan(16 * 1024));
    expectAll(parse3mfFront(Uint8List.sublistView(whole, 0, n)));
  });

  test('cut before the plate json: what there is so far', () {
    final name = 'Metadata/plate_1.json'.codeUnits;
    var at = 0;
    while (!_startsWith(whole, at, name)) {
      at++;
    }
    final f = parse3mfFront(Uint8List.sublistView(whole, 0, at + 10));
    expect(f.image, isNotNull);
    expect(f.filamentIds, isEmpty);
    expect(f.headerRead, isFalse);
  });

  test('durations', () {
    expect(parseBambuDuration('10m 54s'), const Duration(minutes: 10, seconds: 54));
    expect(parseBambuDuration('1d 3h'), const Duration(days: 1, hours: 3));
    expect(parseBambuDuration('soon'), isNull);
  });
}

bool _startsWith(Uint8List b, int at, List<int> p) {
  for (var k = 0; k < p.length; k++) {
    if (b[at + k] != p[k]) return false;
  }
  return true;
}
