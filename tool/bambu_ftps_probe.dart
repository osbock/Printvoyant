// ignore_for_file: avoid_print
// Dev probe (not part of the app): exercises BambuFtps against a printer
// set up in print3d. The access code is read from the print3d profile and
// never printed. Usage: dart run tool/bambu_ftps_probe.dart <profile> <pin>
import 'dart:convert';
import 'dart:io';

import 'package:printvoyant/drivers/printer/bambu/bambu_3mf.dart';
import 'package:printvoyant/drivers/printer/bambu/bambu_ftps.dart';

Future<void> main(List<String> args) async {
  final dir = '${Platform.environment['HOME']}/.config/print3d/profiles/${args[0]}';
  final host = (jsonDecode(File('$dir/printer.json').readAsStringSync()) as Map)['host'] as String;
  final code = File('$dir/access.code').readAsStringSync().trim();
  final sw = Stopwatch()..start();
  final ftp = await BambuFtps.connect(host, accessCode: code, pin: args[1], log: (l) => print('  $l'));
  print('login ${sw.elapsedMilliseconds} ms');
  sw.reset();
  final root = await ftp.list('');
  print('LIST / ${sw.elapsedMilliseconds} ms: ${root.length} entries');
  for (final e in root.take(6)) {
    print('  ${e.isDir ? 'd' : '-'} ${e.size} ${e.modified} "${e.name}"');
  }
  final f = root.where((e) => !e.isDir && e.name.endsWith('.3mf')).toList()
    ..sort((a, b) => (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)));
  var ftp2 = ftp;
  for (final e in f.take(2)) {
    sw.reset();
    if (!ftp2.isOpen) ftp2 = await BambuFtps.connect(host, accessCode: code, pin: args[1]);
    final front = await ftp2.read(e.name, enough: enoughOf3mf);
    final p = parse3mfFront(front);
    print('front of "${e.name}" (${e.size} B): ${front.length} B in ${sw.elapsedMilliseconds} ms: '
        'image ${p.image?.length} B, ids ${p.filamentIds} ${p.filamentColors}, types ${p.filamentTypes}, '
        '${p.estimate}, ${p.grams} g, ${p.layers} layers, ${p.height} mm, header ${p.headerRead}');
  }
  sw.reset();
  if (!ftp2.isOpen) {
    sw.reset();
    ftp2 = await BambuFtps.connect(host, accessCode: code, pin: args[1], log: (l) => print('  $l'));
    print('reconnect ${sw.elapsedMilliseconds} ms');
  }
  sw.reset();
  final again = await ftp2.list('/cache');
  print('LIST /cache after early stops ${sw.elapsedMilliseconds} ms: ${again.length} entries');
  await ftp2.close();
}
