import 'package:flutter_test/flutter_test.dart';
import 'package:printvoyant/core/digest_auth.dart';

void main() {
  test('RFC 2617 section 3.5 example', () {
    final d = DigestAuth('Mufasa', 'Circle Of Life', cnonce: () => '0a4f113b');
    expect(
        d.readChallenge('Digest realm="testrealm@host.com", qop="auth,auth-int", '
            'nonce="dcd98b7102dd2f0e8b11d0f600bfb0c093", opaque="5ccc069c403ebaf9f0171e9517f40e41"'),
        isTrue);
    final h = d.header('GET', '/dir/index.html');
    expect(h, contains('response="6629fae49393a05397450978507c4ef1"'));
    expect(h, contains('nc=00000001'));
    expect(h, contains('opaque="5ccc069c403ebaf9f0171e9517f40e41"'));
    expect(d.header('GET', '/dir/index.html'), contains('nc=00000002'));
  });

  test('ignores non-digest challenges', () {
    expect(DigestAuth('a', 'b').readChallenge('Basic realm="x"'), isFalse);
    expect(DigestAuth('a', 'b').readChallenge(null), isFalse);
  });
}
