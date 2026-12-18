import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/models.dart';
import 'package:printvoyant/core/tv_pairing.dart';

void main() {
  const printer = PrinterConfig(
    id: 'p1',
    name: 'Test printer',
    driverId: 'moonraker',
    settings: {'host': '192.0.2.10'},
    secrets: {'apiKey': 's3cret'},
  );

  test('code is 10 symbols and stable for a key', () {
    final code = pairCodeFor(List.generate(32, (i) => i));
    expect(code, matches(RegExp(r'^[2-9A-Z]{5}-[2-9A-Z]{5}$')));
    expect(code, pairCodeFor(List.generate(32, (i) => i)));
    expect(normalizePairCode(' ${code.toLowerCase()} '), code.replaceAll('-', ''));
  });

  test('link round-trips, also as the Flutter route', () {
    final link = pairLink('192.0.2.5', 47630, 'ABCDE-FGHJK');
    final parsed = PairLink.tryParse(link.toString())!;
    expect(parsed.address, '192.0.2.5:47630');
    expect(parsed.code, 'ABCDE-FGHJK');
    final route = '${link.path}?${link.query}';
    expect(PairLink.tryParse(route)!.code, 'ABCDE-FGHJK');
    expect(PairLink.tryParse('/other?h=x&c=y'), isNull);
  });

  test('phone sends printers with secrets; TV decrypts after accepting', () async {
    List<PrinterConfig>? got;
    final tv = await TvPairServer.start(port: 0, onReceived: (p) async {
      got = p;
      return true;
    });
    addTearDown(tv.close);
    final n = await sendPrintersToTv(
      address: '127.0.0.1:${tv.port}',
      code: tv.code,
      printers: [printer],
    );
    expect(n, 1);
    expect(got!.single.name, 'Test printer');
    expect(got!.single.host, '192.0.2.10');
    expect(got!.single.secrets['apiKey'], 's3cret');
  });

  test('wrong code: nothing is sent', () async {
    var called = false;
    final tv = await TvPairServer.start(port: 0, onReceived: (_) async => called = true);
    addTearDown(tv.close);
    await expectLater(
      sendPrintersToTv(address: '127.0.0.1:${tv.port}', code: 'ZZZZZ-ZZZZZ', printers: [printer]),
      throwsA(isA<PairException>()),
    );
    expect(called, isFalse);
  });

  test('declined on the TV', () async {
    final tv = await TvPairServer.start(port: 0, onReceived: (_) async => false);
    addTearDown(tv.close);
    await expectLater(
      sendPrintersToTv(address: '127.0.0.1:${tv.port}', code: tv.code, printers: [printer]),
      throwsA(isA<PairException>().having((e) => e.message, 'message', contains('Declined'))),
    );
  });
}
